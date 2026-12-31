with Pdflib.Internal.Embedded_Fonts;

separate (Pdflib.Annotation_Copies)
procedure Write
  (Doc     : Documents.Document;
   Items   : Markup_Vectors.Vector;
   Fills   : Fill_Vectors.Vector;
   Edits   : Edit_Vectors.Vector;
   Signing : Signature_Request;
   Signed  : Boolean;
   Emit    : not null access procedure (Data : Byte_Array);
   Result  : out Status;
   Cancel  : Cancellation.Token_Access;
   Font    : Appearance_Font;
   Layers  : Optional_Content.Layer_Choices)
is
   --  Whether layers are chosen (D72).
   Layered : constant Boolean := (for some C of Layers => C.Layer /= 0);
   --  With a font file (D65): its face, and how lines are put in the order they are shown.
   Embedded : constant Boolean := Length (Font.Font_File) > 0;
   Face : aliased Internal.Embedded_Fonts.Face;
   Display : constant Internal.Embedded_Fonts.Display_Function :=
     Internal.Embedded_Fonts.Display_Function (Font.Display);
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

   --  The signature field's name, and when it is signed (D57).
   Chosen_Name : Unbounded_String;
   Signed_At : String (1 .. 14) := Signing.Time;

   --  The name the new signature field gets: the one asked for, or the first SignatureN the form does not use.
   procedure Choose_Name is
      Form : Forms.Form_Info;
      Fields : Forms.Field_List;
      Messages : Diagnostics.Diagnostic_List;
      --  Whether a field is named Name, or is under a field so named.
      function Used (Name : String) return Boolean is
      begin
         for I in 1 .. Fields.Length loop
            declare
               Full : constant String :=
                 Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode
                   (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Fields.Element (I).Full_Name));
            begin
               if Full = Name or else (Full'Length > Name'Length
                                       and then Full (Full'First .. Full'First + Name'Length) = Name & ".")
               then
                  return True;
               end if;
            end;
         end loop;
         return False;
      end Used;
   begin
      if Signed_At = [1 .. 14 => ' '] then
         declare
            Image : constant String := Ada.Calendar.Formatting.Image (Ada.Calendar.Clock);
         begin
            Signed_At := Image (1 .. 4) & Image (6 .. 7) & Image (9 .. 10) & Image (12 .. 13) & Image (15 .. 16)
              & Image (18 .. 19);
         end;
      end if;
      Forms.Get_Fields (Doc, Form, Fields, Messages, Result, Cancel);
      if Result /= Success then
         return;
      elsif Length (Signing.Field_Name) > 0 then
         Chosen_Name := Signing.Field_Name;
         if Used (To_String (Chosen_Name)) then
            Result := Invalid_Argument;
         end if;
         return;
      end if;
      for N in 1 .. Fields.Length + 1 loop
         declare
            Name : constant String := "Signature" & Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left);
         begin
            if not Used (Name) then
               Chosen_Name := To_Unbounded_String (Name);
               return;
            end if;
         end;
      end loop;
   end Choose_Name;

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

   --  The signature's texts are UTF-8, its name has a part after its periods, and its time is digits.
   function Valid_Signing return Boolean is
     (Ada.Strings.Unbounded.Length (Signing.Bundle) > 0
      and then Valid_Text (Signing.Field_Name) and then Valid_Text (Signing.Reason)
      and then Valid_Text (Signing.Location)
      and then Ada.Strings.Fixed.Index (To_String (Signing.Field_Name), ".") = 0
      and then (Signing.Time = [1 .. 14 => ' '] or else (for all C of Signing.Time => C in '0' .. '9')));

begin
   Result := Invalid_Argument;
   if not Doc.Is_Open then
      Result := Invalid_State;
      return;
   elsif (not Signed and then not Layered and then Items.Is_Empty and then Fills.Is_Empty and then Edits.Is_Empty)
     or else Natural (Items.Length) > Max_Markups
     or else not (for all M of Items => Valid_Markup (M, Count))
     or else Natural (Fills.Length) > Max_Fills
     or else not (for all F of Fills => Length (F.Name) > 0 and then Valid_Text (F.Name) and then Valid_Text (F.Value))
     or else (for some I in 1 .. Natural (Fills.Length) =>
                (for some J in I + 1 .. Natural (Fills.Length) => Fills (I).Name = Fills (J).Name))
     or else not Valid_Edits
     or else (Signed and then not Valid_Signing)
   then
      return;
   end if;
   Result := Success;
   if Embedded then
      Face.Load (To_String (Font.Font_File), Max_Font_File, Result);
      if Result /= Success then
         return;
      end if;
   end if;
   Read_Transforms;
   if Result = Success and then Signed then
      Choose_Name;
   end if;
   if Result = Success then
      Build_And_Emit (Internal.Document_State.Get (Doc));
   end if;
end Write;
