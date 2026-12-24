separate (Pdflib.Internal.Content.Compile_Page)
procedure Run
  (Source            : in out Sources.Source;
   Content_Resources : Objects.Object;
   Form_Number       : Natural;
   Form_Stream       : Objects.Object := Objects.Null_Value)
is
   Saved_Place : constant Budgets.Location := Op.Here;
   Saved_Parts : constant Part_Vectors.Vector := C.Parts;
   Saved_Part  : constant Natural := C.Part;
   Saved_Off   : constant Byte_Count := C.Offset;
begin
   if Form_Number > 0 then
      C.Parts.Clear;
      C.Parts.Append
        (Stream_Part'(Start      => 0,
          Number     => Long_Long_Integer (Form_Number),
          Generation =>
            (if Objects.Kind (Form_Stream) = Objects.Stream_Object
             then Long_Long_Integer (Objects.Stream_Generation (Form_Stream))
             else Diagnostics.No_Value)));
   end if;
   C.Part := 0;
   Run_Stream (Source, Content_Resources, Form_Number);
   Op.Set_Location (Saved_Place);
   C.Parts := Saved_Parts;
   C.Part := Saved_Part;
   C.Offset := Saved_Off;
end Run;
