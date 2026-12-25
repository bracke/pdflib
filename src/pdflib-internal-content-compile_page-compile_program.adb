separate (Pdflib.Internal.Content.Compile_Page)
procedure Compile_Program
  (Number     : Objects.Object_Number;
   Stream     : Objects.Object;
   Initial    : Geometry.Matrix;
   BBox_Clip  : Boolean;
   Uncoloured : Boolean;
   Program    : out DC.Item_Range)
is
   Dict        : constant Objects.Object := Objects.Stream_Dictionary (Stream);
   Inner       : Objects.Object := Objects.Null_Value;
   Data        : Byte_Buffers.Owned;
   Local       : Sources.Source;
   Saved_GS    : constant Graphics_State := C.GS;
   Saved_Ops   : constant Object_Vectors.Vector := C.Operands;
   Saved_Ctx   : constant Context_Kind := C.Context;
   Saved_Path  : constant Segment_Vectors.Vector := C.Path;
   Saved_Pend  : constant Clip_Kind := C.Pending;
   Saved_Cur   : constant Boolean := C.Has_Current;
   Saved_TM    : constant Geometry.Matrix := C.Text_Matrix;
   Saved_LM    : constant Geometry.Matrix := C.Line_Matrix;
   Saved_Known : constant Boolean := C.Matrix_Known;
   Saved_Space : constant Geometry.Matrix := C.Default_Space;
   Saved_Off   : constant Byte_Count := C.Offset;
   Saved_Hidden : constant Natural := C.Hidden_At;
   Saved_Condition : constant Natural := C.Condition;
   Saved_Marked : constant Natural := C.Marked;
   Saved_Marks  : constant Mark_Vectors.Vector := C.Marks;
   Saved_Struct : constant Objects.Object := Struct_Parents;

   --  A form's MCIDs belong to its own /StructParents entry.
   procedure Read_Struct_Parents is
   begin
      Struct_Parents := Objects.Null_Value;
      if not Parent_Tree.Is_Empty then
         declare
            Key : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Dict, "StructParents"), Key, Result);
            if Result /= Success then
               return;
            end if;
            Struct_Parents := Structure_Array (Key);
            if Result /= Success then
               return;
            end if;
         end;
      end if;
   end Read_Struct_Parents;
begin
   Program := (First => 1, Count => 0);
   if C.Programs.Contains (Number) then
      Program := C.Programs (Number);
      Result := Success;
      return;
   end if;
   if C.Active_Forms.Contains (Number) then
      Fail (Diag.Object_Cycle);
      return;
   end if;
   if Natural (C.Active_Forms.Length) >= Natural (Op.Profile.Nested_Forms) then
      Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
      return;
   end if;
   if Objects.Has_Key (Dict, "Resources") then
      Walk.Direct (Objects.Get (Dict, "Resources"), Inner, Result);
      if Result /= Success then
         return;
      end if;
   end if;
   Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
   if Result /= Success then
      return;
   end if;
   C.GS := (others => <>);
   C.GS.CTM := Initial;
   C.Operands.Clear;
   C.Context := Page_Level;
   C.Path.Clear;
   C.Pending := No_Clip;
   C.Has_Current := False;
   C.Text_Matrix := Geometry.Identity;
   C.Line_Matrix := Geometry.Identity;
   C.Matrix_Known := True;
   C.Default_Space := Initial;
   C.Hidden_At := 0;   --  a program is drawn wherever it is used
   C.Condition := 0;   --  and shown under the condition of the command that uses it
   C.Marked := 0;
   C.Marks.Clear;
   Read_Struct_Parents;
   if Result /= Success then
      return;
   end if;
   Begin_Program;
   if BBox_Clip then
      declare
         Box : DD.Box_Values;
      begin
         if not Box_Entry (Dict, "BBox", Box) then
            return;
         end if;
         Clip_To (Box);
         if Result /= Success then
            return;
         end if;
      end;
   end if;
   if Uncoloured then
      C.Uncoloured := C.Uncoloured + 1;
   end if;
   C.Active_Forms.Insert (Number);
   Byte_Buffers.Give_To_Source (Data, Local);
   Run (Local, Inner, Natural (Number), Stream);
   C.Active_Forms.Delete (Number);
   if Uncoloured then
      C.Uncoloured := C.Uncoloured - 1;
   end if;
   if Result /= Success then
      return;
   end if;
   End_Program (Program);
   C.Programs.Insert (Number, Program);
   C.GS := Saved_GS;
   C.Operands := Saved_Ops;
   C.Context := Saved_Ctx;
   C.Path := Saved_Path;
   C.Pending := Saved_Pend;
   C.Has_Current := Saved_Cur;
   C.Text_Matrix := Saved_TM;
   C.Line_Matrix := Saved_LM;
   C.Matrix_Known := Saved_Known;
   C.Default_Space := Saved_Space;
   C.Offset := Saved_Off;
   C.Hidden_At := Saved_Hidden;
   C.Condition := Saved_Condition;
   C.Marked := Saved_Marked;
   C.Marks := Saved_Marks;
   Struct_Parents := Saved_Struct;
   Result := Success;
end Compile_Program;
