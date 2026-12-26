separate (Pdflib.Page_Copies.Write)
procedure Put_Outline is
   Last : constant Natural := Items.Last_Index;
   type Links is array (0 .. Last) of Natural;
   First_Child, Last_Child, Next_Item, Previous_Item : Links := [others => 0];
   --  The entries that show below an entry when it is open, and below the root.
   Below : array (0 .. Last) of Long_Long_Integer := [others => 0];

   function Number_Of (Index : Natural) return Objects.Object_Number is
     (if Index = 0 then Outline_Root else Items (Index).Number);

   procedure Put_Link (Output : in out Writer.Output; Key : String; Index : Natural) is
   begin
      if Index > 0 then
         Output.Put ("/" & Key & " ");
         Output.Put_Integer (Long_Long_Integer (Items (Index).Number));
         Output.Put (" 0 R");
      end if;
   end Put_Link;

   procedure Put_Item (Index : Positive) is
      Item : constant Outline_Item := Items (Index);
      procedure Fill (Output : in out Writer.Output) is
         procedure Put_Entry (Key : String; Value : Objects.Object) is
         begin
            if not Objects.Is_Null (Value) then
               Output.Put ("/" & Key & " ");
               Put_Value (Output, Value, Item.Source);
            end if;
         end Put_Entry;
      begin
         Output.Put_Integer (Long_Long_Integer (Item.Number));
         Output.Put (" 0 obj" & ASCII.LF & "<</Title ");
         if Objects.Kind (Item.Title) = Objects.String_Object then
            Output.Put_Object (Item.Title);
         else
            Output.Put ("()");
         end if;
         Output.Put ("/Parent ");
         Output.Put_Integer (Long_Long_Integer (Number_Of (Item.Parent)));
         Output.Put (" 0 R");
         Put_Link (Output, "Prev", Previous_Item (Index));
         Put_Link (Output, "Next", Next_Item (Index));
         Put_Link (Output, "First", First_Child (Index));
         Put_Link (Output, "Last", Last_Child (Index));
         if Below (Index) > 0 then
            Output.Put ("/Count ");
            Output.Put_Integer (if Item.Open then Below (Index) else -Below (Index));
         end if;
         if Item.Given_Page > 0 then
            Output.Put ("/Dest[");
            Output.Put_Integer (Long_Long_Integer (Kids.Element (Item.Given_Page)));
            Output.Put (" 0 R/XYZ null null null]");
         end if;
         Put_Entry ("Dest", Item.Dest);
         Put_Entry ("A", Item.Action);
         Put_Entry ("C", Item.Colour);
         Put_Entry ("F", Item.Flags);
         Output.Put (">>" & ASCII.LF & "endobj" & ASCII.LF);
      end Fill;
   begin
      Offsets.Append (Written);
      Put_Object (Spare'Unchecked_Access, Fill'Access);
   end Put_Item;

   procedure Put_Root (Output : in out Writer.Output) is
   begin
      Output.Put_Integer (Long_Long_Integer (Outline_Root));
      Output.Put (" 0 obj" & ASCII.LF & "<</Type/Outlines");
      Put_Link (Output, "First", First_Child (0));
      Put_Link (Output, "Last", Last_Child (0));
      Output.Put ("/Count ");
      Output.Put_Integer (Below (0));
      Output.Put (">>" & ASCII.LF & "endobj" & ASCII.LF);
   end Put_Root;
begin
   if not (for some Item of Items => Item.Kept) then
      return;
   elsif Natural (Next) + Last >= Objects.Max_Object_Number then
      Result := Resource_Limit_Exceeded;
      return;
   end if;
   Outline_Root := Next;
   Next := Next + 1;
   for I in 1 .. Last loop
      if Items (I).Kept then
         Items (I).Number := Next;
         Next := Next + 1;
         declare
            P : constant Natural := Items (I).Parent;
         begin
            if Last_Child (P) = 0 then
               First_Child (P) := I;
            else
               Next_Item (Last_Child (P)) := I;
               Previous_Item (I) := Last_Child (P);
            end if;
            Last_Child (P) := I;
         end;
      end if;
   end loop;
   for I in reverse 1 .. Last loop
      if Items (I).Kept then
         Below (Items (I).Parent) := Below (Items (I).Parent) + 1 + (if Items (I).Open then Below (I) else 0);
      end if;
   end loop;
   Offsets.Append (Written);
   Put_Object (Spare'Unchecked_Access, Put_Root'Access);
   for I in 1 .. Last loop
      exit when Result /= Success;
      if Items (I).Kept then
         Put_Item (I);
      end if;
   end loop;
end Put_Outline;
