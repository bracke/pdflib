separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Dash (Lengths : Objects.Object; Phase : Objects.Object) is
   Total : Long_Float := 0.0;
   First : constant Positive := Natural (Target.Dashes.Length) + 1;
begin
   if Objects.Kind (Lengths) /= Objects.Array_Object or else not Objects.Is_Number (Phase)
     or else Objects.Number_Value (Phase) < 0.0
   then
      Bad_Operands;
      return;
   end if;
   for K in 1 .. Objects.Length (Lengths) loop
      if not Objects.Is_Number (Objects.Element (Lengths, K))
        or else Objects.Number_Value (Objects.Element (Lengths, K)) < 0.0
      then
         Bad_Operands;
         return;
      end if;
      Total := Total + Objects.Number_Value (Objects.Element (Lengths, K));
   end loop;
   if Objects.Length (Lengths) > 0 and then Total <= 0.0 then
      Bad_Operands;   --  all-zero pattern
      return;
   end if;
   Reserve (DD.Float_Bytes * Byte_Count (Objects.Length (Lengths)));
   if Result /= Success then
      return;
   end if;
   for K in 1 .. Objects.Length (Lengths) loop
      Target.Dashes.Append (Objects.Number_Value (Objects.Element (Lengths, K)));
   end loop;
   C.GS.Stroke.Dash := (First => First, Count => Objects.Length (Lengths));
   C.GS.Stroke.Dash_Phase := Objects.Number_Value (Phase);
   Result := Success;
end Set_Dash;
