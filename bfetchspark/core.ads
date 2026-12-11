package Core with SPARK_Mode, Always_Terminates is
   type Mode is (Automatic, Bedrock, Gentoo, Cachyos, Endeavouros);
   type Action is (Continue, Help, Version);
   function Parse_Argument (Arg : String) return Action;
   function Force_Mode (Arg : String; Current : Mode) return Mode;
   function Distro_Mode (Release : String; Has_Bedrock : Boolean) return Mode
     with Pre => Release'Last < Integer'Last;
   function Distro_Name (Release : String) return String
     with Pre => Release'Last < Integer'Last;
   function Find (Text, Pattern : String) return Natural
     with Post => Find'Result = 0 or else
       (Find'Result in Text'Range and then Pattern'Length > 0
        and then Pattern'Length - 1 <= Text'Last - Find'Result
        and then Text (Find'Result .. Find'Result + (Pattern'Length - 1)) = Pattern);
   function Trim (Text : String) return String
     with Pre => Text'Last < Integer'Last,
          Post => Trim'Result'Last <= Text'Last;
   function Base_Name (Text : String) return String
     with Pre => Text'Last < Integer'Last;
   function Value_After (Text, Key : String) return String
     with Pre => Text'Last < Integer'Last,
          Post => Value_After'Result'Last < Integer'Last;
   type Number is range 0 .. 2 ** 63 - 1;
   function Parse_Number (Text : String; Base : Positive := 10) return Number
     with Pre => Text'Last < Integer'Last and then Base in 2 .. 16;
   function Decimal (Value : Number) return String
     with Post => Decimal'Result'Length in 1 .. 19
       and then Decimal'Result'Last <= 19;
   function Uptime (Text : String) return String
     with Pre => Text'Last < Integer'Last;
   function Memory (Text : String) return String
     with Pre => Text'Last < Integer'Last;
   function Hex4 (Value : Natural) return String with Pre => Value <= 65_535;
   function Package_Item (Count : Number; Name : String) return String
     with Pre => Name'Length <= 16;
   type Field is (Distro, Kernel, Up, WM, Packages, Terminal, RAM, Shell, CPU, GPU);
   type Field_Text is private;
   type Fields is array (Field) of Field_Text;
   function To_Field (Text : String) return Field_Text;
   function Value (Item : Field_Text) return String;
   type Output is private;
   function Render (Theme : Mode; Info : Fields) return Output;
   function Bytes (Output_Buffer : Output) return String;
private
   subtype Field_Length is Natural range 0 .. 255;
   type Field_Text is record
      Data : String (1 .. Field_Length'Last) := (others => ' ');
      Length : Field_Length := 0;
   end record;
   subtype Output_Length is Natural range 0 .. 16_384;
   type Output is record
      Data : String (1 .. Output_Length'Last) := (others => ' ');
      Length : Output_Length := 0;
   end record;
end Core;
