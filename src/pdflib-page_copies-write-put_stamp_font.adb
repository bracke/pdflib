separate (Pdflib.Page_Copies.Write)
procedure Put_Stamp_Font (Output : in out Writer.Output; Number : Objects.Object_Number) is
   LF : constant Character := ASCII.LF;
   All_Numbers : constant Internal.Embedded_Fonts.Numbers :=
     [Font_Number, Head_Number + 1, Head_Number + 2, Head_Number + 3, Head_Number + 4];
begin
   Output.Put (Decimal_Image (Long_Long_Integer (Number)) & " 0 obj" & LF);
   for K in All_Numbers'Range loop
      if All_Numbers (K) = Number then
         Face.Put_Object (Output, All_Numbers, K);
      end if;
   end loop;
   Output.Put (LF & "endobj" & LF);
end Put_Stamp_Font;
