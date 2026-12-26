separate (Pdflib.Annotation_Copies)
procedure Write
  (Doc    : Documents.Document;
   Items  : Markup_Vectors.Vector;
   Fills  : Fill_Vectors.Vector;
   Edits  : Edit_Vectors.Vector;
   Emit   : not null access procedure (Data : Byte_Array);
   Result : out Status;
   Cancel : Cancellation.Token_Access := null)
is
   LF : constant String := [1 => ASCII.LF];
   type Matrix_Array is array (Positive range <>) of Geometry.Matrix;
   Count : constant Natural := Pages.Count (Doc);
   Transforms : Matrix_Array (1 .. Count) := [others => Geometry.Identity];
   Wanted : array (1 .. Count) of Boolean := [others => False];

   --  The canonical-to-default transform of every page that gets an annotation, read before the query starts.
   procedure Read_Transforms is
      Page : Pages.Page_Descriptor;
   begin
      for M of Items loop
         if not Wanted (M.Page) then
            Wanted (M.Page) := True;
            Pages.Get (Doc, M.Page, Page, Result);
            if Result /= Success then
               return;
            end if;
            Transforms (M.Page) := Page.From_Canonical;
         end if;
      end loop;
   end Read_Transforms;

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
      Prev : Byte_Count := 0;
      --  The Helvetica font object of this update, once made.
      Font : Objects.Object_Number := 0;

      function Here return Byte_Count is (Base + Byte_Count (Update.Length));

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
         Placed_At.Include (Number, (Generation, Here));
         Output.Put_Integer (Long_Long_Integer (Number));
         Output.Put (" ");
         Output.Put_Integer (Long_Long_Integer (Generation));
         Output.Put (" obj" & LF);
      end Begin_Object;

      procedure End_Object is
      begin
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
            Output.Put ("/M(D:" & M.Modified & "Z)");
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
         Output.Put ("]/Resources<</ExtGState<</G0<</Type/ExtGState/BM/Multiply>>>>>>/Length ");
         Output.Put_Integer (Long_Long_Integer (Owned.Length));
         Output.Put (">>" & LF & "stream" & LF);
         Output.Put (Owned.Data (1 .. Owned.Length));
         Output.Put (LF & "endstream");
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
      procedure Put_Drawing (Number : Objects.Object_Number; M : Markup) is
         Look : Objects.Object_Number;
         Transform : constant Geometry.Matrix := Transforms (M.Page);
         Box : constant Geometry.Rectangle := Internal.Drawings.Bounds (M);
         Shown : constant Geometry.Rectangle := Geometry.Transform_Bounds (Transform, Box);
         Content : constant String :=
           (if M.Marker then "/G0 gs" & LF else "") & Internal.Drawings.Content (M, Box);
      begin
         Allocate (Look);
         if M.Kind in Free_Text | Stamp and then Font = 0 then
            Allocate (Font);
            Begin_Object (Font);
            Output.Put ("<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>");
            End_Object;
         end if;
         Begin_Object (Number);
         Output.Put ("<</Type/Annot/Subtype/" & Internal.Drawings.Subtype_Name (M.Kind));
         Put_Rect (Shown.Lower_Left, Shown.Upper_Right);
         if M.Kind = Free_Text then
            Output.Put ("/DA" & Internal.Field_Text.Literal (Internal.Drawings.DA (M)));
         else
            Put_Colour (M.Colour);
            Output.Put ("/BS<</W ");
            Output.Put_Real (M.Line_Width);
            Output.Put (">>" & (if M.Marker then "/CA 0.5" else ""));
         end if;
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
         Output.Put ("/Length ");
         Output.Put_Integer (Long_Long_Integer (Content'Length));
         Output.Put (">>" & LF & "stream" & LF & Content & LF & "endstream");
         End_Object;
      end Put_Drawing;

      --  Annotations that leave their page, with their pop-ups (D45).
      Removed : Number_Sets.Set;

      --  The page dictionary again, without the removed annotations and with the added ones at the end of /Annots.
      procedure Put_Page (Walk : in out Internal.Resolver.Traversal; Page : Positive; Numbers : Number_Vectors.Vector)
      is
         Ref : constant Objects.Reference := Internal.Page_Tree.Element (State.Pages, Page).Ref;
         Dict, Annots : Objects.Object;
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
            if Objects.Key_At (Dict, I) /= "Annots" then
               Output.Put_Name (Objects.Key_At (Dict, I));
               Output.Put (" ");
               Output.Put_Object (Objects.Value_At (Dict, I));
            end if;
         end loop;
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
         Output.Put ("]>>");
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

      --  /Root, /Info and /ID of the source's trailer, and /Prev.
      procedure Put_Trailer_Entries is
      begin
         Output.Put ("/Root");
         Output.Put (" ");
         Output.Put_Object (Objects.Get (Trailer, "Root"));
         if Objects.Kind (Objects.Get (Trailer, "Info")) = Objects.Reference_Object then
            Output.Put ("/Info ");
            Output.Put_Object (Objects.Get (Trailer, "Info"));
         end if;
         if Objects.Kind (Objects.Get (Trailer, "ID")) = Objects.Array_Object then
            Output.Put ("/ID");
            Output.Put_Object (Objects.Get (Trailer, "ID"));
         end if;
         Output.Put ("/Prev ");
         Output.Put_Integer (Long_Long_Integer (Prev));
      end Put_Trailer_Entries;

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
                           & Padded (Byte_Count (Placed_At (N).Generation), 5) & " n" & ASCII.CR & ASCII.LF);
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
         Placed_At.Include (Number, (0, Start));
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
            begin
               Row (1) := 1;
               for I in reverse 2 .. 1 + Width loop
                  Row (I) := Byte (Rest mod 256);
                  Rest := Rest / 256;
               end loop;
               Row (2 + Width) := Byte (Natural (P.Generation) / 256);
               Row (3 + Width) := Byte (Natural (P.Generation) mod 256);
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
      begin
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

      --  The terminal fields of the form whose names are wanted.
      procedure Find_Fields (Walk : in out Internal.Resolver.Traversal; Form : Objects.Object) is
         Visited : Number_Sets.Set;
         Default_DA : Unbounded_String;
         Default_Q : Natural := 0;

         type Inherited is record
            Kind, Flags, Opt, Max, DA, Q : Objects.Object;
         end record;

         function Text_Of (Item : Objects.Object) return String is
           (if Objects.Kind (Item) = Objects.String_Object
            then [for B of Objects.Bytes (Item) => Character'Val (B)] else "");

         procedure Node (Ref : Objects.Object; Prefix : String; Above : Inherited; Level : Positive);

         --  The terminal field Full found by name: its inherited entries resolved and its widgets.
         procedure Record_Field (Ref : Objects.Object; Full : Unbounded_String; Here : Inherited;
                                 Widgets : Object_Vectors.Vector)
         is
            Item : Found_Field;
            Value : Objects.Object;
         begin
            Item.Ref := Ref;
            Item.Widgets := Widgets;
            Walk.Direct (Here.Kind, Item.Kind, Result);
            if Result = Success then
               Walk.Direct (Here.Flags, Value, Result);
               if Objects.Kind (Value) = Objects.Integer_Object and then Objects.Integer_Value (Value) >= 0 then
                  Item.Flags := Objects.Integer_Value (Value) mod 2 ** 32;
               end if;
            end if;
            if Result = Success then
               Walk.Direct (Here.Opt, Item.Opt, Result);
            end if;
            if Result = Success then
               Walk.Direct (Here.Max, Value, Result);
               Item.Max := (if Objects.Kind (Value) = Objects.Integer_Object then Objects.Integer_Value (Value)
                            else 0);
            end if;
            if Result = Success then
               Walk.Direct (Here.DA, Value, Result);
               Item.DA := (if Objects.Kind (Value) = Objects.String_Object
                           then To_Unbounded_String (Text_Of (Value)) else Default_DA);
            end if;
            if Result = Success then
               Walk.Direct (Here.Q, Value, Result);
               Item.Q := (if Objects.Kind (Value) = Objects.Integer_Object
                            and then Objects.Integer_Value (Value) in 0 .. 2
                          then Natural (Objects.Integer_Value (Value)) else Default_Q);
            end if;
            Found (Full) := Item;
         end Record_Field;

         --  The kids of a field: widgets are kept, child fields walked.
         procedure Walk_Kids (Kids : Objects.Object; Full : Unbounded_String; Here : Inherited; Level : Positive;
                              Widgets : in out Object_Vectors.Vector; Children : in out Natural)
         is
            Kid : Objects.Object;
         begin
            for K in 1 .. Objects.Length (Kids) loop
               Walk.Direct (Objects.Element (Kids, K), Kid, Result);
               exit when Result /= Success;
               if Objects.Kind (Kid) = Objects.Dictionary_Object and then not Objects.Has_Key (Kid, "T")
                 and then not Objects.Has_Key (Kid, "Kids")
               then
                  Widgets.Append (Objects.Element (Kids, K));
               else
                  Children := Children + 1;
                  Node (Objects.Element (Kids, K), To_String (Full), Here, Level + 1);
                  exit when Result /= Success;
               end if;
            end loop;
         end Walk_Kids;

         --  Whether a field object is new to the walk.
         function First_Visit (Ref : Objects.Object) return Boolean is
         begin
            if Objects.Kind (Ref) = Objects.Reference_Object then
               if Visited.Contains (Objects.Reference_Value (Ref).Number) then
                  return False;
               end if;
               Visited.Insert (Objects.Reference_Value (Ref).Number);
            end if;
            return True;
         end First_Visit;

         procedure Node (Ref : Objects.Object; Prefix : String; Above : Inherited; Level : Positive) is
            Dict, Name, Kids : Objects.Object;
            Here : Inherited;
            Full : Unbounded_String := To_Unbounded_String (Prefix);
            Widgets : Object_Vectors.Vector;
            Children : Natural := 0;
            function Own (Key : String; Value : Objects.Object) return Objects.Object is
              (if Objects.Has_Key (Dict, Key) then Objects.Get (Dict, Key) else Value);
         begin
            if Level > Natural (Op.Profile.Outline_Depth) then
               Fail_With (Resource_Limit_Exceeded);
               return;
            elsif not First_Visit (Ref) then
               return;
            end if;
            Walk.Direct (Ref, Dict, Result);
            if Result /= Success or else Objects.Kind (Dict) /= Objects.Dictionary_Object then
               return;
            end if;
            Here := (Own ("FT", Above.Kind), Own ("Ff", Above.Flags), Own ("Opt", Above.Opt),
                     Own ("MaxLen", Above.Max), Own ("DA", Above.DA), Own ("Q", Above.Q));
            Walk.Direct (Objects.Get (Dict, "T"), Name, Result);
            if Result = Success then
               Walk.Direct (Objects.Get (Dict, "Kids"), Kids, Result);
            end if;
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Name) = Objects.String_Object then
               Full := (if Length (Full) > 0 then Full & "." else Full)
                 & UTF_8 (Metadata.Decode_Text (Objects.Bytes (Name)).Text);
            end if;
            if Objects.Kind (Kids) = Objects.Array_Object then
               Walk_Kids (Kids, Full, Here, Level, Widgets, Children);
            elsif Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Widget") then
               Widgets.Append (Ref);
            end if;
            if Result = Success and then Children = 0 and then Found.Contains (Full) then
               Record_Field (Ref, Full, Here, Widgets);
            end if;
         end Node;

         Fields, Value : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Form, "DA"), Value, Result);
         if Result = Success and then Objects.Kind (Value) = Objects.String_Object then
            Default_DA := To_Unbounded_String (Text_Of (Value));
         end if;
         if Result = Success then
            Walk.Direct (Objects.Get (Form, "Q"), Value, Result);
         end if;
         if Result = Success and then Objects.Kind (Value) = Objects.Integer_Object
           and then Objects.Integer_Value (Value) in 0 .. 2
         then
            Default_Q := Natural (Objects.Integer_Value (Value));
         end if;
         if Result = Success then
            Walk.Direct (Objects.Get (Form, "Fields"), Fields, Result);
         end if;
         if Result = Success and then Objects.Kind (Fields) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Fields) loop
               Node (Objects.Element (Fields, K), "", (others => Objects.Null_Value), 1);
               exit when Result /= Success;
            end loop;
         end if;
      end Find_Fields;

      --  The normal appearance state names of a widget.
      function Has_State (Walk : in out Internal.Resolver.Traversal; Widget : Objects.Object; Name : String)
         return Boolean
      is
         AP, Normal : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Widget, "AP"), AP, Result);
         if Result = Success and then Objects.Kind (AP) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (AP, "N"), Normal, Result);
            return Result = Success and then Objects.Kind (Normal) = Objects.Dictionary_Object
              and then Objects.Has_Key (Normal, Name);
         end if;
         return False;
      end Has_State;

      --  A new appearance for a text or choice widget, or a request to the reader to make one.
      --  The size of a widget's /Rect; False when it is unusable or the widget is turned by /MK /R.
      function Box_Of (Walk : in out Internal.Resolver.Traversal; Widget : Objects.Object;
                       Width, Height : out Long_Float) return Boolean
      is
         Rect, MK, Turn : Objects.Object;
         N : array (1 .. 4) of Long_Float := [others => 0.0];
      begin
         Width := 0.0;
         Height := 0.0;
         Walk.Direct (Objects.Get (Widget, "Rect"), Rect, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Widget, "MK"), MK, Result);
         end if;
         if Result = Success and then Objects.Kind (MK) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (MK, "R"), Turn, Result);
         end if;
         if Result /= Success or else Objects.Kind (Rect) /= Objects.Array_Object or else Objects.Length (Rect) /= 4
         then
            return False;
         end if;
         for K in 1 .. 4 loop
            if Objects.Is_Number (Objects.Element (Rect, K)) then
               N (K) := Objects.Number_Value (Objects.Element (Rect, K));
            end if;
         end loop;
         Width := abs (N (3) - N (1));
         Height := abs (N (4) - N (2));
         return Geometry.Is_Finite (Width) and then Geometry.Is_Finite (Height)
           and then Width in 1.0 .. 14_400.0 and then Height in 1.0 .. 14_400.0
           and then not (Objects.Is_Number (Turn) and then Objects.Number_Value (Turn) /= 0.0);
      end Box_Of;

      --  A new appearance for a text or choice widget, or a request to the reader to make one.
      procedure Put_Text_Look
        (Walk : in out Internal.Resolver.Traversal; Ref : Objects.Reference; Widget : Objects.Object;
         Text : Wide_Wide_String; Field : Found_Field)
      is
         Item : Change := Change_Of (Ref);
         Width, Height : Long_Float;
      begin
         if not Box_Of (Walk, Widget, Width, Height) then
            if Result = Success then
               Item.Drop_Look := True;
               Lossy := True;
               Store (Ref, Item);
            end if;
            return;
         end if;
         declare
            Missing : Boolean;
            Content : constant String := Internal.Field_Text.Content
              (Text, To_String (Field.DA), Width, Height, Field.Q,
               (Field.Flags / Forms.Multiline_Flag) mod 2 = 1 and then Objects.Is_Name (Field.Kind, "Tx"),
               Missing);
         begin
            Lossy := Lossy or else Missing;
            if Font = 0 then
               Allocate (Font);
               Begin_Object (Font);
               Output.Put ("<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>");
               End_Object;
            end if;
            Allocate (Item.Look);
            Begin_Object (Item.Look);
            Output.Put ("<</Type/XObject/Subtype/Form/BBox[0 0 ");
            Output.Put_Real (Width);
            Output.Put (" ");
            Output.Put_Real (Height);
            Output.Put ("]/Resources<</Font<</Helv");
            Put_Reference (Font);
            Output.Put (">>>>/Length ");
            Output.Put_Integer (Long_Long_Integer (Content'Length));
            Output.Put (">>" & LF & "stream" & LF & Content & "endstream");
            End_Object;
            Store (Ref, Item);
         end;
      end Put_Text_Look;

      --  The display text of a choice value, or "" when it is not an option.
      function Display_Of (Walk : in out Internal.Resolver.Traversal; Opt : Objects.Object; Value : String;
                           Known : out Boolean) return Wide_Wide_String
      is
         Item, Export, Shown : Objects.Object;
      begin
         Known := False;
         if Objects.Kind (Opt) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Opt) loop
               Walk.Direct (Objects.Element (Opt, K), Item, Result);
               exit when Result /= Success;
               Export := Item;
               Shown := Item;
               if Objects.Kind (Item) = Objects.Array_Object and then Objects.Length (Item) = 2 then
                  Walk.Direct (Objects.Element (Item, 1), Export, Result);
                  if Result = Success then
                     Walk.Direct (Objects.Element (Item, 2), Shown, Result);
                  end if;
                  exit when Result /= Success;
               end if;
               if Objects.Kind (Export) = Objects.String_Object
                 and then UTF_8 (Metadata.Decode_Text (Objects.Bytes (Export)).Text) = Value
               then
                  Known := True;
                  return (if Objects.Kind (Shown) = Objects.String_Object
                          then Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String
                                 (Metadata.Decode_Text (Objects.Bytes (Shown)).Text)
                          else Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Value));
               end if;
            end loop;
         end if;
         return Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Value);
      end Display_Of;

      --  The reference of an indirect object, or Unsupported_Feature.
      function Indirect (Item : Objects.Object; Ref : out Objects.Reference) return Boolean is
      begin
         if Objects.Kind (Item) /= Objects.Reference_Object then
            Fail_With (Unsupported_Feature);
            return False;
         end if;
         Ref := Objects.Reference_Value (Item);
         return True;
      end Indirect;

      procedure Fill_Button (Walk : in out Internal.Resolver.Traversal; F : Found_Field; Value : String) is
         Field_Ref, Widget_Ref : Objects.Reference;
         Widget : Objects.Object;
         Seen : Boolean := Value = "Off";
         Item : Change;
      begin
         if (F.Flags / Forms.Pushbutton_Flag) mod 2 = 1 or else Value'Length not in 1 .. 127
           or else (for some C of Value => Character'Pos (C) not in 33 .. 126)
         then
            Fail_With (Invalid_Argument);
            return;
         end if;
         for W of F.Widgets loop
            Walk.Direct (W, Widget, Result);
            exit when Result /= Success;
            Seen := Seen or else Has_State (Walk, Widget, Value);
         end loop;
         if not Seen then
            Fail_With (Invalid_Argument);
         end if;
         if Result /= Success or else not Indirect (F.Ref, Field_Ref) then
            return;
         end if;
         Item := Change_Of (Field_Ref);
         Item.Value_Kind := Name_Value;
         Item.Value := To_Unbounded_String (Value);
         Store (Field_Ref, Item);
         for W of F.Widgets loop
            Walk.Direct (W, Widget, Result);
            exit when Result /= Success or else not Indirect (W, Widget_Ref);
            Item := Change_Of (Widget_Ref);
            Item.State := To_Unbounded_String (if Has_State (Walk, Widget, Value) then Value else "Off");
            Store (Widget_Ref, Item);
         end loop;
      end Fill_Button;

      --  Whether a text or choice value may be written: no password, within /MaxLen, an option unless typed text
      --  is allowed.
      function Acceptable (F : Found_Field; Characters : Natural; Known : Boolean) return Boolean is
        (if Objects.Is_Name (F.Kind, "Tx")
         then (F.Flags / Forms.Password_Flag) mod 2 = 0
           and then (F.Max <= 0 or else Long_Long_Integer (Characters) <= F.Max)
         else Known or else (F.Flags / Forms.Edit_Flag) mod 2 = 1);

      procedure Fill_Text (Walk : in out Internal.Resolver.Traversal; F : Found_Field; Value : String) is
         Field_Ref, Widget_Ref : Objects.Reference;
         Widget : Objects.Object;
         Known : Boolean := True;
         Text : constant Wide_Wide_String := Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Value);
         Shown : constant Wide_Wide_String :=
           (if Objects.Is_Name (F.Kind, "Ch") then Display_Of (Walk, F.Opt, Value, Known) else Text);
         Valid : Boolean;
         Encoded : constant Byte_Array := Text_String (Value, Valid);
         Item : Change;
      begin
         if Result /= Success then
            return;
         elsif not Valid or else not Acceptable (F, Text'Length, Known) then
            Fail_With (Invalid_Argument);
            return;
         elsif not Indirect (F.Ref, Field_Ref) then
            return;
         end if;
         Item := Change_Of (Field_Ref);
         Item.Value_Kind := Text_Bytes;
         Item.Value := To_Unbounded_String ([for B of Encoded => Character'Val (B)]);
         Store (Field_Ref, Item);
         for W of F.Widgets loop
            Walk.Direct (W, Widget, Result);
            exit when Result /= Success or else not Indirect (W, Widget_Ref);
            Put_Text_Look (Walk, Widget_Ref, Widget, Shown, F);
            exit when Result /= Success or else Output.Result /= Success;
         end loop;
      end Fill_Text;

      --  Asks readers to rebuild appearances: /NeedAppearances on the form dictionary.
      procedure Ask_For_Appearances is
         Form : constant Objects.Object := Objects.Get (State.Catalog, "AcroForm");
         Ref : Objects.Reference;
         Item : Change;
      begin
         if Objects.Kind (Form) = Objects.Reference_Object then
            Ref := Objects.Reference_Value (Form);
            Item := Change_Of (Ref);
            Item.Need := True;
         else
            Ref := Objects.Reference_Value (Objects.Get (Trailer, "Root"));
            Item := Change_Of (Ref);
            Item.Form_Need := True;
         end if;
         Store (Ref, Item);
      end Ask_For_Appearances;

      procedure Put_Fills (Walk : in out Internal.Resolver.Traversal) is
         Form : Objects.Object;
      begin
         if Fills.Is_Empty then
            return;
         end if;
         Walk.Direct (Objects.Get (State.Catalog, "AcroForm"), Form, Result);
         if Result /= Success then
            return;
         elsif Objects.Kind (Form) /= Objects.Dictionary_Object then
            Result := Invalid_Argument;
            return;
         end if;
         for F of Fills loop
            Found.Insert (F.Name, (others => <>));
         end loop;
         Find_Fields (Walk, Form);
         for F of Fills loop
            exit when Result /= Success or else Output.Result /= Success;
            declare
               Item : constant Found_Field := Found (F.Name);
            begin
               if Objects.Is_Null (Item.Ref) or else Item.Flags mod 2 = 1 then
                  Result := Invalid_Argument;
               elsif Objects.Is_Name (Item.Kind, "Btn") then
                  Fill_Button (Walk, Item, To_String (F.Value));
               elsif Objects.Is_Name (Item.Kind, "Tx") or else Objects.Is_Name (Item.Kind, "Ch") then
                  Fill_Text (Walk, Item, To_String (F.Value));
               else
                  Result := Invalid_Argument;
               end if;
            end;
         end loop;
         if Result = Success and then Lossy then
            Ask_For_Appearances;
         end if;
      end Put_Fills;

      --  Annotation edits (D45) -----------------------------------------------------------------------

      --  The annotation an edit names, and whether its flags allow the edit.
      procedure Put_Edit (Walk : in out Internal.Resolver.Traversal; E : Annotation_Edit; Seen : in out Number_Sets.Set)
      is
         Page_Dict, Annots, Item, Dict : Objects.Object;
         Target : Objects.Reference;
         Flags : Long_Long_Integer := 0;
         function Bit (N : Natural) return Boolean is ((Flags / 2 ** N) mod 2 = 1);
      begin
         Walk.Resolve (Internal.Page_Tree.Element (State.Pages, E.Page).Ref, Page_Dict, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Page_Dict, "Annots"), Annots, Result);
         end if;
         if Result /= Success then
            return;
         elsif Objects.Kind (Annots) /= Objects.Array_Object or else E.Position > Objects.Length (Annots) then
            Result := Invalid_Argument;
            return;
         end if;
         Item := Objects.Element (Annots, E.Position);
         if Objects.Kind (Item) /= Objects.Reference_Object then
            Result := Unsupported_Feature;
            return;
         end if;
         Target := Objects.Reference_Value (Item);
         if Seen.Contains (Target.Number) then
            Result := Invalid_Argument;
            return;
         end if;
         Seen.Insert (Target.Number);
         Walk.Resolve (Target, Dict, Result);
         if Result = Success and then Objects.Kind (Dict) /= Objects.Dictionary_Object then
            Result := Invalid_Document;
         end if;
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Objects.Get (Dict, "F")) = Objects.Integer_Object then
            Flags := Long_Long_Integer'Max (0, Objects.Integer_Value (Objects.Get (Dict, "F")));
         end if;
         if Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Widget")
           or else Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Popup")
           or else (E.Action = Remove and then Bit (7))
           or else (E.Action = Replace_Contents and then Bit (9))
         then
            Result := Invalid_Argument;
            return;
         end if;
         case E.Action is
            when Remove =>
               Removed.Include (Target.Number);
               if Objects.Kind (Objects.Get (Dict, "Popup")) = Objects.Reference_Object then
                  Removed.Include (Objects.Reference_Value (Objects.Get (Dict, "Popup")).Number);
               end if;
               if not Added.Contains (E.Page) then
                  Added.Insert (E.Page, Number_Vectors.Empty_Vector);
               end if;
            when Replace_Contents =>
               declare
                  C : Change := Change_Of (Target);
               begin
                  C.Text_Set := True;
                  C.Text := E.Contents;
                  C.Drop_Look := C.Drop_Look or else Objects.Is_Name (Objects.Get (Dict, "Subtype"), "FreeText");
                  Store (Target, C);
               end;
         end case;
      end Put_Edit;

      procedure Put_Edits (Walk : in out Internal.Resolver.Traversal) is
         Seen : Number_Sets.Set;
      begin
         for E of Edits loop
            exit when Result /= Success;
            Put_Edit (Walk, E, Seen);
         end loop;
      end Put_Edits;

      --  A dictionary written back with the entries a change replaces.
      procedure Put_Changed (Dict : Objects.Object; Item : Change) is
         function Replaced (Key : String) return Boolean is
           ((Key = "V" and then Item.Value_Kind /= Unchanged)
            or else (Key = "AS" and then Length (Item.State) > 0)
            or else (Key = "AP" and then (Item.Look /= 0 or else Item.Drop_Look))
            or else (Key = "Contents" and then Item.Text_Set)
            or else (Key = "NeedAppearances" and then Item.Need)
            or else (Key = "AcroForm" and then Item.Form_Need));
      begin
         Output.Put ("<<");
         for I in 1 .. Objects.Length (Dict) loop
            if not Replaced (Objects.Key_At (Dict, I)) then
               Output.Put_Name (Objects.Key_At (Dict, I));
               Output.Put (" ");
               Output.Put_Object (Objects.Value_At (Dict, I));
            end if;
         end loop;
         case Item.Value_Kind is
            when Text_Bytes =>
               Output.Put ("/V");
               Output.Put_Hex ([for C of To_String (Item.Value) => Byte (Character'Pos (C))]);
            when Name_Value =>
               Output.Put ("/V");
               Output.Put_Name (To_String (Item.Value));
            when Unchanged => null;
         end case;
         if Length (Item.State) > 0 then
            Output.Put ("/AS");
            Output.Put_Name (To_String (Item.State));
         end if;
         if Item.Text_Set and then Length (Item.Text) > 0 then
            declare
               Valid : Boolean;
            begin
               Output.Put ("/Contents");
               Output.Put_Hex (Text_String (To_String (Item.Text), Valid));
            end;
         end if;
         if Item.Look /= 0 then
            Output.Put ("/AP<</N");
            Put_Reference (Item.Look);
            Output.Put (">>");
         end if;
         if Item.Need then
            Output.Put ("/NeedAppearances true");
         end if;
         if Item.Form_Need then
            declare
               Form : constant Objects.Object := Objects.Get (Dict, "AcroForm");
            begin
               Output.Put ("/AcroForm");
               Put_Changed (Form, (Need => True, others => <>));
            end;
         end if;
         Output.Put (">>");
      end Put_Changed;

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
         if Result = Success then
            Put_Changes (Walk);
         end if;
         if Result /= Success then
            return;
         end if;
         Put_Annotations;
         for C in Added.Iterate loop
            exit when Result /= Success or else Output.Result /= Success;
            Put_Page (Walk, Page_Maps.Key (C), Page_Maps.Element (C));
         end loop;
         if Result = Success then
            if Index.Uses_Streams then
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
      elsif State.Repaired or else Index.Reconstructed or else Objects.Has_Key (Trailer, "Encrypt") then
         Result := Unsupported_Feature;
         return;
      elsif not Source.Current then
         Result := IO_Error;
         return;
      end if;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         return;
      end if;
      Update.Start (Op'Unchecked_Access, Update_Ceiling);
      Plan;
      if Result = Success then
         Build;
      end if;
      if Result = Success then
         Update.Finish (Finished, Result);
      end if;
      if Result = Success then
         Copy (Finished);
      end if;
   end Build_And_Emit;
begin
   Result := Invalid_Argument;
   if not Doc.Is_Open then
      Result := Invalid_State;
      return;
   elsif (Items.Is_Empty and then Fills.Is_Empty and then Edits.Is_Empty) or else Natural (Items.Length) > Max_Markups
     or else not (for all M of Items => Valid_Markup (M, Count))
     or else Natural (Fills.Length) > Max_Fills
     or else not (for all F of Fills => Length (F.Name) > 0 and then Valid_Text (F.Name) and then Valid_Text (F.Value))
     or else (for some I in 1 .. Natural (Fills.Length) =>
                (for some J in I + 1 .. Natural (Fills.Length) => Fills (I).Name = Fills (J).Name))
     or else Natural (Edits.Length) > Max_Edits
     or else not (for all E of Edits => E.Page <= Count and then Valid_Text (E.Contents))
   then
      return;
   end if;
   Result := Success;
   Read_Transforms;
   if Result = Success then
      Build_And_Emit (Internal.Document_State.Get (Doc));
   end if;
end Write;
