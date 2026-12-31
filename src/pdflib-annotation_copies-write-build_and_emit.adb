separate (Pdflib.Annotation_Copies.Write)
procedure Build_And_Emit (State : not null Internal.Document_State.State_Access) is
   Source : constant not null access Internal.Sources.Source := State.Store.Source;
   Index : constant not null access Internal.Cross_References.Index := State.Store.Index;
   Trailer : constant Objects.Object := Index.Trailer;
   Base : constant Byte_Count := Source.Length;
   Op : aliased Internal.Budgets.Operation;
   Update : aliased Internal.Byte_Buffers.Builder;
   Output : Writer.Output (Update'Access);
   Placed_At : Offset_Maps.Map;
   Added : Page_Maps.Map;
   Next : Objects.Object_Number := 0;
   --  The page tree node written for a page list rebuilt from loose pages (D53), or 0.
   Tree : Objects.Object_Number := 0;
   Prev : Byte_Count := 0;
   --  A repaired document's cross-reference cannot be trusted: the update lists every object, as the
   --  repair found it, without /Prev, so a reader needs no repair (D52).
   Complete : constant Boolean := State.Repaired or else Index.Reconstructed;
   --  The font object of this update's text, once made: Helvetica, or with a font file (D65) the first of
   --  Font_Numbers, whose objects are written after everything that draws with it.
   Font : Objects.Object_Number := 0;
   Font_Numbers : Internal.Embedded_Fonts.Numbers := [others => 0];
   --  The signature (D57): its key, its field and dictionary, where in the update its byte range's last three
   --  numbers start and its /Contents begins with '<', and how many bytes /Contents has room for.
   Signer : Internal.Signing.Signer;
   Signature_Field, Signature_Dict : Objects.Object_Number := 0;
   Range_At, Contents_At : Natural := 0;
   Room : Natural := 0;

   function Here return Byte_Count is (Base + Byte_Count (Update.Length));

   --  Text as Latin-1 bytes, for a string written through Put_Hex.
   function Latin_1 (Text : String) return Byte_Array is ([for C of Text => Character'Pos (C)]);

   procedure Allocate (Number : out Objects.Object_Number) is
   begin
      Number := Next;
      if Next < Objects.Max_Object_Number then
         Next := Next + 1;
      elsif Output.Result = Success then
         Output.Result := Resource_Limit_Exceeded;
      end if;
   end Allocate;

   procedure Begin_Object (Number : Objects.Object_Number; Generation : Objects.Generation_Number := 0) is
   begin
      Placed_At.Include (Number, (Generation, Here, others => <>));
      Output.Number := Number;
      Output.Generation := Generation;
      Output.Put_Integer (Long_Long_Integer (Number));
      Output.Put (" ");
      Output.Put_Integer (Long_Long_Integer (Generation));
      Output.Put (" obj" & LF);
   end Begin_Object;

   procedure End_Object is
   begin
      Output.Number := 0;
      Output.Put (LF & "endobj" & LF);
   end End_Object;

   procedure Put_Reference (Number : Objects.Object_Number; Generation : Objects.Generation_Number := 0) is
   begin
      Output.Put (" ");
      Output.Put_Integer (Long_Long_Integer (Number));
      Output.Put (" ");
      Output.Put_Integer (Long_Long_Integer (Generation));
      Output.Put (" R");
   end Put_Reference;

   procedure Put_Point (P : Geometry.Point) is
   begin
      Output.Put (" ");
      Output.Put_Real (P.X);
      Output.Put (" ");
      Output.Put_Real (P.Y);
   end Put_Point;

   procedure Put_Rect (Low, High : Geometry.Point) is
   begin
      Output.Put ("/Rect[");
      Put_Point (Low);
      Put_Point (High);
      Output.Put ("]");
   end Put_Rect;

   procedure Put_Colour (C : Colour) is
   begin
      Output.Put ("/C[");
      Output.Put_Real (C.Red);
      Output.Put (" ");
      Output.Put_Real (C.Green);
      Output.Put (" ");
      Output.Put_Real (C.Blue);
      Output.Put ("]");
   end Put_Colour;

   --  /Contents, /NM, /M and /P, common to both kinds.
   procedure Put_Common (M : Markup) is
      Valid : Boolean;
      Page : constant Objects.Reference := Internal.Page_Tree.Element (State.Pages, M.Page).Ref;
   begin
      if Length (M.Contents) > 0 then
         Output.Put ("/Contents");
         Output.Put_Hex (Text_String (To_String (M.Contents), Valid));
      end if;
      if Length (M.Name) > 0 then
         Output.Put ("/NM");
         Output.Put_Hex (Text_String (To_String (M.Name), Valid));
      end if;
      if M.Modified (1) /= ' ' then
         if Output.Guard = null then
            Output.Put ("/M(D:" & M.Modified & "Z)");
         else
            Output.Put ("/M");
            Output.Put_Hex (Latin_1 ("D:" & M.Modified & "Z"));
         end if;
      end if;
      Output.Put ("/P");
      Put_Reference (Page.Number, Page.Generation);
   end Put_Common;

   --  A Form XObject that fills the quads with the colour in Multiply blend mode.
   procedure Put_Appearance
     (Number : Objects.Object_Number; M : Markup; Low, High : Geometry.Point)
   is
      Content : aliased Internal.Byte_Buffers.Builder;
      Drawing : Writer.Output (Content'Access);
      Owned : Internal.Byte_Buffers.Owned;
   begin
      Content.Start (Op'Unchecked_Access, Update_Ceiling);
      Drawing.Put ("/G0 gs ");
      Drawing.Put_Real (M.Colour.Red);
      Drawing.Put (" ");
      Drawing.Put_Real (M.Colour.Green);
      Drawing.Put (" ");
      Drawing.Put_Real (M.Colour.Blue);
      Drawing.Put (" rg" & LF);
      for Q of M.Quads loop
         for K in Q'Range loop
            declare
               P : constant Geometry.Point := Geometry.Apply (Transforms (M.Page), Q (K));
            begin
               Drawing.Put_Real (P.X);
               Drawing.Put (" ");
               Drawing.Put_Real (P.Y);
               Drawing.Put (if K = 1 then " m " else " l ");
            end;
         end loop;
         Drawing.Put ("h" & LF);
      end loop;
      Drawing.Put ("f" & LF);
      if Drawing.Result /= Success then
         Output.Result := (if Output.Result = Success then Drawing.Result else Output.Result);
         return;
      end if;
      Content.Finish (Owned, Output.Result);
      if Output.Result /= Success then
         return;
      end if;
      Begin_Object (Number);
      Output.Put ("<</Type/XObject/Subtype/Form/BBox[");
      Put_Point (Low);
      Put_Point (High);
      Output.Put ("]/Resources<</ExtGState<</G0<</Type/ExtGState/BM/Multiply>>>>>>");
      Output.Put_Stream_Data (Owned.Data (1 .. Owned.Length));
      End_Object;
   end Put_Appearance;

   procedure Put_Highlight (Number : Objects.Object_Number; M : Markup) is
      Look : Objects.Object_Number;
      Low : Geometry.Point := (Long_Float'Last, Long_Float'Last);
      High : Geometry.Point := (Long_Float'First, Long_Float'First);
      --  QuadPoints run upper left, upper right, lower left, lower right.
      Order : constant array (1 .. 4) of Positive := [4, 3, 1, 2];
   begin
      Allocate (Look);
      for Q of M.Quads loop
         for P of Q loop
            declare
               D : constant Geometry.Point := Geometry.Apply (Transforms (M.Page), P);
            begin
               Low := (Long_Float'Min (Low.X, D.X), Long_Float'Min (Low.Y, D.Y));
               High := (Long_Float'Max (High.X, D.X), Long_Float'Max (High.Y, D.Y));
            end;
         end loop;
      end loop;
      Begin_Object (Number);
      Output.Put ("<</Type/Annot/Subtype/Highlight");
      Put_Rect (Low, High);
      Output.Put ("/QuadPoints[");
      for Q of M.Quads loop
         for K of Order loop
            Put_Point (Geometry.Apply (Transforms (M.Page), Q (K)));
         end loop;
      end loop;
      Output.Put ("]");
      Put_Colour (M.Colour);
      Output.Put ("/F 4/AP<</N");
      Put_Reference (Look);
      Output.Put (">>");
      Put_Common (M);
      Output.Put (">>");
      End_Object;
      Put_Appearance (Look, M, Low, High);
   end Put_Highlight;

   procedure Put_Note (Number : Objects.Object_Number; M : Markup) is
      P : constant Geometry.Point := Geometry.Apply (Transforms (M.Page), M.Anchor);
   begin
      Begin_Object (Number);
      Output.Put ("<</Type/Annot/Subtype/Text");
      Put_Rect ((P.X - 10.0, P.Y - 10.0), (P.X + 10.0, P.Y + 10.0));
      Output.Put ("/Name/Comment/Open false");
      Put_Colour (M.Colour);
      Output.Put ("/F 28");
      Put_Common (M);
      Output.Put (">>");
      End_Object;
   end Put_Note;

   --  An ink, rectangle, ellipse or free text annotation and its appearance (D44), drawn in canonical
   --  page space through the form's /Matrix.
   --  A drawing's /Name, /Vertices, /L or /InkList, its points in default space.
   procedure Put_Points (M : Markup; Transform : Geometry.Matrix) is
   begin
      if M.Kind = Stamp and then Internal.Drawings.Stamp_Name (M)'Length > 0 then
         Output.Put ("/Name/" & Internal.Drawings.Stamp_Name (M));
      end if;
      if M.Kind = Polygon then
         Output.Put ("/Vertices[");
         for P of M.Strokes (1) loop
            Put_Point (Geometry.Apply (Transform, P));
         end loop;
         Output.Put ("]");
      end if;
      if M.Kind = Line then
         Output.Put ("/L[");
         Put_Point (Geometry.Apply (Transform, M.Anchor));
         Put_Point (Geometry.Apply (Transform, M.Line_End));
         Output.Put ("]" & (if M.Arrow then "/LE[/None/OpenArrow]" else ""));
      end if;
      if M.Kind = Ink then
         Output.Put ("/InkList[");
         for S of M.Strokes loop
            Output.Put ("[");
            for P of S loop
               Put_Point (Geometry.Apply (Transform, P));
            end loop;
            Output.Put ("]");
         end loop;
         Output.Put ("]");
      end if;
   end Put_Points;

   --  Makes Font when this update first needs it.
   procedure Need_Font is
   begin
      if Font /= 0 then
         return;
      elsif Embedded then
         for K in Font_Numbers'Range loop
            Allocate (Font_Numbers (K));
         end loop;
         Font := Font_Numbers (1);
      else
         Allocate (Font);
         Begin_Object (Font);
         Output.Put ("<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>");
         End_Object;
      end if;
   end Need_Font;

   --  An embedded font's objects, for the glyphs drawn.
   procedure Put_Font is
   begin
      if Embedded and then Font /= 0 then
         for K in Font_Numbers'Range loop
            Begin_Object (Font_Numbers (K));
            Face.Put_Object (Output, Font_Numbers, K);
            End_Object;
         end loop;
      end if;
   end Put_Font;

   procedure Put_Drawing (Number : Objects.Object_Number; M : Markup) is
      Look : Objects.Object_Number;
      Transform : constant Geometry.Matrix := Transforms (M.Page);
      Box : constant Geometry.Rectangle := Internal.Drawings.Bounds (M);
      Shown : constant Geometry.Rectangle := Geometry.Transform_Bounds (Transform, Box);
      Content : constant String :=
        (if M.Marker then "/G0 gs" & LF else "")
        & Internal.Drawings.Content (M, Box, (if Embedded then Face'Access else null), Display);
   begin
      Allocate (Look);
      if M.Kind in Free_Text | Stamp then
         Need_Font;
      end if;
      Begin_Object (Number);
      Output.Put ("<</Type/Annot/Subtype/" & Internal.Drawings.Subtype_Name (M.Kind));
      Put_Rect (Shown.Lower_Left, Shown.Upper_Right);
      if M.Kind = Free_Text then
         if Output.Guard = null then
            Output.Put ("/DA" & Internal.Field_Text.Literal (Internal.Drawings.DA (M)));
         else
            --  Encrypted, the string goes through Put_Hex like every other (D52).
            Output.Put ("/DA");
            Output.Put_Hex (Latin_1 (Internal.Drawings.DA (M)));
         end if;
      else
         Put_Colour (M.Colour);
         Output.Put ("/BS<</W ");
         Output.Put_Real (M.Line_Width);
         Output.Put (">>" & (if M.Marker then "/CA 0.5" else ""));
      end if;
      Put_Points (M, Transform);
      Output.Put ("/F 4/AP<</N");
      Put_Reference (Look);
      Output.Put (">>");
      Put_Common (M);
      Output.Put (">>");
      End_Object;
      Begin_Object (Look);
      Output.Put ("<</Type/XObject/Subtype/Form/BBox[");
      Put_Point (Box.Lower_Left);
      Put_Point (Box.Upper_Right);
      Output.Put ("]/Matrix[");
      declare
         type Numbers is array (1 .. 6) of Long_Float;
         Entries : constant Numbers :=
           [Transform.A, Transform.B, Transform.C, Transform.D, Transform.E, Transform.F];
      begin
         for V of Entries loop
            Output.Put (" ");
            Output.Put_Real (V);
         end loop;
      end;
      Output.Put ("]");
      if M.Kind in Free_Text | Stamp then
         Output.Put ("/Resources<</Font<</Helv");
         Put_Reference (Font);
         Output.Put (">>>>");
      elsif M.Marker then
         Output.Put ("/Resources<</ExtGState<</G0<</Type/ExtGState/BM/Multiply>>>>>>");
      end if;
      Output.Put_Stream_Data (Content);
      End_Object;
   end Put_Drawing;

   --  Annotations that leave their page, with their pop-ups (D45).
   Removed : Number_Sets.Set;

   --  The page dictionary again, without the removed annotations and with the added ones at the end of /Annots.
   --  A page's /Annots: those it had, less the removed ones, then the added Numbers.
   procedure Put_Annots (Annots : Objects.Object; Numbers : Number_Vectors.Vector) is
   begin
      Output.Put ("/Annots[");
      if Objects.Kind (Annots) = Objects.Array_Object then
         for I in 1 .. Objects.Length (Annots) loop
            declare
               Item : constant Objects.Object := Objects.Element (Annots, I);
            begin
               if Objects.Kind (Item) /= Objects.Reference_Object
                 or else not Removed.Contains (Objects.Reference_Value (Item).Number)
               then
                  Output.Put_Object (Item);
                  Output.Put (" ");
               end if;
            end;
         end loop;
      end if;
      for N of Numbers loop
         Put_Reference (N);
      end loop;
      Output.Put ("]");
   end Put_Annots;

   --  A page written again with its added annotations; under a new tree (D53) also with /Parent naming it
   --  and the attributes it inherited written on the page.
   procedure Put_Page (Walk : in out Internal.Resolver.Traversal; Page : Positive; Numbers : Number_Vectors.Vector)
   is
      Item : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
      Ref : constant Objects.Reference := Item.Ref;
      Dict, Annots : Objects.Object;
      function Inherited (Key : String) return Boolean is
        (Tree /= 0 and then (Key = "Parent" or else Key = "Resources" or else Key = "MediaBox"
                              or else Key = "CropBox" or else Key = "Rotate"));
      procedure Put_Entry (Key : String; Value : Objects.Object) is
      begin
         if Objects.Kind (Value) /= Objects.Null_Object then
            Output.Put_Name (Key);
            Output.Put (" ");
            Output.Put_Object (Value);
         end if;
      end Put_Entry;
   begin
      Walk.Resolve (Ref, Dict, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Dict, "Annots"), Annots, Result);
      end if;
      if Result = Success and then Objects.Kind (Dict) /= Objects.Dictionary_Object then
         Result := Invalid_Document;
      end if;
      if Result /= Success then
         return;
      end if;
      Begin_Object (Ref.Number, Ref.Generation);
      Output.Put ("<<");
      for I in 1 .. Objects.Length (Dict) loop
         if Objects.Key_At (Dict, I) /= "Annots" and then not Inherited (Objects.Key_At (Dict, I)) then
            Output.Put_Name (Objects.Key_At (Dict, I));
            Output.Put (" ");
            Output.Put_Object (Objects.Value_At (Dict, I));
         end if;
      end loop;
      if Tree /= 0 then
         Output.Put ("/Parent");
         Put_Reference (Tree);
         Put_Entry ("Resources", Item.Resources);
         Put_Entry ("MediaBox", Item.Media_Box);
         Put_Entry ("CropBox", Item.Crop_Box);
         Put_Entry ("Rotate", Item.Rotate);
      end if;
      if Objects.Kind (Annots) = Objects.Array_Object or else not Numbers.Is_Empty then
         Put_Annots (Annots, Numbers);
      end if;
      Output.Put (">>");
      End_Object;
   end Put_Page;

   function Padded (Value : Byte_Count; Width : Positive) return String is
      Digits_Text : String (1 .. Width) := [others => '0'];
      Rest : Byte_Count := Value;
   begin
      for I in reverse Digits_Text'Range loop
         Digits_Text (I) := Character'Val (Character'Pos ('0') + Natural (Rest mod 10));
         Rest := Rest / 10;
      end loop;
      return Digits_Text;
   end Padded;

   --  /Root, /Info, /ID and /Encrypt of the source's trailer, and /Prev unless the table is complete.
   procedure Put_Trailer_Entries is
   begin
      if Objects.Has_Key (Trailer, "Encrypt") then
         Output.Put ("/Encrypt ");
         Output.Put_Object (Objects.Get (Trailer, "Encrypt"));
      end if;
      Output.Put ("/Root");
      if State.Found_Catalog.Number /= 0 then
         Put_Reference (State.Found_Catalog.Number, State.Found_Catalog.Generation);
      else
         Output.Put (" ");
         Output.Put_Object (Objects.Get (Trailer, "Root"));
      end if;
      if Objects.Kind (Objects.Get (Trailer, "Info")) = Objects.Reference_Object then
         Output.Put ("/Info ");
         Output.Put_Object (Objects.Get (Trailer, "Info"));
      end if;
      if Objects.Kind (Objects.Get (Trailer, "ID")) = Objects.Array_Object then
         Output.Put ("/ID");
         Output.Put_Object (Objects.Get (Trailer, "ID"));
      end if;
      if not Complete then
         Output.Put ("/Prev ");
         Output.Put_Integer (Long_Long_Integer (Prev));
      end if;
   end Put_Trailer_Entries;

   --  For a complete table: object 0 and the source's objects the update does not replace.
   procedure Add_Source_Rows is
      Value : Internal.Cross_References.Xref_Entry;
      Found : Boolean;
      use type Internal.Cross_References.Entry_Kind;
   begin
      Placed_At.Include (0, (Generation => 65_535, Kind => Free_Row, others => <>));
      for Ref of Index.In_File_Order loop
         if not Placed_At.Contains (Ref.Number) then
            Index.Find (Ref.Number, Value, Found);
            if Found and then Value.Kind = Internal.Cross_References.Offset_Entry then
               Placed_At.Include (Ref.Number, (Value.Generation, Value.Offset, Offset_Row, 0, 0));
            elsif Found and then Value.Kind = Internal.Cross_References.Compressed_Entry
              and then Value.Index <= 65_535
            then
               Placed_At.Include (Ref.Number, (0, 0, Member_Row, Value.Stream, Value.Index));
            end if;
         end if;
      end loop;
   end Add_Source_Rows;

   --  Members of object streams need a cross-reference stream.
   function Has_Members return Boolean is
     (for some P of Placed_At => P.Kind = Member_Row);

   --  Consecutive runs of the written numbers, as "first count" pairs, for subsections and /Index.
   procedure For_Each_Run (Action : not null access procedure (First : Objects.Object_Number; Size : Positive)) is
      First : Objects.Object_Number := 0;
      Size : Natural := 0;
   begin
      for C in Placed_At.Iterate loop
         declare
            N : constant Objects.Object_Number := Offset_Maps.Key (C);
         begin
            if Size > 0 and then N = First + Objects.Object_Number (Size) then
               Size := Size + 1;
            else
               if Size > 0 then
                  Action (First, Size);
               end if;
               First := N;
               Size := 1;
            end if;
         end;
      end loop;
      if Size > 0 then
         Action (First, Size);
      end if;
   end For_Each_Run;

   procedure Classic_Table is
      Start : constant Byte_Count := Here;
      procedure Subsection (First : Objects.Object_Number; Size : Positive) is
      begin
         Output.Put_Integer (Long_Long_Integer (First));
         Output.Put (" ");
         Output.Put_Integer (Long_Long_Integer (Size));
         Output.Put (LF);
         for N in First .. First + Objects.Object_Number (Size - 1) loop
            Output.Put (Padded (Placed_At (N).Offset, 10) & " "
                        & Padded (Byte_Count (Placed_At (N).Generation), 5)
                        & (if Placed_At (N).Kind = Free_Row then " f" else " n") & ASCII.CR & ASCII.LF);
         end loop;
      end Subsection;
   begin
      Output.Put ("xref" & LF);
      For_Each_Run (Subsection'Access);
      Output.Put ("trailer" & LF & "<</Size ");
      Output.Put_Integer (Long_Long_Integer (Next));
      Put_Trailer_Entries;
      Output.Put (">>" & LF & "startxref" & LF);
      Output.Put_Integer (Long_Long_Integer (Start));
      Output.Put (LF & "%%EOF" & LF);
   end Classic_Table;

   procedure Stream_Table is
      Number : Objects.Object_Number;
      Start : constant Byte_Count := Here;
      Width : Positive := 4;
      procedure Index_Pair (First : Objects.Object_Number; Size : Positive) is
      begin
         Output.Put_Integer (Long_Long_Integer (First));
         Output.Put (" ");
         Output.Put_Integer (Long_Long_Integer (Size));
         Output.Put (" ");
      end Index_Pair;
   begin
      Allocate (Number);
      Placed_At.Include (Number, (0, Start, others => <>));
      if Start >= 2 ** 32 then
         Width := 8;
      end if;
      Output.Put_Integer (Long_Long_Integer (Number));
      Output.Put (" 0 obj" & LF & "<</Type/XRef/Size ");
      Output.Put_Integer (Long_Long_Integer (Next));
      Output.Put ("/W[1 ");
      Output.Put_Integer (Long_Long_Integer (Width));
      Output.Put (" 2]/Index[");
      For_Each_Run (Index_Pair'Access);
      Output.Put ("]");
      Put_Trailer_Entries;
      Output.Put ("/Length ");
      Output.Put_Integer (Long_Long_Integer (Natural (Placed_At.Length) * (3 + Width)));
      Output.Put (">>" & LF & "stream" & LF);
      for P of Placed_At loop
         declare
            Row : Byte_Array (1 .. 3 + Width);
            Rest : Byte_Count := P.Offset;
            Third : constant Natural := (if P.Kind = Member_Row then P.Member else Natural (P.Generation));
         begin
            Row (1) := (case P.Kind is when Free_Row => 0, when Offset_Row => 1, when Member_Row => 2);
            if P.Kind = Member_Row then
               Rest := Byte_Count (P.Stream);
            elsif P.Kind = Free_Row then
               Rest := 0;
            end if;
            for I in reverse 2 .. 1 + Width loop
               Row (I) := Byte (Rest mod 256);
               Rest := Rest / 256;
            end loop;
            Row (2 + Width) := Byte (Third / 256 mod 256);
            Row (3 + Width) := Byte (Third mod 256);
            Output.Put (Row);
         end;
      end loop;
      Output.Put (LF & "endstream" & LF & "endobj" & LF & "startxref" & LF);
      Output.Put_Integer (Long_Long_Integer (Start));
      Output.Put (LF & "%%EOF" & LF);
   end Stream_Table;

   --  The numbers of the annotations, allocated in order from the trailer's /Size.
   procedure Plan is
      Size : constant Objects.Object := Objects.Get (Trailer, "Size");
      Room : constant Long_Long_Integer :=
        Long_Long_Integer (Objects.Max_Object_Number) - 2 * Long_Long_Integer (Items.Length) - 2;
      Highest : Long_Long_Integer := 0;
   begin
      if Complete then
         --  The repaired trailer's /Size may be short of the objects the repair found.
         for Ref of Index.In_File_Order loop
            Highest := Long_Long_Integer'Max (Highest, Long_Long_Integer (Ref.Number));
         end loop;
         if Objects.Kind (Size) = Objects.Integer_Object then
            Highest := Long_Long_Integer'Max (Highest, Objects.Integer_Value (Size) - 1);
         end if;
         if Highest + 1 > Room
           or else (State.Found_Catalog.Number = 0
                    and then Objects.Kind (Objects.Get (Trailer, "Root")) /= Objects.Reference_Object)
         then
            Result := Invalid_Document;
            return;
         end if;
         Next := Objects.Object_Number (Highest + 1);
         Result := Success;
         return;
      end if;
      if Objects.Kind (Size) /= Objects.Integer_Object or else Objects.Integer_Value (Size) not in 1 .. Room
        or else Objects.Kind (Objects.Get (Trailer, "Root")) /= Objects.Reference_Object
      then
         Result := Invalid_Document;
         return;
      end if;
      Next := Objects.Object_Number (Objects.Integer_Value (Size));
      Last_Start (Source, Prev, Result);
   end Plan;

   procedure Put_Annotations is
      Number : Objects.Object_Number;
   begin
      for M of Items loop
         Allocate (Number);
         if not Added.Contains (M.Page) then
            Added.Insert (M.Page, Number_Vectors.Empty_Vector);
         end if;
         Added (M.Page).Append (Number);
         case M.Kind is
            when Highlight => Put_Highlight (Number, M);
            when Note => Put_Note (Number, M);
            when Ink | Square | Circle | Free_Text | Line | Polygon | Stamp => Put_Drawing (Number, M);
         end case;
      end loop;
   end Put_Annotations;


   --  Form fields (D42) ---------------------------------------------------------------------------

   --  Changes to an existing dictionary.
   type Kind_Of_Value is (Unchanged, Text_Bytes, Name_Value);
   type Change is record
      Generation : Objects.Generation_Number := 0;
      Value_Kind : Kind_Of_Value := Unchanged;
      Value      : Unbounded_String;
      State      : Unbounded_String;
      Look       : Objects.Object_Number := 0;
      Drop_Look  : Boolean := False;
      Text_Set   : Boolean := False;
      Text       : Unbounded_String;
      Need       : Boolean := False;
      Form_Need  : Boolean := False;
      --  The catalog's new /Pages (D53), or 0.
      Repage     : Objects.Object_Number := 0;
      --  A new frame (D46): points are mapped from the Old rectangle to the New one, in default space.
      Reframe    : Boolean := False;
      Old_Frame  : Geometry.Rectangle := ((0.0, 0.0), (1.0, 1.0));
      New_Frame  : Geometry.Rectangle := ((0.0, 0.0), (1.0, 1.0));
      --  A new /C (D46).
      Recolour   : Boolean := False;
      Colour     : Annotation_Copies.Colour := (0.0, 0.0, 0.0);
      --  For a form dictionary, a new signature field to add to /Fields, with /SigFlags 3 (D57), or 0.
      Sign_Field : Objects.Object_Number := 0;
      --  For the catalog of a form that is not an indirect object, the same, or 0.
      Form_Sign  : Objects.Object_Number := 0;
      --  For the catalog, its new /OCProperties with the chosen layers (D72), or 0.
      Layers_At  : Objects.Object_Number := 0;
   end record;
   package Change_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Change);
   Changes : Change_Maps.Map;
   Lossy : Boolean := False;

   package Object_Vectors is new Ada.Containers.Vectors (Positive, Objects.Object, Objects."=");

   --  A terminal field found by name.
   type Found_Field is record
      Ref        : Objects.Object;
      Kind       : Objects.Object;
      Flags      : Long_Long_Integer := 0;
      Opt        : Objects.Object;
      Max        : Long_Long_Integer := 0;
      DA         : Unbounded_String;
      Q          : Natural := 0;
      Widgets    : Object_Vectors.Vector;
   end record;
   package Found_Maps is new Ada.Containers.Ordered_Maps (Unbounded_String, Found_Field);
   Found : Found_Maps.Map;

   procedure Fail_With (Code : Status) is
   begin
      if Result = Success then
         Result := Code;
      end if;
   end Fail_With;

   function Change_Of (Ref : Objects.Reference) return Change is
     (if Changes.Contains (Ref.Number) then Changes (Ref.Number) else (Generation => Ref.Generation, others => <>));

   procedure Store (Ref : Objects.Reference; Item : Change) is
   begin
      Changes.Include (Ref.Number, Item);
   end Store;

   --  The UTF-8 form of decoded PDF text.
   function UTF_8 (Text : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String) return String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode
        (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Text)));

   procedure Put_Fills (Walk : in out Internal.Resolver.Traversal) is separate;


   --  Annotation edits (D45) -----------------------------------------------------------------------
   procedure Put_Edits (Walk : in out Internal.Resolver.Traversal) is separate;


   --  A dictionary written back with the entries a change replaces.
   procedure Put_Changed (Dict : Objects.Object; Item : Change) is separate;

   procedure Put_Changes (Walk : in out Internal.Resolver.Traversal) is
   begin
      for C in Changes.Iterate loop
         declare
            Number : constant Objects.Object_Number := Change_Maps.Key (C);
            Item : constant Change := Change_Maps.Element (C);
            Dict : Objects.Object;
         begin
            Walk.Resolve ((Number, Item.Generation), Dict, Result);
            if Result = Success and then Objects.Kind (Dict) /= Objects.Dictionary_Object then
               Result := Invalid_Document;
            end if;
            exit when Result /= Success or else Output.Result /= Success;
            Begin_Object (Number, Item.Generation);
            Put_Changed (Dict, Item);
            End_Object;
         end;
      end loop;
   end Put_Changes;

   --  Signing (D57) ---------------------------------------------------------------------------------

   --  The numbers of the signature field and dictionary, the field on page 1, and the form's /Fields to name it.
   procedure Plan_Signature (Walk : in out Internal.Resolver.Traversal) is
      Root_Form : constant Objects.Object := Objects.Get (State.Catalog, "AcroForm");
      Catalog : constant Objects.Reference :=
        (if State.Found_Catalog.Number /= 0 then State.Found_Catalog
         else Objects.Reference_Value (Objects.Get (Trailer, "Root")));
      Form : Objects.Object;
      Ref : Objects.Reference;
      Item : Change;
   begin
      Walk.Direct (Root_Form, Form, Result);
      if Result /= Success then
         return;
      elsif Objects.Kind (Form) = Objects.Dictionary_Object
        and then Objects.Kind (Objects.Get (Form, "Fields")) not in Objects.Array_Object | Objects.Null_Object
      then
         Result := Unsupported_Feature;
         return;
      elsif Objects.Kind (Form) not in Objects.Dictionary_Object | Objects.Null_Object then
         Result := Invalid_Document;
         return;
      end if;
      Allocate (Signature_Field);
      Allocate (Signature_Dict);
      if not Added.Contains (1) then
         Added.Insert (1, Number_Vectors.Empty_Vector);
      end if;
      Added (1).Append (Signature_Field);
      if Objects.Kind (Root_Form) = Objects.Reference_Object then
         Ref := Objects.Reference_Value (Root_Form);
         Item := Change_Of (Ref);
         Item.Sign_Field := Signature_Field;
      else
         Ref := Catalog;
         Item := Change_Of (Ref);
         Item.Form_Sign := Signature_Field;
      end if;
      Store (Ref, Item);
   end Plan_Signature;

   --  The invisible signature field on page 1, and its signature dictionary with room for the signature.
   procedure Put_Signature is
      Page_One : constant Objects.Reference := Internal.Page_Tree.Element (State.Pages, 1).Ref;
      Valid : Boolean;
      procedure Put_Text (Key, Text : String) is
      begin
         if Text'Length > 0 then
            Output.Put_Name (Key);
            Output.Put_Hex (Text_String (Text, Valid));
         end if;
      end Put_Text;
   begin
      Room := Internal.Signing.Most_Bytes (Signer);
      Begin_Object (Signature_Field);
      Output.Put ("<</Type/Annot/Subtype/Widget/FT/Sig/F 132/Rect[0 0 0 0]/P");
      Put_Reference (Page_One.Number, Page_One.Generation);
      Put_Text ("T", To_String (Chosen_Name));
      Output.Put ("/V");
      Put_Reference (Signature_Dict);
      Output.Put (">>");
      End_Object;
      Begin_Object (Signature_Dict);
      Output.Put ("<</Type/Sig/Filter/Adobe.PPKLite/SubFilter/adbe.pkcs7.detached/ByteRange[0 ");
      Range_At := Update.Length;
      Output.Put ("0000000000 0000000000 0000000000]/Contents<");
      Contents_At := Update.Length;
      Output.Put (String'(1 .. 2 * Room => '0'));
      Output.Put (">/M");
      Output.Put_Hex (Latin_1 ("D:" & Signed_At & "Z"));
      Put_Text ("Name", Internal.Signing.Name (Signer));
      Put_Text ("Reason", To_String (Signing.Reason));
      Put_Text ("Location", To_String (Signing.Location));
      Output.Put (">>");
      End_Object;
   end Put_Signature;

   --  Fills in the finished update's byte range, then signs the source and the update but /Contents.
   procedure Sign_Update (Data : Internal.Byte_Buffers.Owned) is
      Bytes : constant Internal.Byte_Array_Access := Data.Data;
      Total : constant Byte_Count := Base + Byte_Count (Data.Length);
      Start : constant Byte_Count := Base + Byte_Count (Contents_At) - 1;
      After : constant Byte_Count := Start + 2 + 2 * Byte_Count (Room);
      Hash : Internal.Signing.Hasher;
      Chunk : Byte_Array (1 .. Chunk_Bytes);
      Offset : Byte_Count := 0;
      Value : Unbounded_String;
      Hex : constant String := "0123456789ABCDEF";
      procedure Put_Number (First : Positive; Number : Byte_Count) is
         Text : constant String := Padded (Number, 10);
      begin
         for I in Text'Range loop
            Bytes (First + I - Text'First) := Character'Pos (Text (I));
         end loop;
      end Put_Number;
   begin
      if Total >= 10_000_000_000 then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Put_Number (Range_At + 1, Start);
      Put_Number (Range_At + 12, After);
      Put_Number (Range_At + 23, Total - After);
      Internal.Signing.Start (Hash, Internal.Signing.Digest_Of (Signer));
      while Result = Success and then Offset < Base loop
         declare
            Part : Byte_Array renames Chunk (1 .. Natural (Byte_Count'Min (Chunk_Bytes, Base - Offset)));
         begin
            Op.Charge ((Part'Length + 63) / 64, Result);
            if Result = Success then
               Result := Op.Poll;
            end if;
            if Result = Success then
               Source.Read_At (Offset, Part, Result);
            end if;
            if Result = Success then
               Internal.Signing.Add (Hash, Part);
               Offset := Offset + Part'Length;
            end if;
         end;
      end loop;
      if Result /= Success then
         return;
      end if;
      Internal.Signing.Add (Hash, Bytes (1 .. Contents_At - 1));
      Internal.Signing.Add (Hash, Bytes (Contents_At + 2 + 2 * Room .. Data.Length));
      Internal.Signing.Sign (Signer, Internal.Signing.Digest (Hash), Signed_At, Value, Result);
      if Result = Success and then Length (Value) > Room then
         Result := Resource_Limit_Exceeded;
      end if;
      if Result /= Success then
         return;
      end if;
      for I in 1 .. Length (Value) loop
         declare
            Code : constant Natural := Character'Pos (Element (Value, I));
         begin
            Bytes (Contents_At + 2 * I - 1) := Character'Pos (Hex (Code / 16 + 1));
            Bytes (Contents_At + 2 * I) := Character'Pos (Hex (Code mod 16 + 1));
         end;
      end loop;
   end Sign_Update;

   --  Layers (D72) -----------------------------------------------------------------------------------

   --  The new /OCProperties object, or 0.
   Layer_Object : Objects.Object_Number := 0;

   --  The catalog names a new /OCProperties when the document has one.
   procedure Plan_Layers is
      Catalog : constant Objects.Reference :=
        (if State.Found_Catalog.Number /= 0 then State.Found_Catalog
         else Objects.Reference_Value (Objects.Get (Trailer, "Root")));
      Item : Change := Change_Of (Catalog);
   begin
      if Objects.Kind (Objects.Get (State.Catalog, "OCProperties")) /= Objects.Null_Object then
         Allocate (Layer_Object);
         Item.Layers_At := Layer_Object;
         Store (Catalog, Item);
      end if;
   end Plan_Layers;

   --  The new /OCProperties: the old one's entries, and its /D with the chosen groups in /ON or /OFF and left
   --  out of every /AS usage entry.
   procedure Put_Layer_Object (Walk : in out Internal.Resolver.Traversal) is
      Properties, Groups, Default : Objects.Object;

      --  Whether Value is a reference to a group of /OCGs that Layers chooses, and the choice.
      procedure Choice_Of (Value : Objects.Object; Chosen : out Boolean; On : out Boolean) is
      begin
         Chosen := False;
         On := False;
         if Objects.Kind (Value) = Objects.Reference_Object then
            for C of Layers loop
               if C.Layer /= 0 and then Natural (C.Layer) = Natural (Objects.Reference_Value (Value).Number) then
                  Chosen := True;
                  On := C.On;
               end if;
            end loop;
         end if;
      end Choice_Of;

      --  The elements of the array Key of Dict but the chosen groups, and with Add the groups chosen On.
      procedure Put_Kept (Dict : Objects.Object; Key : String; Add : Boolean; On : Boolean) is
         List : Objects.Object;
         Chosen, State_On : Boolean;
      begin
         Walk.Direct (Objects.Get (Dict, Key), List, Result);
         if Result /= Success then
            return;
         end if;
         Output.Put ("[");
         if Objects.Kind (List) = Objects.Array_Object then
            for I in 1 .. Objects.Length (List) loop
               Choice_Of (Objects.Element (List, I), Chosen, State_On);
               if not Chosen then
                  Output.Put (" ");
                  Output.Put_Object (Objects.Element (List, I));
               end if;
            end loop;
         end if;
         if Add and then Objects.Kind (Groups) = Objects.Array_Object then
            for I in 1 .. Objects.Length (Groups) loop
               Choice_Of (Objects.Element (Groups, I), Chosen, State_On);
               if Chosen and then State_On = On then
                  Output.Put (" ");
                  Output.Put_Object (Objects.Element (Groups, I));
               end if;
            end loop;
         end if;
         Output.Put ("]");
      end Put_Kept;

      --  /AS with each usage entry's /OCGs leaving out the chosen groups.
      procedure Put_Usage is
         List, Entry_Value : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Default, "AS"), List, Result);
         if Result /= Success or else Objects.Kind (List) /= Objects.Array_Object then
            return;
         end if;
         Output.Put ("/AS[");
         for I in 1 .. Objects.Length (List) loop
            Walk.Direct (Objects.Element (List, I), Entry_Value, Result);
            exit when Result /= Success;
            if Objects.Kind (Entry_Value) = Objects.Dictionary_Object then
               Output.Put ("<<");
               for K in 1 .. Objects.Length (Entry_Value) loop
                  if Objects.Key_At (Entry_Value, K) /= "OCGs" then
                     Output.Put_Name (Objects.Key_At (Entry_Value, K));
                     Output.Put (" ");
                     Output.Put_Object (Objects.Value_At (Entry_Value, K));
                  end if;
               end loop;
               Output.Put ("/OCGs");
               Put_Kept (Entry_Value, "OCGs", Add => False, On => False);
               Output.Put (">>");
            end if;
         end loop;
         Output.Put ("]");
      end Put_Usage;
   begin
      Walk.Direct (Objects.Get (State.Catalog, "OCProperties"), Properties, Result);
      if Result = Success and then Objects.Kind (Properties) /= Objects.Dictionary_Object then
         Result := Invalid_Document;
      end if;
      if Result = Success then
         Walk.Direct (Objects.Get (Properties, "OCGs"), Groups, Result);
      end if;
      if Result = Success then
         Walk.Direct (Objects.Get (Properties, "D"), Default, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      Begin_Object (Layer_Object);
      Output.Put ("<<");
      for I in 1 .. Objects.Length (Properties) loop
         if Objects.Key_At (Properties, I) /= "D" then
            Output.Put_Name (Objects.Key_At (Properties, I));
            Output.Put (" ");
            Output.Put_Object (Objects.Value_At (Properties, I));
         end if;
      end loop;
      Output.Put ("/D<<");
      if Objects.Kind (Default) = Objects.Dictionary_Object then
         for I in 1 .. Objects.Length (Default) loop
            if Objects.Key_At (Default, I) not in "ON" | "OFF" | "AS" then
               Output.Put_Name (Objects.Key_At (Default, I));
               Output.Put (" ");
               Output.Put_Object (Objects.Value_At (Default, I));
            end if;
         end loop;
      end if;
      Output.Put ("/ON");
      Put_Kept (Default, "ON", Add => True, On => True);
      Output.Put ("/OFF");
      Put_Kept (Default, "OFF", Add => True, On => False);
      if Objects.Kind (Default) = Objects.Dictionary_Object then
         Put_Usage;
      end if;
      Output.Put (">>>>");
      End_Object;
   end Put_Layer_Object;

   --  A page list rebuilt from loose pages (D53): the catalog's /Pages names a new tree node.
   procedure Repage is
      Catalog : constant Objects.Reference :=
        (if State.Found_Catalog.Number /= 0 then State.Found_Catalog
         else Objects.Reference_Value (Objects.Get (Trailer, "Root")));
      Item : Change := Change_Of (Catalog);
   begin
      Allocate (Tree);
      Item.Repage := Tree;
      Store (Catalog, Item);
   end Repage;

   --  The new tree node listing every page in the rebuilt order, then every page under it.
   procedure Put_Tree (Walk : in out Internal.Resolver.Traversal) is
      Count : constant Natural := Internal.Page_Tree.Count (State.Pages);
   begin
      Begin_Object (Tree);
      Output.Put ("<</Type/Pages/Kids[");
      for P in 1 .. Count loop
         declare
            Ref : constant Objects.Reference := Internal.Page_Tree.Element (State.Pages, P).Ref;
         begin
            Put_Reference (Ref.Number, Ref.Generation);
         end;
      end loop;
      Output.Put ("]/Count ");
      Output.Put_Integer (Long_Long_Integer (Count));
      Output.Put (">>");
      End_Object;
      for P in 1 .. Count loop
         exit when Result /= Success or else Output.Result /= Success;
         Put_Page (Walk, P, (if Added.Contains (P) then Added (P) else Number_Vectors.Empty_Vector));
      end loop;
   end Put_Tree;

   --  The pages that gain annotations, or under a new tree every page.
   procedure Put_Pages (Walk : in out Internal.Resolver.Traversal) is
   begin
      if Tree /= 0 then
         Put_Tree (Walk);
         return;
      end if;
      for C in Added.Iterate loop
         exit when Result /= Success or else Output.Result /= Success;
         Put_Page (Walk, Page_Maps.Key (C), Page_Maps.Element (C));
      end loop;
   end Put_Pages;

   procedure Build is
      Last : Byte_Array (1 .. 1);
      Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
   begin
      Source.Read_At (Base - 1, Last, Result);
      if Result /= Success then
         return;
      end if;
      if Last (1) not in 10 | 13 then
         Output.Put (LF);
      end if;
      Put_Fills (Walk);
      if Result = Success then
         Put_Edits (Walk);
      end if;
      if Result = Success and then Signed then
         Plan_Signature (Walk);
      end if;
      if Result = Success and then State.Pages_Rebuilt then
         Repage;
      end if;
      if Result = Success and then (for some C of Layers => C.Layer /= 0) then
         Plan_Layers;
      end if;
      if Result = Success then
         Put_Changes (Walk);
      end if;
      if Result = Success and then Layer_Object /= 0 then
         Put_Layer_Object (Walk);
      end if;
      if Result /= Success then
         return;
      end if;
      Put_Annotations;
      if Signed then
         Put_Signature;
      end if;
      Put_Pages (Walk);
      Put_Font;
      if Result = Success then
         if Complete then
            Add_Source_Rows;
         end if;
         if Index.Uses_Streams or else Has_Members then
            Stream_Table;
         else
            Classic_Table;
         end if;
         Result := Output.Result;
      end if;
   end Build;

   --  The source in chunks, then the update.
   procedure Copy (Data : Internal.Byte_Buffers.Owned) is
      Chunk : Byte_Array (1 .. Chunk_Bytes);
      Offset : Byte_Count := 0;
      From : Positive := 1;
   begin
      Op.Reserve_Work (Chunk_Bytes, Result);
      while Result = Success and then Offset < Base loop
         declare
            Part : Byte_Array renames Chunk (1 .. Natural (Byte_Count'Min (Chunk_Bytes, Base - Offset)));
         begin
            Op.Charge ((Part'Length + 63) / 64, Result);
            if Result = Success then
               Result := Op.Poll;
            end if;
            if Result = Success then
               Source.Read_At (Offset, Part, Result);
            end if;
            if Result = Success then
               Emit (Part);
               Offset := Offset + Part'Length;
            end if;
         end;
      end loop;
      if Result = Success and then not Source.Current then
         Result := IO_Error;
      end if;
      while Result = Success and then From <= Data.Length loop
         declare
            To : constant Natural := Natural'Min (Data.Length, From + Chunk_Bytes - 1);
         begin
            Emit (Data.Data (From .. To));
            From := To + 1;
         end;
      end loop;
   end Copy;

   Finished : Internal.Byte_Buffers.Owned;
begin
   if not Source.Tracked then
      Result := Invalid_State;
      return;
   elsif Objects.Has_Key (Trailer, "Encrypt") and then not Internal.Sources.Security (Source).Active then
      Result := Unsupported_Feature;
      return;
   elsif not Source.Current then
      Result := IO_Error;
      return;
   end if;
   if Signed then
      Internal.Signing.Open (Signer, To_String (Signing.Bundle), To_String (Signing.Password), Result);
      if Result /= Success then
         return;
      end if;
   end if;
   Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
   if Result /= Success then
      return;
   end if;
   if Objects.Has_Key (Trailer, "Encrypt") then
      --  What the update adds is encrypted with the document's own key (D52).
      --  The document outlives this call, and with it its handler.
      Output.Guard := Internal.Sources.Security (Source).all'Unchecked_Access;
      Output.Work := Op'Unchecked_Access;
   end if;
   Update.Start (Op'Unchecked_Access, Update_Ceiling);
   Plan;
   if Result = Success then
      Build;
   end if;
   if Result = Success then
      Update.Finish (Finished, Result);
   end if;
   if Result = Success and then Signed then
      Sign_Update (Finished);
   end if;
   if Result = Success then
      Copy (Finished);
   end if;
end Build_And_Emit;
