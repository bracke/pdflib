with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Generated_Units; use Generated_Units;

separate (Import_Assets)
procedure Verify_Manifest is
   Listed : Text_Vectors.Vector;

   --  Reports a file under Directory (Relative to share/) that share/ASSETS.md does not list.
   procedure Walk (Directory, Relative : String) is
      use Ada.Directories;
      Search : Search_Type;
      Item   : Directory_Entry_Type;
   begin
      Start_Search (Search, Directory, "");
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Simple_Name (Item);
            Path : constant String := (if Relative = "" then Name else Relative & "/" & Name);
         begin
            if Name /= "." and then Name /= ".." then
               if Kind (Item) = Ada.Directories.Directory then
                  Walk (Full_Name (Item), Path);
               elsif Path /= "ASSETS.md" and then not Listed.Contains (To_Unbounded_String (Path)) then
                  Ada.Text_IO.Put_Line ("not in share/ASSETS.md: " & Path);
                  Failed := True;
               end if;
            end if;
         end;
      end loop;
      End_Search (Search);
   end Walk;

   --  Records the file Path listed with SHA-256 Digest and checks that it exists with that checksum.
   procedure Check_Listed (Path, Digest : String) is
   begin
      Listed.Append (To_Unbounded_String (Path));
      if not Ada.Directories.Exists ("share/" & Path) then
         Ada.Text_IO.Put_Line ("missing asset: " & Path);
         Failed := True;
      elsif Hex_Digest (Read ("share/" & Path)) /= Digest then
         Ada.Text_IO.Put_Line ("checksum differs: " & Path);
         Failed := True;
      end if;
   end Check_Listed;

   --  Checks a line of share/ASSETS.md when it is a "| `path` | `sha256` |" table row.
   procedure Check_Line (Text : String) is
      Open_1, Close_1, Open_2 : Natural;
   begin
      if Text'Length > 75 and then Text (Text'First .. Text'First + 2) = "| `" then
         Open_1 := Text'First + 2;
         Close_1 := Ada.Strings.Fixed.Index (Text, "`", Open_1 + 1);
         Open_2 := (if Close_1 = 0 then 0 else Ada.Strings.Fixed.Index (Text, "`", Close_1 + 1));
         if Open_2 /= 0 and then Open_2 + 65 <= Text'Last and then Text (Open_2 + 65) = '`' then
            Check_Listed (Text (Open_1 + 1 .. Close_1 - 1), Text (Open_2 + 1 .. Open_2 + 64));
         end if;
      end if;
   end Check_Line;
begin
   for Line of Lines (Read ("share/ASSETS.md")) loop
      Check_Line (To_String (Line));
   end loop;
   if Listed.Is_Empty then
      Ada.Text_IO.Put_Line ("share/ASSETS.md lists no checksums");
      Failed := True;
   end if;
   Walk ("share", "");
end Verify_Manifest;
