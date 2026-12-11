with Ada.Characters.Handling;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Text_IO;
with Core;
with GNAT.OS_Lib;
with Interfaces.C;
with System;

procedure Bfetchspark is
   use Core;
   use type Ada.Directories.File_Kind;
   use type GNAT.OS_Lib.File_Descriptor;
   use type Interfaces.C.long;
   package OS renames GNAT.OS_Lib;
   package Dir renames Ada.Directories;
   package Env renames Ada.Environment_Variables;
   package CLI renames Ada.Command_Line;
   package IO renames Ada.Text_IO;
   LF : constant Character := Character'Val (10);
   HT : constant Character := Character'Val (9);
   Unknown : constant String := "Unknown";
   Root : constant String := Env.Value ("BFETCH_ROOT", "");

   function Read_Link (Path : Interfaces.C.char_array; Buffer : System.Address;
                       Capacity : Interfaces.C.size_t) return Interfaces.C.long
     with Import, Convention => C, External_Name => "readlink";

   function Read (Path : String; Limit : Positive) return String is
      Data : String (1 .. Limit);
      FD : constant OS.File_Descriptor := OS.Open_Read (Root & Path, OS.Binary);
      Count : Integer;
   begin
      if FD = OS.Invalid_FD then
         return "";
      end if;
      Count := OS.Read (FD, Data'Address, Data'Length);
      OS.Close (FD);
      if Count not in 1 .. Limit then
         return "";
      end if;
      return Data (1 .. Count);
   end Read;

   function Link (Path : String) return String is
      Data : String (1 .. 255);
      Count : constant Interfaces.C.long := Read_Link
        (Interfaces.C.To_C (Root & Path), Data'Address, Data'Length);
   begin
      if Count not in 1 .. Data'Length then
         return "";
      end if;
      return Data (1 .. Integer (Count));
   end Link;

   function Parent (Path : String) return String is
      Stat : constant String := Read (Path & "/stat", 511);
   begin
      for J in reverse Stat'Range loop
         if Stat (J) = ')' and then J + 4 <= Stat'Last then
            return Decimal (Parse_Number (Stat (J + 4 .. Stat'Last)));
         end if;
      end loop;
      return "0";
   end Parent;

   function Terminal_Name return String is
   begin
      if Env.Exists ("TERM_PROGRAM") then
         return Env.Value ("TERM_PROGRAM");
      end if;
      declare
         Process_Path : constant String := "/proc/" & Parent ("/proc/self");
         Name : constant String := Base_Name (Link (Process_Path & "/exe"));
      begin
         if Name'Length > 0 then
            if Name /= "bash" and then Name /= "zsh" and then
              Name /= "fish" and then Name /= "sh"
            then
               return Name;
            end if;
            declare
               Grandparent : constant String :=
                 Base_Name (Link ("/proc/" & Parent (Process_Path) & "/exe"));
            begin
               if Grandparent'Length > 0 then
                  return Grandparent;
               end if;
            end;
         end if;
      end;
      return Env.Value ("TERM", Unknown);
   end Terminal_Name;

   function Exists (Path : String) return Boolean is
     (Dir.Exists (Root & Path));

   function Count_Directory (Path : String; Dpkg : Boolean := False;
                             Gentoo_Categories : Boolean := False) return Number is
      Search : Dir.Search_Type;
      Entry_Info : Dir.Directory_Entry_Type;
      Count : Number := 0;
   begin
      Dir.Start_Search (Search, Root & Path, "");
      while Dir.More_Entries (Search) loop
         Dir.Get_Next_Entry (Search, Entry_Info);
         declare
            Name : constant String := Dir.Simple_Name (Entry_Info);
         begin
            if Name'Length > 0 and then Name (Name'First) /= '.' then
               if Gentoo_Categories then
                  if Dir.Kind (Entry_Info) = Dir.Directory then
                     Count := Count + Count_Directory (Path & "/" & Name);
                  end if;
               elsif not Dpkg or else
                 (Name'Length > 5 and then Name (Name'Last - 4 .. Name'Last) = ".list")
               then
                  Count := Count + 1;
               end if;
            end if;
         end;
      end loop;
      Dir.End_Search (Search);
      return Count;
   exception
      when Dir.Name_Error | Dir.Use_Error =>
         Dir.End_Search (Search);
         return Count;
   end Count_Directory;

   function Count_Manifest (Path, Needle : String) return Number is
      Data : String (1 .. 8_192 + Needle'Length);
      FD : constant OS.File_Descriptor := OS.Open_Read (Root & Path, OS.Binary);
      Count : Number := 0;
      Carry : Natural := 0;
      N : Integer;
      Cursor, Hit : Natural;
   begin
      if FD = OS.Invalid_FD then
         return 0;
      end if;
      loop
         N := OS.Read (FD, Data (Carry + 1)'Address, 8_192);
         exit when N not in 1 .. 8_192;
         Cursor := 1;
         loop
            Hit := Find (Data (Cursor .. Carry + N), Needle);
            exit when Hit = 0;
            Count := Count + 1;
            Cursor := Hit + Needle'Length;
         end loop;
         Cursor := Natural'Max (Cursor, Carry + N - (Needle'Length - 1) + 1);
         Data (1 .. Carry + N - Cursor + 1) := Data (Cursor .. Carry + N);
         Carry := Carry + N - Cursor + 1;
      end loop;
      OS.Close (FD);
      return Count;
   end Count_Manifest;

   function Package_List (Theme : Mode) return Field_Text is
      Home : constant String := Env.Value ("HOME", "");
      Active : constant String := """active"":true";
      Flatpak : Number := Count_Directory ("/var/lib/flatpak/app");
      Nix : Number := 0;
      type Manager is (Pacman, Dpkg, Flat, Snap, Nix_Profile);
      Counts : array (Manager) of Number;
      Result : String (1 .. 255);
      Length : Natural := 0;
      procedure Add (Text : String) is
      begin
         Result (Length + 1 .. Length + Text'Length) := Text;
         Length := Length + Text'Length;
      end Add;
   begin
      if Theme = Gentoo and then Exists ("/var/db/pkg") then
         return To_Field (Package_Item (Count_Directory
           ("/var/db/pkg", Gentoo_Categories => True), "emerge"));
      end if;
      if Home /= "" then
         Flatpak := Flatpak + Count_Directory (Home & "/.local/share/flatpak/app");
         Nix := Count_Manifest (Home & "/.nix-profile/manifest.json", Active);
         if Nix = 0 then
            Nix := Count_Manifest (Home & "/.nix-profile/manifest.nix", "name = """);
         end if;
         Nix := Nix + Count_Manifest (Home & "/.local/state/nix/profiles/home-manager/manifest.json", Active);
      end if;
      Nix := Nix + Count_Manifest ("/nix/var/nix/profiles/default/manifest.json", Active) +
        Count_Manifest ("/run/current-system/sw/manifest.json", Active);
      Counts := (Count_Directory ("/var/lib/pacman/local"),
                 Count_Directory ("/var/lib/dpkg/info", True), Flatpak,
                 Count_Directory ("/var/lib/snapd/snaps"), Nix);
      for M in Manager loop
         if Counts (M) > 0 then
            if Length > 0 then
               Add (", ");
            end if;
            Add (Package_Item (Counts (M), (case M is
                 when Pacman => "pacman", when Dpkg => "dpkg", when Flat => "flatpak",
                 when Snap => "snap", when Nix_Profile => "nix")));
         end if;
      end loop;
      return To_Field (if Length = 0 then Unknown else Result (1 .. Length));
   end Package_List;

   function CPU_Name return String is
      Data : constant String := Read ("/proc/cpuinfo", 4_095);
      Online : constant String := Read ("/sys/devices/system/cpu/online", 1_023);
      Frequency : constant Number := Parse_Number
        (Read ("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq", 31));
      Raw : constant String := Value_After (Data, "model name");
      Colon : constant Natural := Find (Raw, ":");
      Chars : String (1 .. 192) := (others => ' ');
      Length : Natural := 0;
      Threads : Number := 0;
      Keywords : constant array (1 .. 17) of Field_Text :=
        (To_Field ("Six-Core"), To_Field ("Eight-Core"), To_Field ("Quad-Core"),
         To_Field ("Twelve-Core"), To_Field ("Sixteen-Core"), To_Field ("24-Core"),
         To_Field ("32-Core"), To_Field ("64-Core"), To_Field ("6-Core"),
         To_Field ("8-Core"), To_Field ("12-Core"), To_Field ("16-Core"),
         To_Field ("-Core"), To_Field ("Core"), To_Field ("Processor"),
         To_Field ("with Radeon Graphics"), To_Field ("with Graphics"));
      Start : Natural := Online'First;
      J : Natural;
   begin
      if Colon = 0 then
         declare
            Hardware : constant String := Value_After (Data, "Hardware");
            Separator : constant Natural := Find (Hardware, ":");
         begin
            return (if Separator = 0 then "Unknown Processor"
                    else Trim (Hardware (Separator + 1 .. Hardware'Last)));
         end;
      end if;
      for K in Online'First .. Online'Last + 1 loop
         if K > Online'Last or else Online (K) = ',' then
            declare
               Range_Text : constant String := Online (Start .. K - 1);
               Dash : constant Natural := Find (Range_Text, "-");
               Low : constant Number := Parse_Number (Range_Text);
               High : constant Number := (if Dash = 0 then Low else
                 Parse_Number (Range_Text (Dash + 1 .. Range_Text'Last)));
            begin
               if Range_Text'Length > 0 and then High >= Low and then High < 1_048_576 then
                  Threads := Threads + (High - Low + 1);
               end if;
            end;
            Start := K + 1;
         end if;
      end loop;
      J := Colon + 1;
      while J <= Raw'Last and then Raw (J) /= '@' and then Length < Chars'Length loop
         declare
            Skip : Natural := 0;
         begin
            for Key of Keywords loop
               declare
                  Word : constant String := Ada.Characters.Handling.To_Lower (Value (Key));
               begin
                  if J + Word'Length - 1 <= Raw'Last and then
                    Ada.Characters.Handling.To_Lower (Raw (J .. J + Word'Length - 1)) = Word
                  then
                     Skip := Word'Length;
                     exit;
                  end if;
               end;
            end loop;
            if Skip > 0 then
               J := J + Skip;
            else
               if Raw (J) /= ' ' or else (Length > 0 and then Chars (Length) /= ' ') then
                  Length := Length + 1;
                  Chars (Length) := Raw (J);
               end if;
               J := J + 1;
            end if;
         end;
      end loop;
      while Length > 0 loop
         exit when Chars (Length) not in ' ' | '-' | '/' and then
           (Length < 2 or else Chars (Length) not in '0' .. '9' or else Chars (Length - 1) /= ' ');
         Length := Length - 1;
      end loop;
      declare
         Name : constant String := Chars (1 .. Length) & " (" &
           Decimal (Number'Max (1, Threads)) & ")";
         Hundreds : constant Number := Frequency / 10_000;
         Residue : constant Number := Frequency mod 10_000;
         Rounded : constant Number := Hundreds +
           (if Residue > 5_000 or else (Residue = 5_000 and then Hundreds mod 2 = 1) then 1 else 0);
      begin
         return (if Frequency <= 100_000 then Name else Name & " @ " &
                 Decimal (Rounded / 100) & "." & (if Rounded mod 100 < 10 then "0" else "") &
                 Decimal (Rounded mod 100) & " GHz");
      end;
   end CPU_Name;

   function ID_From_Hex (Text : String) return Natural is
     (Natural (Parse_Number (Text, 16) mod 65_536));
   function GPU_Name return Field_Text is
      function ID (Path : String) return Natural is
         Parsed : constant Number := Parse_Number (Read (Path, 15), 16);
      begin
         return (if Parsed <= 65_535 then Natural (Parsed) else 0);
      end ID;
      Vendor, Device, Subvendor, Subdevice, Revision : Natural := 0;
      DB : IO.File_Type;
      Data : String (1 .. 4_096);
      Last : Natural;
      In_Vendor, In_Device : Boolean := False;
      Found : Field_Text;
      Prefix : Field_Text;
   begin
      for Card in 0 .. 9 loop
         declare
            Path : constant String := "/sys/class/drm/card" & Decimal (Number (Card)) & "/device/";
            Vendor_Text : constant String := Read (Path & "vendor", 15);
         begin
            if Vendor_Text = "" then
               declare
                  Driver : constant String := Value_After (Read (Path & "uevent", 65_535), "DRIVER=");
               begin
                  if Driver'Length > 0 then
                     return To_Field (Ada.Characters.Handling.To_Upper
                       (Driver (Driver'First)) & Driver (Driver'First + 1 .. Driver'Last));
                  end if;
               end;
            else
               Vendor := ID (Path & "vendor");
               if Vendor /= 0 then
                  Device := ID (Path & "device");
                  Subvendor := ID (Path & "subsystem_vendor");
                  Subdevice := ID (Path & "subsystem_device");
                  Revision := ID (Path & "revision");
                  exit;
               end if;
            end if;
         end;
      end loop;
      if Vendor = 0 then
         return To_Field ("Unknown GPU");
      end if;
      Prefix := To_Field (if Vendor = 16#10DE# then "NVIDIA" elsif Vendor = 16#1002# then "AMD" else "");
      if Vendor = 16#1002# and then Exists ("/usr/share/libdrm/amdgpu.ids") then
         IO.Open (DB, IO.In_File, Root & "/usr/share/libdrm/amdgpu.ids");
         while not IO.End_Of_File (DB) loop
            IO.Get_Line (DB, Data, Last);
            if Last = Data'Length then
               IO.Skip_Line (DB);
            elsif Last >= 9 and then ID_From_Hex (Data (1 .. 4)) = Device and then Data (5) = ',' then
               declare
                  Rest : constant String := Trim (Data (6 .. Last));
                  Comma : constant Natural := Find (Rest, ",");
               begin
                  if Comma > Rest'First and then ID_From_Hex (Rest (Rest'First .. Comma - 1)) = Revision then
                     IO.Close (DB);
                     return To_Field (Trim (Rest (Comma + 1 .. Rest'Last)));
                  end if;
               end;
            end if;
         end loop;
         IO.Close (DB);
      end if;
      if Exists ("/usr/share/hwdata/pci.ids") then
         IO.Open (DB, IO.In_File, Root & "/usr/share/hwdata/pci.ids");
      elsif Exists ("/usr/share/misc/pci.ids") then
         IO.Open (DB, IO.In_File, Root & "/usr/share/misc/pci.ids");
      else
         return To_Field (if Value (Prefix) = "" then "GPU 0x" & Hex4 (Vendor) &
             ":0x" & Hex4 (Device) else Value (Prefix) & " GPU 0x" & Hex4 (Device));
      end if;
      while not IO.End_Of_File (DB) loop
         IO.Get_Line (DB, Data, Last);
         if Last = Data'Length then
            IO.Skip_Line (DB);
         elsif Last >= 5 and then Data (1) not in HT | '#' | ' ' then
            exit when In_Vendor;
            In_Vendor := Data (1 .. 4) = Hex4 (Vendor) and then Data (5) = ' ';
         elsif In_Vendor and then Last >= 6 and then Data (1) = HT and then Data (2) /= HT then
            exit when In_Device;
            In_Device := Data (2 .. 5) = Hex4 (Device) and then Data (6) = ' ';
            if In_Device then
               Found := To_Field (Trim (Data (6 .. Last)));
            end if;
         elsif In_Device and then Subvendor /= 0 and then Subdevice /= 0 and then Last >= 12 and then
           Data (1 .. 2) = HT & HT and then Data (3 .. 11) = Hex4 (Subvendor) & " " & Hex4 (Subdevice)
         then
            Found := To_Field (Trim (Data (12 .. Last)));
            exit;
         end if;
      end loop;
      IO.Close (DB);
      declare
         Name : constant String := Value (Found);
         Bracket : constant Natural := Find (Name, "[");
         Closing : constant Natural := (if Bracket = 0 then 0 else
           Find (Name (Bracket + 1 .. Name'Last), "]"));
         Model : constant String := (if Closing = 0 then Name else Name (Bracket + 1 .. Closing - 1));
      begin
         if Model = "" then
            return To_Field (if Value (Prefix) = "" then "Unknown GPU" else Value (Prefix) & " GPU");
         end if;
         return To_Field ((if Value (Prefix) = "" or else Model (Model'First) in 'A' | 'N'
                           then "" else Value (Prefix) & " ") &
                          Model (Model'First .. Integer'Min (Model'Last, Model'First + 119)));
      end;
   exception
      when IO.Name_Error | IO.Use_Error | IO.Device_Error | IO.End_Error =>
         if IO.Is_Open (DB) then
            IO.Close (DB);
         end if;
         return To_Field ("Unknown GPU");
   end GPU_Name;

   function Write_All (Data : String) return Boolean is
      Sent : Natural := 0;
      Count : Integer;
   begin
      while Sent < Data'Length loop
         Count := OS.Write (OS.Standout, Data (Data'First + Sent)'Address, Data'Length - Sent);
         if Count not in 1 .. Data'Length - Sent then
            return False;
         end if;
         Sent := Sent + Count;
      end loop;
      return True;
   end Write_All;

   Help_Options : constant String :=
     " [OPTIONS]" & LF & "Options:" & LF &
     "  -v, --version    Show version" & LF &
     "  -h, --Help       Show this help" & LF &
     "  --gentoo         Force Gentoo mode" & LF &
     "  --cachyos        Force CachyOS mode" & LF &
     "  --endeavouros    Force EndeavourOS mode" & LF &
     "  --bedrock        Force Bedrock mode" & LF;
   Theme : Mode := Automatic;
   Info : Fields;
   OK : Boolean;


begin
   for J in 1 .. CLI.Argument_Count loop
      declare
         Arg : constant String := CLI.Argument (J);
      begin
         case Parse_Argument (Arg) is
            when Version => OK := Write_All ("bfetch version 2.4.0-fastasf" & LF);
            when Help => OK := Write_All ("Usage: " & CLI.Command_Name & Help_Options);
            when Continue => Theme := Force_Mode (Arg, Theme); goto Next_Argument;
         end case;
         if not OK then
            CLI.Set_Exit_Status (CLI.Failure);
         end if;
         return;
         <<Next_Argument>>
      end;
   end loop;
   declare
      Release : constant String := Read ("/etc/os-release", 1_023);
      UTS : constant String := Trim (Read ("/proc/sys/kernel/osrelease", 255));
   begin
      if Theme = Automatic then
         Theme := Distro_Mode (Release, Exists ("/bedrock"));
      end if;
      Info :=
        (Distro => To_Field (Distro_Name (Release)),
         Kernel => To_Field (if UTS = "" then Unknown else UTS),
         Up => To_Field (Uptime (Read ("/proc/uptime", 63))),
         WM => To_Field (Env.Value ("XDG_CURRENT_DESKTOP", Env.Value ("DESKTOP_SESSION", Unknown))),
         Packages => Package_List (Theme),
         Terminal => To_Field (Terminal_Name),
         RAM => To_Field (Memory (Read ("/proc/meminfo", 2_047))),
         Shell => To_Field (Base_Name (Env.Value ("SHELL", Unknown))),
         CPU => To_Field (CPU_Name),
         GPU => GPU_Name);
   end;
   if not Write_All (Bytes (Render (Theme, Info))) then
      CLI.Set_Exit_Status (CLI.Failure);
   end if;
end Bfetchspark;
