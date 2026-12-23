with Ada.Command_Line;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

--  Feature matrix to test mapping (P15-01). Run from the repository root.
--
--  Evidence names are the AUnit routine names registered under tests/src
--  and the lane labels of tools/src/check_all.adb. The tool fails when:
--
--  * a row of the docs/PDF_SUBSET.md table names an acceptance ID (P<nn>-<n>,
--    or P<nn>-* for any of a phase; D<nn>-<n> for a decision of
--    docs/SPECIFICATION.md made after phase 16) that no evidence name contains;
--  * a row whose state is not "prohibited", "deferred", "not yet" or "not
--    supported" names no acceptance ID (nothing is advertised without tests);
--  * an acceptance ID of pdflib_implementation_plan.md belongs to a phase
--    that docs/ROADMAP.md states as complete and no evidence name has it.
--
--  It reads only those files and prints every finding.
procedure Check_Subset is
   use Ada.Strings.Unbounded;

   package Name_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

   Evidence : Name_Sets.Set;
   Findings : Natural := 0;

   procedure Finding (Text : String) is
   begin
      Ada.Text_IO.Put_Line ("check_subset: " & Text);
      Findings := Findings + 1;
   end Finding;

   function Read (Path : String) return String is
      File   : Ada.Text_IO.File_Type;
      Result : Unbounded_String;
   begin
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Path);
      while not Ada.Text_IO.End_Of_File (File) loop
         Append (Result, Ada.Text_IO.Get_Line (File) & ASCII.LF);
      end loop;
      Ada.Text_IO.Close (File);
      return To_String (Result);
   end Read;

   function Is_Digit (C : Character) return Boolean is (C in '0' .. '9');

   --  The string literals of Text (Ada "..." with "" escapes), concatenated.
   function Literals (Text : String) return String is
      Result : Unbounded_String;
      K      : Natural := Text'First;
   begin
      while K <= Text'Last loop
         if Text (K) = '"' then
            K := K + 1;
            while K <= Text'Last loop
               if Text (K) = '"' and then K < Text'Last and then Text (K + 1) = '"' then
                  Append (Result, '"');
                  K := K + 2;
               elsif Text (K) = '"' then
                  exit;
               else
                  Append (Result, Text (K));
                  K := K + 1;
               end if;
            end loop;
         end if;
         K := K + 1;
      end loop;
      return To_String (Result);
   end Literals;

   --  Adds the names given to every call of Callee in Text (the literals
   --  between the call's name and its closing ");").
   procedure Collect (Text : String; Callee : String) is
      From : Natural := Text'First;
   begin
      loop
         declare
            At_Call : constant Natural := Ada.Strings.Fixed.Index (Text (From .. Text'Last), Callee & " (");
         begin
            exit when At_Call = 0;
            declare
               Stop : constant Natural := Ada.Strings.Fixed.Index (Text (At_Call .. Text'Last), ");");
               Name : constant String := Literals (Text (At_Call .. (if Stop = 0 then Text'Last else Stop)));
            begin
               if Name /= "" then
                  Evidence.Include (Name);
               end if;
               From := (if Stop = 0 then Text'Last else Stop + 1);
            end;
         end;
      end loop;
   end Collect;

   procedure Collect_Tests (Directory : String) is
      use Ada.Directories;
      Search : Search_Type;
      Item   : Directory_Entry_Type;
   begin
      Start_Search (Search, Directory, "", [Ada.Directories.Directory | Ordinary_File => True, others => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Simple_Name (Item);
         begin
            if Kind (Item) = Ada.Directories.Directory and then Name /= "." and then Name /= ".." then
               Collect_Tests (Full_Name (Item));
            elsif Kind (Item) = Ordinary_File and then Extension (Name) = "adb" then
               Collect (Read (Full_Name (Item)), "Register_Routine");
            end if;
         end;
      end loop;
      End_Search (Search);
   end Collect_Tests;

   --  Whether some evidence name contains Id; "P07-*" matches any "P07-<digit>".
   function Has_Evidence (Id : String) return Boolean is
   begin
      for Name of Evidence loop
         if Id (Id'Last) = '*' then
            declare
               Prefix : constant String := Id (Id'First .. Id'Last - 1);
               At_Id  : constant Natural := Ada.Strings.Fixed.Index (Name, Prefix);
            begin
               if At_Id > 0 and then At_Id + Prefix'Length <= Name'Last and then Is_Digit (Name (At_Id + Prefix'Length))
               then
                  return True;
               end if;
            end;
         else
            declare
               At_Id : constant Natural := Ada.Strings.Fixed.Index (Name, Id);
               After : constant Natural := At_Id + Id'Length;
            begin
               --  "P01-1" must not be satisfied by "P01-10".
               if At_Id > 0 and then (After > Name'Last or else not Is_Digit (Name (After))) then
                  return True;
               end if;
            end;
         end if;
      end loop;
      return False;
   end Has_Evidence;

   --  Calls Visit for every acceptance ID token in Text: P or D, two digits,
   --  '-', then digits or '*'.
   generic
      with procedure Visit (Id : String);
   procedure For_Each_Id (Text : String);

   procedure For_Each_Id (Text : String) is
      K : Natural := Text'First;
   begin
      while K + 4 <= Text'Last loop
         if Text (K) in 'P' | 'D' and then Is_Digit (Text (K + 1)) and then Is_Digit (Text (K + 2))
           and then Text (K + 3) = '-'
           and then (K = Text'First or else not (Text (K - 1) in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9'))
         then
            declare
               Stop : Natural := K + 4;
            begin
               if Text (Stop) = '*' then
                  Visit (Text (K .. Stop));
                  K := Stop + 1;
               elsif Is_Digit (Text (Stop)) then
                  while Stop < Text'Last and then Is_Digit (Text (Stop + 1)) loop
                     Stop := Stop + 1;
                  end loop;
                  Visit (Text (K .. Stop));
                  K := Stop + 1;
               else
                  K := K + 1;
               end if;
            end;
         else
            K := K + 1;
         end if;
      end loop;
   end For_Each_Id;

   function Trim (Text : String) return String is (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));

   function Starts (Text : String; Prefix : String) return Boolean is
     (Text'Length >= Prefix'Length and then Text (Text'First .. Text'First + Prefix'Length - 1) = Prefix);

   --  The table rows of PDF_SUBSET.md.
   procedure Check_Matrix (Text : String) is
      Rows      : Natural := 0;
      Start     : Positive := Text'First;
      In_Table  : Boolean := False;
   begin
      for K in Text'Range loop
         if Text (K) = ASCII.LF then
            declare
               Line : constant String := Text (Start .. K - 1);
            begin
               if Starts (Line, "| Capability |") then
                  In_Table := True;
               elsif In_Table and then Starts (Line, "|---") then
                  null;
               elsif In_Table and then Starts (Line, "|") then
                  --  The last two cells are Phase and Tests; the state is the
                  --  second (capabilities contain no '|').
                  declare
                     Bars  : array (1 .. 5) of Natural := [others => 0];
                     Count : Natural := 0;
                  begin
                     for J in Line'Range loop
                        if Line (J) = '|' and then Count < Bars'Last then
                           Count := Count + 1;
                           Bars (Count) := J;
                        end if;
                     end loop;
                     if Count /= 5 or else Line (Line'Last) /= '|' then
                        Finding ("malformed table row: "
                                 & Line (Line'First .. Natural'Min (Line'Last, Line'First + 60)));
                     else
                        declare
                           Capability : constant String := Trim (Line (Bars (1) + 1 .. Bars (2) - 1));
                           State      : constant String := Trim (Line (Bars (2) + 1 .. Bars (3) - 1));
                           Tests      : constant String := Trim (Line (Bars (4) + 1 .. Line'Last - 1));
                           Label      : constant String :=
                             Capability (Capability'First .. Natural'Min (Capability'Last, Capability'First + 50));
                           Ids        : Natural := 0;

                           procedure Visit (Id : String) is
                           begin
                              Ids := Ids + 1;
                              if not Has_Evidence (Id) then
                                 Finding ("""" & Label & """ names " & Id & ", which no test or lane has");
                              end if;
                           end Visit;

                           procedure Visit_All is new For_Each_Id (Visit);
                        begin
                           Rows := Rows + 1;
                           Visit_All (Tests);
                           if Ids = 0 and then not (Starts (State, "prohibited") or else Starts (State, "deferred")
                                                    or else Starts (State, "not yet")
                                                    or else Starts (State, "not supported"))
                           then
                              Finding ("""" & Label & """ is " & State (State'First .. Natural'Min (State'Last,
                                       State'First + 30)) & " without a test");
                           end if;
                        end;
                     end if;
                  end;
               elsif In_Table then
                  In_Table := False;
               end if;
            end;
            Start := K + 1;
         end if;
      end loop;
      if Rows = 0 then
         Finding ("no feature table found in docs/PDF_SUBSET.md");
      end if;
      Ada.Text_IO.Put_Line ("check_subset:" & Rows'Image & " feature rows,"
                            & Natural (Evidence.Length)'Image & " test and lane names");
   end Check_Matrix;

   --  Phases that ROADMAP.md states as complete: rows "| <n> | ... | complete...".
   function Complete_Phases (Text : String) return Name_Sets.Set is
      Result : Name_Sets.Set;
      Start  : Positive := Text'First;
   begin
      for K in Text'Range loop
         if Text (K) = ASCII.LF then
            declare
               Line   : constant String := Text (Start .. K - 1);
               Second : constant Natural :=
                 (if Starts (Line, "| ") then Ada.Strings.Fixed.Index (Line (Line'First + 1 .. Line'Last), "|") else 0);
               Last   : constant Natural := Ada.Strings.Fixed.Index (Line, "|", Ada.Strings.Backward);
               Third  : constant Natural :=
                 (if Last > 1 then Ada.Strings.Fixed.Index (Line (Line'First .. Last - 1), "|", Ada.Strings.Backward)
                  else 0);
            begin
               if Second > 0 and then Third > Second then
                  declare
                     Phase : constant String := Trim (Line (Line'First + 1 .. Second - 1));
                  begin
                     if Phase'Length in 1 .. 2 and then (for all C of Phase => Is_Digit (C))
                       and then Starts (Trim (Line (Third + 1 .. Last - 1)), "complete")
                     then
                        Result.Include ((if Phase'Length = 1 then "0" & Phase else Phase));
                     end if;
                  end;
               end if;
            end;
            Start := K + 1;
         end if;
      end loop;
      return Result;
   end Complete_Phases;

   procedure Check_Phases (Plan : String; Roadmap : String) is
      Complete : constant Name_Sets.Set := Complete_Phases (Roadmap);
      Seen     : Name_Sets.Set;
      Checked  : Natural := 0;

      procedure Visit (Id : String) is
      begin
         if Id (Id'Last) /= '*' and then not Seen.Contains (Id) then
            Seen.Include (Id);
            if Complete.Contains (Id (Id'First + 1 .. Id'First + 2)) then
               Checked := Checked + 1;
               if not Has_Evidence (Id) then
                  Finding ("phase" & Id (Id'First + 1 .. Id'First + 2) & " is complete in ROADMAP.md but " & Id
                           & " has no test or lane");
               end if;
            end if;
         end if;
      end Visit;

      procedure Visit_All is new For_Each_Id (Visit);
   begin
      Visit_All (Plan);
      Ada.Text_IO.Put_Line ("check_subset:" & Natural (Complete.Length)'Image & " complete phases," & Checked'Image
                            & " of their acceptance IDs checked");
   end Check_Phases;

begin
   if not Ada.Directories.Exists ("pdflib.gpr") then
      Ada.Text_IO.Put_Line ("check_subset: run from the pdflib repository root");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   Collect_Tests ("tests/src");
   declare
      Lanes : constant String := Read ("tools/src/check_all.adb");
   begin
      Collect (Lanes, "Report");
      Collect (Lanes, "Command");
   end;
   Check_Matrix (Read ("docs/PDF_SUBSET.md"));
   Check_Phases (Read ("pdflib_implementation_plan.md"), Read ("docs/ROADMAP.md"));
   if Findings > 0 then
      Ada.Text_IO.Put_Line ("check_subset:" & Findings'Image & " findings");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Ada.Text_IO.Put_Line ("check_subset: every advertised capability and completed acceptance ID has evidence");
   end if;
end Check_Subset;
