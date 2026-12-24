separate (Pdflib.Internal.Content.Compile_Page)
procedure Run_Glyph (F : Fonts.Font; Code : Natural; Glyph_Space : Geometry.Matrix) is
   Raw         : constant Objects.Object := Fonts.Procedure_Of (F, Code);
   Number      : constant Objects.Object_Number := Objects.Reference_Value (Raw).Number;
   Stream      : Objects.Object;
   Inner       : Objects.Object := Fonts.Type3_Resources (F);
   Data        : Byte_Buffers.Owned;
   Local       : Sources.Source;
   Saved_Ops   : constant Object_Vectors.Vector := C.Operands;
   Saved_Ctx   : constant Context_Kind := C.Context;
   Saved_Path  : constant Segment_Vectors.Vector := C.Path;
   Saved_Pend  : constant Clip_Kind := C.Pending;
   Saved_Cur   : constant Boolean := C.Has_Current;
   Saved_TM    : constant Geometry.Matrix := C.Text_Matrix;
   Saved_LM    : constant Geometry.Matrix := C.Line_Matrix;
   Saved_Known : constant Boolean := C.Matrix_Known;
   Saved_Space : constant Geometry.Matrix := C.Default_Space;
   Saved_Clip  : constant Segment_Vectors.Vector := C.Text_Clip;
   Saved_CText : constant Boolean := C.Clip_Text;
   Saved_Off   : constant Byte_Count := C.Offset;
   Saved_Uncol : constant Natural := C.Uncoloured_Glyph;

   --  The ink of a d1 glyph: its box in canonical space.
   procedure Record_Glyph_Ink is
   begin
      if C.Has_Glyph_Box and then not Target.Clusters.Is_Empty then
         declare
            B    : constant Geometry.Rectangle := C.Glyph_Box;
            Low  : Geometry.Point := (Long_Float'Last, Long_Float'Last);
            High : Geometry.Point := (Long_Float'First, Long_Float'First);
            Last : DD.Cluster renames Target.Clusters.Reference (Target.Clusters.Last_Index);
            type Corners is array (1 .. 4) of Geometry.Point;
         begin
            for Corner of Corners'
              [B.Lower_Left, (B.Upper_Right.X, B.Lower_Left.Y), B.Upper_Right, (B.Lower_Left.X, B.Upper_Right.Y)]
            loop
               declare
                  P : constant Geometry.Point := Geometry.Apply (Glyph_Space, Corner);
               begin
                  Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
                  High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
               end;
            end loop;
            Last.Ink := (Low, High);
            Last.Has_Ink := True;
         end;
      end if;
   end Record_Glyph_Ink;
begin
   if not Bounded (Glyph_Space) then
      Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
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
   Walk.Direct (Raw, Stream, Result);
   if Result /= Success then
      return;
   end if;
   if Objects.Kind (Stream) /= Objects.Stream_Object then
      Fail (Diag.Font_Invalid);
      return;
   end if;
   if Objects.Is_Null (Inner) then
      Inner := C.Resources;
   end if;
   Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
   if Result /= Success then
      return;
   end if;
   Push_State;
   if Result /= Success then
      return;
   end if;
   C.GS.CTM := Glyph_Space;
   C.Operands.Clear;
   C.Context := Page_Level;
   C.Path.Clear;
   C.Pending := No_Clip;
   C.Has_Current := False;
   C.Default_Space := Glyph_Space;
   C.Has_Glyph_Box := False;
   C.Expect_Setter := True;
   C.In_Glyph := C.In_Glyph + 1;
   C.Active_Forms.Insert (Number);
   Byte_Buffers.Give_To_Source (Data, Local);
   Run (Local, Inner, Natural (Number), Stream);
   C.Active_Forms.Delete (Number);
   C.In_Glyph := C.In_Glyph - 1;
   C.Uncoloured_Glyph := Saved_Uncol;
   if Result = Success and then C.Expect_Setter then
      C.Expect_Setter := False;
      Fail (Diag.Font_Invalid);   --  an empty procedure: no d0 or d1
   end if;
   C.Expect_Setter := False;
   if Result /= Success then
      return;
   end if;
   Pop_State;
   if Result /= Success then
      return;
   end if;
   C.Operands := Saved_Ops;
   C.Context := Saved_Ctx;
   C.Path := Saved_Path;
   C.Pending := Saved_Pend;
   C.Has_Current := Saved_Cur;
   C.Text_Matrix := Saved_TM;
   C.Line_Matrix := Saved_LM;
   C.Matrix_Known := Saved_Known;
   C.Default_Space := Saved_Space;
   C.Text_Clip := Saved_Clip;
   C.Clip_Text := Saved_CText;
   C.Offset := Saved_Off;
   Record_Glyph_Ink;
   C.Has_Glyph_Box := False;
   Result := Success;
end Run_Glyph;
