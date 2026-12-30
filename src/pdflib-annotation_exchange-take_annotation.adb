with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Internal.Text_Strings;

separate (Pdflib.Annotation_Exchange)
procedure Take_Annotation
  (Annotation : Internal.Objects.Object;
   Direct     : not null access function (Value : Internal.Objects.Object) return Internal.Objects.Object;
   Page       : Natural;
   Item       : out Markup;
   Taken      : out Boolean)
is
   package Objects renames Internal.Objects;
   use type Objects.Object_Kind;

   function Entry_Of (Dict : Objects.Object; Key : String) return Objects.Object is
     (if Objects.Kind (Dict) = Objects.Dictionary_Object then Direct (Objects.Get (Dict, Key)) else Objects.Null_Value);

   --  The numbers of an array as points of consecutive pairs; Valid is False for anything else.
   function Points_Of (Value : Objects.Object; Valid : out Boolean) return AC.Point_Vectors.Vector is
      Found : AC.Point_Vectors.Vector;
   begin
      Valid := Objects.Kind (Value) = Objects.Array_Object and then Objects.Length (Value) mod 2 = 0
        and then Objects.Length (Value) <= 8 * AC.Max_Points;
      if Valid then
         for K in 1 .. Objects.Length (Value) / 2 loop
            declare
               X : constant Objects.Object := Direct (Objects.Element (Value, 2 * K - 1));
               Y : constant Objects.Object := Direct (Objects.Element (Value, 2 * K));
            begin
               if not (Objects.Is_Number (X) and then Objects.Is_Number (Y)) then
                  Valid := False;
                  Found.Clear;
                  return Found;
               end if;
               Found.Append (Geometry.Point'(Objects.Number_Value (X), Objects.Number_Value (Y)));
            end;
         end loop;
      end if;
      return Found;
   end Points_Of;

   --  A text string as UTF-8.
   function Text_Of (Value : Objects.Object) return String is
      Decoded : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String;
      Encoding : Internal.Text_Strings.Text_Encoding;
      Valid : Boolean;
      Out_Text : Unbounded_String;
   begin
      if Objects.Kind (Value) /= Objects.String_Object then
         return "";
      end if;
      Internal.Text_Strings.Decode (Objects.Bytes (Value), Decoded, Encoding, Valid);
      for W of Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Decoded) loop
         Append (Out_Text, UTF_8 (Wide_Wide_Character'Pos (W)));
      end loop;
      return To_String (Out_Text);
   end Text_Of;

   function Latin_1 (Value : Objects.Object) return String is
     (if Objects.Kind (Value) = Objects.String_Object then [for B of Objects.Bytes (Value) => Character'Val (B)]
      else "");

   function Name_Of (Value : Objects.Object) return String is
     (if Objects.Kind (Value) = Objects.Name_Object then Objects.Name_Text (Value) else "");

   function Number_Of (Value : Objects.Object; Default : Long_Float) return Long_Float is
     (if Objects.Is_Number (Value) then Objects.Number_Value (Value) else Default);

   --  One annotation dictionary as a markup in default user space.
   Kind : AC.Markup_Kind;
   Found, Valid : Boolean;
   M : Markup renames Item;
   Number : constant Objects.Object := (if Page = 0 then Entry_Of (Annotation, "Page") else Objects.Null_Value);
      Rect : constant AC.Point_Vectors.Vector := Points_Of (Entry_Of (Annotation, "Rect"), Valid);
      Colour : constant Objects.Object := Entry_Of (Annotation, "C");
      Border : constant Objects.Object := Entry_Of (Annotation, "BS");
begin
   Taken := False;
   Item := (others => <>);
   Kind_Of (Name_Of (Entry_Of (Annotation, "Subtype")), Kind, Found);
   if not Found or else (Page = 0 and then (Objects.Kind (Number) /= Objects.Integer_Object
                                            or else Objects.Integer_Value (Number) not in 0 .. 999_999))
   then
      return;
   end if;
   M := (Kind => Kind, Page => (if Page > 0 then Page else Positive (Objects.Integer_Value (Number) + 1)),
         others => <>);
   if Natural (Rect.Length) = 2 then
      M.Box := ((Long_Float'Min (Rect (1).X, Rect (2).X), Long_Float'Min (Rect (1).Y, Rect (2).Y)),
                (Long_Float'Max (Rect (1).X, Rect (2).X), Long_Float'Max (Rect (1).Y, Rect (2).Y)));
      M.Anchor := ((Rect (1).X + Rect (2).X) / 2.0, (Rect (1).Y + Rect (2).Y) / 2.0);
   end if;
   if Objects.Kind (Colour) = Objects.Array_Object then
      declare
         function Part (K : Positive) return Long_Float is
           (Long_Float'Max (0.0, Long_Float'Min (1.0, Number_Of (Direct (Objects.Element (Colour, K)), 0.0))));
      begin
         case Objects.Length (Colour) is
            when 1 => M.Colour := (Part (1), Part (1), Part (1));
            when 3 => M.Colour := (Part (1), Part (2), Part (3));
            when 4 =>
               M.Colour := ((1.0 - Part (1)) * (1.0 - Part (4)), (1.0 - Part (2)) * (1.0 - Part (4)),
                            (1.0 - Part (3)) * (1.0 - Part (4)));
            when others => null;
         end case;
      end;
   end if;
   M.Line_Width := Width_Of (Number_Of (Entry_Of (Border, "W"), 1.0));
   M.Contents := To_Unbounded_String (Text_Of (Entry_Of (Annotation, "Contents")));
   M.Name := To_Unbounded_String (Text_Of (Entry_Of (Annotation, "NM")));
   M.Modified := Modified_Of (Latin_1 (Entry_Of (Annotation, "M")));
   case Kind is
      when AC.Highlight =>
         declare
            Points : constant AC.Point_Vectors.Vector := Points_Of (Entry_Of (Annotation, "QuadPoints"), Valid);
         begin
            if not Valid or else Points.Is_Empty or else Natural (Points.Length) mod 4 /= 0 then
               return;
            end if;
            for Q in 0 .. Natural (Points.Length) / 4 - 1 loop
               declare
                  Quad : AC.Quad;
               begin
                  for K in Quad_Order'Range loop
                     Quad (Quad_Order (K)) := Points (4 * Q + K);
                  end loop;
                  M.Quads.Append (Quad);
               end;
            end loop;
         end;
      when AC.Ink =>
         declare
            List : constant Objects.Object := Entry_Of (Annotation, "InkList");
         begin
            if Objects.Kind (List) /= Objects.Array_Object or else Objects.Length (List) > AC.Max_Strokes then
               return;
            end if;
            for K in 1 .. Objects.Length (List) loop
               declare
                  Stroke : constant AC.Point_Vectors.Vector := Points_Of (Direct (Objects.Element (List, K)), Valid);
               begin
                  if not Valid then
                     return;
                  end if;
                  M.Strokes.Append (Stroke);
               end;
            end loop;
            M.Marker := Number_Of (Entry_Of (Annotation, "CA"), 1.0) < 0.99;
         end;
      when AC.Polygon =>
         declare
            Corners : constant AC.Point_Vectors.Vector := Points_Of (Entry_Of (Annotation, "Vertices"), Valid);
         begin
            if not Valid then
               return;
            end if;
            M.Strokes.Append (Corners);
         end;
      when AC.Line =>
         declare
            Ends : constant AC.Point_Vectors.Vector := Points_Of (Entry_Of (Annotation, "L"), Valid);
            Endings : constant Objects.Object := Entry_Of (Annotation, "LE");
            function Ending (K : Positive) return String is
              (if Objects.Kind (Endings) = Objects.Array_Object and then Objects.Length (Endings) = 2
               then Name_Of (Direct (Objects.Element (Endings, K))) else "");
         begin
            if not Valid or else Natural (Ends.Length) /= 2 then
               return;
            end if;
            M.Anchor := Ends (1);
            M.Line_End := Ends (2);
            Finish_Line (M, Ending (1), Ending (2));
         end;
      when AC.Free_Text =>
         M.Font_Size := DA_Size (Latin_1 (Entry_Of (Annotation, "DA")));
         if Objects.Kind (Colour) /= Objects.Array_Object then
            DA_Colour (Latin_1 (Entry_Of (Annotation, "DA")), M.Colour);
         end if;
      when AC.Stamp =>
         Finish_Stamp (M, Name_Of (Entry_Of (Annotation, "Name")));
      when others => null;
   end case;
   Taken := True;
end Take_Annotation;
