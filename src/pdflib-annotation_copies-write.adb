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
   --  Entries whose points move with a reframed annotation (D46).
   subtype Mapped_Index is Positive range 1 .. 6;
   function Mapped_Key (I : Mapped_Index) return String is
     (case I is
         when 1 => "QuadPoints", when 2 => "Vertices", when 3 => "L", when 4 => "CL", when 5 => "InkList",
         when 6 => "RD");
   function Is_Mapped (Key : String) return Boolean is (for some I in Mapped_Index => Mapped_Key (I) = Key);
   --  Kinds readers draw again from their entries, which can therefore be recoloured (D46).
   subtype Recolour_Index is Positive range 1 .. 12;
   function Recolour_Kind (I : Recolour_Index) return String is
     (case I is
         when 1 => "Text", when 2 => "Line", when 3 => "Square", when 4 => "Circle", when 5 => "Polygon",
         when 6 => "PolyLine", when 7 => "Highlight", when 8 => "Underline", when 9 => "Squiggly",
         when 10 => "StrikeOut", when 11 => "Ink", when 12 => "Caret");
   type Matrix_Array is array (Positive range <>) of Geometry.Matrix;
   Count : constant Natural := Pages.Count (Doc);
   Transforms : Matrix_Array (1 .. Count) := [others => Geometry.Identity];
   Wanted : array (1 .. Count) of Boolean := [others => False];

   --  The canonical-to-default transform of every page that gets an annotation, read before the query starts.
   procedure Read_Transforms is
      procedure Want (Number : Positive) is
         Page : Pages.Page_Descriptor;
      begin
         if Result = Success and then not Wanted (Number) then
            Wanted (Number) := True;
            Pages.Get (Doc, Number, Page, Result);
            if Result = Success then
               Transforms (Number) := Page.From_Canonical;
            end if;
         end if;
      end Want;
   begin
      Result := Success;
      for M of Items loop
         Want (M.Page);
      end loop;
      for E of Edits loop
         if E.Reframe and then E.Action /= Remove then
            Want (E.Page);
         end if;
      end loop;
   end Read_Transforms;

   procedure Build_And_Emit (State : not null Internal.Document_State.State_Access) is separate;

   --  A frame or colour edit names something to change, and its frame is finite and at least a point wide and high.
   function Finite (V : Long_Float) return Boolean is (Geometry.Is_Finite (V) and then abs V <= 1.0E6);
   function Valid_Edit (E : Annotation_Edit) return Boolean is
     ((E.Action /= Keep_Contents or else E.Reframe or else E.Recolour)
      and then (not E.Reframe or else E.Action = Remove
                or else (Finite (E.Frame.Lower_Left.X) and then Finite (E.Frame.Lower_Left.Y)
                         and then Finite (E.Frame.Upper_Right.X) and then Finite (E.Frame.Upper_Right.Y)
                         and then Geometry.Width (E.Frame) >= 1.0 and then Geometry.Height (E.Frame) >= 1.0)));

   function Valid_Edits return Boolean is
     (Natural (Edits.Length) <= Max_Edits
      and then (for all E of Edits => E.Page <= Count and then Valid_Text (E.Contents) and then Valid_Edit (E)));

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
     or else not Valid_Edits
   then
      return;
   end if;
   Result := Success;
   Read_Transforms;
   if Result = Success then
      Build_And_Emit (Internal.Document_State.Get (Doc));
   end if;
end Write;
