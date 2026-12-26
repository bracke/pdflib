separate (Pdflib.Page_Copies.Write)
procedure Take_Given_Outline is
   --  The index of the latest entry at each level.
   Latest : array (0 .. Max_Outline_Depth) of Natural := [others => 0];

   function Title_Of (Text : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String) return Objects.Object is
      Bytes : Byte_Array (1 .. 2 + 4 * Max_Title);
      Last : Natural := 0;
      procedure Put_Unit (Unit : Natural) is
      begin
         Bytes (Last + 1) := Byte (Unit / 256);
         Bytes (Last + 2) := Byte (Unit mod 256);
         Last := Last + 2;
      end Put_Unit;
   begin
      Put_Unit (16#FEFF#);
      for C of Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Text) loop
         declare
            Code : constant Natural := Wide_Wide_Character'Pos (C);
         begin
            if Code in 16#D800# .. 16#DFFF# then
               Put_Unit (16#FFFD#);
            elsif Code > 16#FFFF# then
               Put_Unit (16#D800# + (Code - 16#1_0000#) / 1024);
               Put_Unit (16#DC00# + (Code - 16#1_0000#) mod 1024);
            else
               Put_Unit (Code);
            end if;
         end;
      end loop;
      return Objects.Make_String (Bytes (1 .. Last), Hex => True);
   end Title_Of;
begin
   Items.Clear;
   for E of Outline loop
      Items.Append (Outline_Item'(Source => 1, Title => Title_Of (E.Title), Open => E.Open,
                                  Parent => Latest (E.Level - 1), Kept => True, Given_Page => E.Page,
                                  others => <>));
      Latest (E.Level) := Items.Last_Index;
   end loop;
end Take_Given_Outline;
