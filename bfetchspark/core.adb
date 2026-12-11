with Artwork;

package body Core with SPARK_Mode is
   LF : constant Character := Character'Val (10);
   HT : constant Character := Character'Val (9);
   Marker : constant Character := Character'Val (0);

   function Parse_Argument (Arg : String) return Action is
   begin
      if Arg = "-v" or else Arg = "--version" then
         return Version;
      elsif Arg = "-h" or else Arg = "--help" or else Arg = "--Help" then
         return Help;
      end if;
      return Continue;
   end Parse_Argument;

   function Force_Mode (Arg : String; Current : Mode) return Mode is
   begin
      if Arg = "--bedrock" then
         return Bedrock;
      elsif Arg = "--gentoo" then
         return Gentoo;
      elsif Arg = "--cachyos" then
         return Cachyos;
      elsif Arg = "--endeavouros" then
         return Endeavouros;
      end if;
      return Current;
   end Force_Mode;

   function Find (Text, Pattern : String) return Natural is
   begin
      if Pattern'Length = 0 or else Pattern'Length > Text'Length then
         return 0;
      end if;
      for J in Text'First .. Text'Last - (Pattern'Length - 1) loop
         if Text (J .. J + (Pattern'Length - 1)) = Pattern then
            return J;
         end if;
      end loop;
      return 0;
   end Find;

   function Distro_Mode (Release : String; Has_Bedrock : Boolean) return Mode is
      Lower : String := Release;
   begin
      for J in Lower'Range loop
         if Lower (J) in 'A' .. 'Z' then
            Lower (J) := Character'Val (Character'Pos (Lower (J)) + 32);
         end if;
      end loop;
      if Find (Lower, "cachyos") /= 0 then
         return Cachyos;
      elsif Find (Lower, "gentoo") /= 0 then
         return Gentoo;
      elsif Find (Lower, "bedrock") /= 0 then
         return Bedrock;
      elsif Find (Lower, "endeavour") /= 0 then
         return Endeavouros;
      elsif Has_Bedrock then
         return Bedrock;
      end if;
      return Automatic;
   end Distro_Mode;

   function Distro_Name (Release : String) return String is
      Key : constant String := "PRETTY_NAME=""";
      Start : constant Natural := Find (Release, Key);
   begin
      if Start /= 0 then
         for J in Start + Key'Length .. Release'Last loop
            if Release (J) = '"' then
               if J > Start + Key'Length then
                  return Release (Start + Key'Length .. J - 1);
               end if;
               exit;
            end if;
         end loop;
      end if;
      return "Linux";
   end Distro_Name;

   function Trim (Text : String) return String is
      First : Integer := Text'First;
      Last : Integer := Text'Last;
   begin
      while First <= Last and then Text (First) in ' ' | HT | LF | Character'Val (13) loop
         pragma Loop_Invariant (First in Text'First .. Text'Last);
         pragma Loop_Variant (Increases => First);
         First := First + 1;
      end loop;
      while Last >= First and then Text (Last) in ' ' | HT | LF | Character'Val (13) loop
         pragma Loop_Invariant (Last in First .. Text'Last);
         pragma Loop_Variant (Decreases => Last);
         Last := Last - 1;
      end loop;
      return Text (First .. Last);
   end Trim;

   function Base_Name (Text : String) return String is
   begin
      for J in reverse Text'Range loop
         if Text (J) = '/' then
            return Text (J + 1 .. Text'Last);
         end if;
      end loop;
      return Text;
   end Base_Name;

   function Value_After (Text, Key : String) return String is
      Start : constant Natural := Find (Text, Key);
   begin
      if Start /= 0 then
         for J in Start + Key'Length .. Text'Last loop
            if Text (J) = LF or else Text (J) = Marker then
               return Trim (Text (Start + Key'Length .. J - 1));
            end if;
         end loop;
         return Trim (Text (Start + Key'Length .. Text'Last));
      end if;
      return "";
   end Value_After;

   function Parse_Number (Text : String; Base : Positive := 10) return Number is
      Result : Number := 0;
      First : Integer := Text'First;
      Digit : Number;
   begin
      while First <= Text'Last and then Text (First) in ' ' | HT loop
         pragma Loop_Invariant (First in Text'Range);
         pragma Loop_Variant (Increases => First);
         First := First + 1;
      end loop;
      if Base = 16 and then First < Text'Last and then
        Text (First) = '0' and then Text (First + 1) in 'x' | 'X'
      then
         First := First + 2;
      end if;
      for J in First .. Text'Last loop
         case Text (J) is
            when '0' .. '9' => Digit := Character'Pos (Text (J)) - Character'Pos ('0');
            when 'a' .. 'f' => Digit := Character'Pos (Text (J)) - Character'Pos ('a') + 10;
            when 'A' .. 'F' => Digit := Character'Pos (Text (J)) - Character'Pos ('A') + 10;
            when others => exit;
         end case;
         exit when Digit >= Number (Base);
         if Result > (Number'Last - Digit) / Number (Base) then
            return 0;
         end if;
         Result := Result * Number (Base) + Digit;
      end loop;
      return Result;
   end Parse_Number;

   function Decimal (Value : Number) return String is
      Result : String (1 .. 19) := (others => '0');
      Left : Number := Value;
   begin
      for J in reverse Result'Range loop
         Result (J) := Character'Val (Character'Pos ('0') + Integer (Left mod 10));
         Left := Left / 10;
         if Left = 0 then
            return Result (J .. Result'Last);
         end if;
      end loop;
      return Result;
   end Decimal;

   function Uptime (Text : String) return String is
      Minutes : constant Number := Parse_Number (Text) / 60;
      Hours : constant Number := Minutes / 60;
   begin
      if Text'Length = 0 then
         return "Unknown";
      elsif Hours >= 24 then
         return Decimal (Hours / 24) & "d " & Decimal (Hours mod 24) &
           "h " & Decimal (Minutes mod 60) & "m";
      end if;
      return Decimal (Hours) & "h " & Decimal (Minutes mod 60) & "m";
   end Uptime;

   function Fixed (KiB : Number) return String with
     Post => Fixed'Result'Length <= 40 and then Fixed'Result'Last <= 59
   is
      Unit : constant Number := 1_048_576;
      Partial : constant Number := (KiB mod Unit) * 100;
      Whole : constant Number := KiB / Unit * 100 + Partial / Unit;
      Remainder : constant Number := Partial mod Unit;
      Rounded : constant Number := Whole +
        (if Remainder > Unit / 2 or else
           (Remainder = Unit / 2 and then Whole mod 2 = 1) then 1 else 0);
   begin
      return Decimal (Rounded / 100) & "." &
        (if Rounded mod 100 < 10 then "0" else "") & Decimal (Rounded mod 100);
   end Fixed;

   function Memory (Text : String) return String is
      Total : constant Number := Parse_Number (Value_After (Text, "MemTotal:"));
      Available : constant Number := Parse_Number (Value_After (Text, "MemAvailable:"));
   begin
      if Text'Length = 0 then
         return "Unknown";
      end if;
      return Fixed (Total - Number'Min (Total, Available)) & " GiB / " &
        Fixed (Total) & " GiB";
   end Memory;

   function Hex4 (Value : Natural) return String is
      Digits_Text : constant String := "0123456789abcdef";
      Left : Natural := Value;
      Result : String (1 .. 4);
   begin
      for J in reverse Result'Range loop
         Result (J) := Digits_Text (Left mod 16 + 1);
         Left := Left / 16;
      end loop;
      return Result;
   end Hex4;

   function Package_Item (Count : Number; Name : String) return String is
     (Decimal (Count) & " (" & Name & ")");

   function To_Field (Text : String) return Field_Text is
      Result : Field_Text;
   begin
      for J in Text'Range loop
         exit when Result.Length = Field_Length'Last or else Text (J) = Marker;
         Result.Length := Result.Length + 1;
         Result.Data (Result.Length) := Text (J);
      end loop;
      return Result;
   end To_Field;

   function Value (Item : Field_Text) return String is
     (Item.Data (1 .. Item.Length));

   procedure Append (Target : in out Output; Text : String) with
     Post => Target.Length = Target.Length'Old +
       Natural'Min (Output_Length'Last - Target.Length'Old, Text'Length)
   is
      Count : constant Natural := Natural'Min (Output_Length'Last - Target.Length, Text'Length);
   begin
      if Count > 0 then
         Target.Data (Target.Length + 1 .. Target.Length + Count) :=
           Text (Text'First .. Text'First + (Count - 1));
         Target.Length := Target.Length + Count;
      end if;
   end Append;

   function Render (Theme : Mode; Info : Fields) return Output is
      Template : constant String :=
        (case Theme is
           when Gentoo => Artwork.Gentoo,
           when Cachyos => Artwork.Cachyos,
           when Endeavouros => Artwork.Endeavouros,
           when Automatic | Bedrock => Artwork.Bedrock);
      Result : Output;
      First : Positive := Template'First;
      Slot : Natural := 0;
   begin
      for J in Template'Range loop
         pragma Loop_Invariant (First in Template'First .. J);
         pragma Loop_Invariant (Slot <= Field'Pos (Field'Last) + 1);
         if Template (J) = Marker and then Slot <= Field'Pos (Field'Last) then
            Append (Result, Template (First .. J - 1));
            Append (Result, Value (Info (Field'Val (Slot))));
            First := J + 1;
            Slot := Slot + 1;
         end if;
      end loop;
      Append (Result, Template (First .. Template'Last));
      return Result;
   end Render;

   function Bytes (Output_Buffer : Output) return String is
     (Output_Buffer.Data (1 .. Output_Buffer.Length));
end Core;
