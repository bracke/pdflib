with Ada.Containers.Ordered_Maps;
with Ada.Strings.Unbounded;
with Pdflib.Geometry;
with Pdflib.Internal.Drawings;
with Pdflib.Internal.Objects;
with Pdflib.Pages;

package body Pdflib.Annotation_Exchange is

   use Ada.Strings.Unbounded;
   use type Annotation_Copies.Markup_Kind;
   use type Byte;

   package AC renames Annotation_Copies;
   subtype Markup is AC.Markup;
   LF : constant Character := ASCII.LF;

   package Matrix_Maps is new Ada.Containers.Ordered_Maps (Positive, Geometry.Matrix, "<", Geometry."=");

   ---------------------------------------------------------------------------------------------------------
   --  Text
   ---------------------------------------------------------------------------------------------------------

   --  The code points of UTF-8 text; Valid is False, and the result empty, for text that is not UTF-8.
   function Code_Points (Text : String; Valid : out Boolean) return Wide_Wide_String is
      Result : Wide_Wide_String (1 .. Text'Length);
      Last : Natural := 0;
      I : Positive := Text'First;
   begin
      Valid := True;
      while I <= Text'Last loop
         declare
            B : constant Natural := Character'Pos (Text (I));
            Needed : constant Natural :=
              (if B < 16#80# then 0 elsif B in 16#C2# .. 16#DF# then 1 elsif B in 16#E0# .. 16#EF# then 2
               elsif B in 16#F0# .. 16#F4# then 3 else 9);
            Code : Natural := (case Needed is when 0 => B, when 1 => B mod 32, when 2 => B mod 16,
                                when 3 => B mod 8, when others => 0);
         begin
            if Needed = 9 or else I + Needed > Text'Last then
               Valid := False;
               return "";
            end if;
            for K in 1 .. Needed loop
               if Character'Pos (Text (I + K)) not in 16#80# .. 16#BF# then
                  Valid := False;
                  return "";
               end if;
               Code := Code * 64 + Character'Pos (Text (I + K)) mod 64;
            end loop;
            if (Needed = 2 and then Code < 16#800#) or else (Needed = 3 and then Code not in 16#1_0000# .. 16#10_FFFF#)
              or else Code in 16#D800# .. 16#DFFF#
            then
               Valid := False;
               return "";
            end if;
            Last := Last + 1;
            Result (Last) := Wide_Wide_Character'Val (Code);
            I := I + Needed + 1;
         end;
      end loop;
      return Result (1 .. Last);
   end Code_Points;

   function Is_UTF_8 (Text : String) return Boolean is
      Valid : Boolean;
      Unused : constant Wide_Wide_String := Code_Points (Text, Valid);
   begin
      return Valid;
   end Is_UTF_8;

   --  Code in UTF-8.
   function UTF_8 (Code : Natural) return String is
     (if Code < 16#80# then [1 => Character'Val (Code)]
      elsif Code < 16#800# then [Character'Val (16#C0# + Code / 64), Character'Val (16#80# + Code mod 64)]
      elsif Code < 16#1_0000# then
        [Character'Val (16#E0# + Code / 4096), Character'Val (16#80# + Code / 64 mod 64),
         Character'Val (16#80# + Code mod 64)]
      else
        [Character'Val (16#F0# + Code / 262_144), Character'Val (16#80# + Code / 4096 mod 64),
         Character'Val (16#80# + Code / 64 mod 64), Character'Val (16#80# + Code mod 64)]);

   --  A number with at most four decimals, trailing zeros dropped.
   function Num (Value : Long_Float) return String is
      V : constant Long_Float := (if Value'Valid and then abs Value < 1.0E12 then Value else 0.0);
      Scaled : constant Long_Long_Integer := Long_Long_Integer (Long_Float'Rounding (V * 10_000.0));
      Whole : constant String := Long_Long_Integer'Image (abs Scaled / 10_000);
      Part : constant String := Long_Long_Integer'Image (abs Scaled mod 10_000 + 10_000);
      Last : Natural := Part'Last;
   begin
      while Last >= Part'First + 2 and then Part (Last) = '0' loop
         Last := Last - 1;
      end loop;
      return (if Scaled < 0 then "-" else "") & Whole (Whole'First + 1 .. Whole'Last)
        & (if Last >= Part'First + 2 then "." & Part (Part'First + 2 .. Last) else "");
   end Num;

   function Point_Text (P : Geometry.Point; Comma : Boolean := True) return String is
     (Num (P.X) & (if Comma then "," else " ") & Num (P.Y));

   function Hex_Byte (Value : Natural) return String is
      Digit : constant String := "0123456789ABCDEF";
   begin
      return [Digit (Value / 16 + 1), Digit (Value mod 16 + 1)];
   end Hex_Byte;

   function Channel (V : Long_Float) return Natural is (Natural (Long_Float'Rounding (V * 255.0)));

   --  Text for XML: the five characters XML gives a meaning escaped, other control characters dropped.
   function Escaped (Text : String) return String is
      Result : Unbounded_String;
   begin
      for C of Text loop
         case C is
            when '&' => Append (Result, "&amp;");
            when '<' => Append (Result, "&lt;");
            when '>' => Append (Result, "&gt;");
            when '"' => Append (Result, "&quot;");
            when ''' => Append (Result, "&apos;");
            when ASCII.HT | ASCII.LF => Append (Result, C);
            when ASCII.CR => Append (Result, "&#13;");
            when Character'Val (0) .. Character'Val (8) | Character'Val (11) | Character'Val (12)
               | Character'Val (14) .. Character'Val (31) => null;
            when others => Append (Result, C);
         end case;
      end loop;
      return To_String (Result);
   end Escaped;

   --  A PDF text string of UTF-8 text: a literal for printable ASCII, otherwise UTF-16BE in hex after its mark.
   function PDF_Text (Text : String) return String is
      Valid : Boolean;
      Codes : constant Wide_Wide_String := Code_Points (Text, Valid);
      Result : Unbounded_String;
   begin
      if (for all C of Text => C in ' ' .. '~') then
         Append (Result, "(");
         for C of Text loop
            if C in '(' | ')' | '\' then
               Append (Result, '\');
            end if;
            Append (Result, C);
         end loop;
         return To_String (Result) & ")";
      end if;
      Append (Result, "<FEFF");
      for W of Codes loop
         declare
            Code : constant Natural := Wide_Wide_Character'Pos (W);
         begin
            if Code >= 16#1_0000# then
               declare
                  Rest : constant Natural := Code - 16#1_0000#;
                  High : constant Natural := 16#D800# + Rest / 1024;
                  Low : constant Natural := 16#DC00# + Rest mod 1024;
               begin
                  Append (Result, Hex_Byte (High / 256) & Hex_Byte (High mod 256) & Hex_Byte (Low / 256)
                          & Hex_Byte (Low mod 256));
               end;
            else
               Append (Result, Hex_Byte (Code / 256) & Hex_Byte (Code mod 256));
            end if;
         end;
      end loop;
      return To_String (Result) & ">";
   end PDF_Text;

   ---------------------------------------------------------------------------------------------------------
   --  Writing
   ---------------------------------------------------------------------------------------------------------

   function Element_Name (Kind : AC.Markup_Kind) return String is
     (case Kind is
         when AC.Highlight => "highlight", when AC.Note => "text", when AC.Ink => "ink",
         when AC.Square => "square", when AC.Circle => "circle", when AC.Free_Text => "freetext",
         when AC.Line => "line", when AC.Polygon => "polygon", when AC.Stamp => "stamp");

   function Subtype_Name (Kind : AC.Markup_Kind) return String is
     (case Kind is
         when AC.Highlight => "Highlight", when AC.Note => "Text", when AC.Ink => "Ink",
         when AC.Square => "Square", when AC.Circle => "Circle", when AC.Free_Text => "FreeText",
         when AC.Line => "Line", when AC.Polygon => "Polygon", when AC.Stamp => "Stamp");

   --  The annotation's /Rect in default user space.
   function Rect_Of (M : Markup; F : Geometry.Matrix) return Geometry.Rectangle is
   begin
      case M.Kind is
         when AC.Highlight =>
            declare
               Low : Geometry.Point := (Long_Float'Last, Long_Float'Last);
               High : Geometry.Point := (Long_Float'First, Long_Float'First);
            begin
               for Q of M.Quads loop
                  for P of Q loop
                     declare
                        D : constant Geometry.Point := Geometry.Apply (F, P);
                     begin
                        Low := (Long_Float'Min (Low.X, D.X), Long_Float'Min (Low.Y, D.Y));
                        High := (Long_Float'Max (High.X, D.X), Long_Float'Max (High.Y, D.Y));
                     end;
                  end loop;
               end loop;
               return (Low, High);
            end;
         when AC.Note =>
            declare
               P : constant Geometry.Point := Geometry.Apply (F, M.Anchor);
            begin
               return ((P.X - 10.0, P.Y - 10.0), (P.X + 10.0, P.Y + 10.0));
            end;
         when others =>
            return Geometry.Transform_Bounds (F, Internal.Drawings.Bounds (M));
      end case;
   end Rect_Of;

   --  QuadPoints run upper left, upper right, lower left, lower right; a Quad runs from the lower left.
   Quad_Order : constant array (1 .. 4) of Positive := [4, 3, 1, 2];

   procedure Put_XFDF
     (Markups : AC.Markup_Vectors.Vector; From : Matrix_Maps.Map; File_Name : String; Text : in out Unbounded_String)
   is
   begin
      Append (Text, "<?xml version=""1.0"" encoding=""UTF-8""?>" & LF
              & "<xfdf xmlns=""http://ns.adobe.com/xfdf/"" xml:space=""preserve"">" & LF);
      if File_Name'Length > 0 then
         Append (Text, "<f href=""" & Escaped (File_Name) & """/>" & LF);
      end if;
      Append (Text, "<annots>" & LF);
      for M of Markups loop
         declare
            F : constant Geometry.Matrix := From.Element (M.Page);
            R : constant Geometry.Rectangle := Rect_Of (M, F);
            Name : constant String := Element_Name (M.Kind);
         begin
            Append (Text, "<" & Name & " page=""" & Num (Long_Float (M.Page - 1)) & """ rect="""
                    & Point_Text (R.Lower_Left) & "," & Point_Text (R.Upper_Right) & """ color=""#"
                    & Hex_Byte (Channel (M.Colour.Red)) & Hex_Byte (Channel (M.Colour.Green))
                    & Hex_Byte (Channel (M.Colour.Blue)) & """");
            if Length (M.Name) > 0 then
               Append (Text, " name=""" & Escaped (To_String (M.Name)) & """");
            end if;
            if M.Modified (1) /= ' ' then
               Append (Text, " date=""D:" & M.Modified & "Z""");
            end if;
            if M.Kind not in AC.Highlight | AC.Note | AC.Free_Text then
               Append (Text, " width=""" & Num (M.Line_Width) & """");
            end if;
            case M.Kind is
               when AC.Highlight =>
                  Append (Text, " coords=""");
                  for I in M.Quads.First_Index .. M.Quads.Last_Index loop
                     for K in Quad_Order'Range loop
                        Append (Text, (if I > M.Quads.First_Index or else K > 1 then "," else "")
                                & Point_Text (Geometry.Apply (F, M.Quads (I) (Quad_Order (K)))));
                     end loop;
                  end loop;
                  Append (Text, """");
               when AC.Note => Append (Text, " icon=""Comment""");
               when AC.Ink =>
                  if M.Marker then
                     Append (Text, " opacity=""0.5""");
                  end if;
               when AC.Line =>
                  Append (Text, " start=""" & Point_Text (Geometry.Apply (F, M.Anchor)) & """ end="""
                          & Point_Text (Geometry.Apply (F, M.Line_End)) & """ head=""None"" tail="""
                          & (if M.Arrow then "OpenArrow" else "None") & """");
               when AC.Stamp =>
                  if Internal.Drawings.Stamp_Name (M)'Length > 0 then
                     Append (Text, " icon=""" & Internal.Drawings.Stamp_Name (M) & """");
                  end if;
               when others => null;
            end case;
            Append (Text, ">" & LF);
            if Length (M.Contents) > 0 then
               Append (Text, "<contents>" & Escaped (To_String (M.Contents)) & "</contents>" & LF);
            end if;
            case M.Kind is
               when AC.Ink =>
                  Append (Text, "<inklist>" & LF);
                  for S of M.Strokes loop
                     Append (Text, "<gesture>");
                     for I in S.First_Index .. S.Last_Index loop
                        Append (Text, (if I > S.First_Index then ";" else "") & Point_Text (Geometry.Apply (F, S (I))));
                     end loop;
                     Append (Text, "</gesture>" & LF);
                  end loop;
                  Append (Text, "</inklist>" & LF);
               when AC.Polygon =>
                  Append (Text, "<vertices>");
                  for I in M.Strokes (1).First_Index .. M.Strokes (1).Last_Index loop
                     Append (Text, (if I > M.Strokes (1).First_Index then ";" else "")
                             & Point_Text (Geometry.Apply (F, M.Strokes (1) (I))));
                  end loop;
                  Append (Text, "</vertices>" & LF);
               when AC.Free_Text =>
                  Append (Text, "<defaultappearance>" & Escaped (Internal.Drawings.DA (M)) & "</defaultappearance>"
                          & LF);
               when others => null;
            end case;
            Append (Text, "</" & Name & ">" & LF);
         end;
      end loop;
      Append (Text, "</annots>" & LF & "</xfdf>" & LF);
   end Put_XFDF;

   procedure Put_FDF
     (Markups : AC.Markup_Vectors.Vector; From : Matrix_Maps.Map; File_Name : String; Text : in out Unbounded_String)
   is
      function Reference (N : Positive) return String is (Num (Long_Float (N)) & " 0 R");
   begin
      Append (Text, "%FDF-1.2" & LF & "%" & Character'Val (16#E2#) & Character'Val (16#E3#) & Character'Val (16#CF#)
              & Character'Val (16#D3#) & LF & "1 0 obj" & LF & "<</FDF<<");
      if File_Name'Length > 0 then
         Append (Text, "/F" & PDF_Text (File_Name));
      end if;
      Append (Text, "/Annots[");
      for K in 1 .. Natural (Markups.Length) loop
         Append (Text, (if K > 1 then " " else "") & Reference (K + 1));
      end loop;
      Append (Text, "]>>>>" & LF & "endobj" & LF);
      for K in Markups.First_Index .. Markups.Last_Index loop
         declare
            M : Markup renames Markups (K);
            F : constant Geometry.Matrix := From.Element (M.Page);
            R : constant Geometry.Rectangle := Rect_Of (M, F);
         begin
            Append (Text, Num (Long_Float (K - Markups.First_Index + 2)) & " 0 obj" & LF & "<</Type/Annot/Subtype/"
                    & Subtype_Name (M.Kind) & "/Page " & Num (Long_Float (M.Page - 1)) & "/Rect["
                    & Point_Text (R.Lower_Left, False) & " " & Point_Text (R.Upper_Right, False) & "]/C["
                    & Num (M.Colour.Red) & " " & Num (M.Colour.Green) & " " & Num (M.Colour.Blue) & "]/F 4");
            if Length (M.Contents) > 0 then
               Append (Text, "/Contents" & PDF_Text (To_String (M.Contents)));
            end if;
            if Length (M.Name) > 0 then
               Append (Text, "/NM" & PDF_Text (To_String (M.Name)));
            end if;
            if M.Modified (1) /= ' ' then
               Append (Text, "/M(D:" & M.Modified & "Z)");
            end if;
            if M.Kind not in AC.Highlight | AC.Note | AC.Free_Text then
               Append (Text, "/BS<</W " & Num (M.Line_Width) & ">>");
            end if;
            case M.Kind is
               when AC.Highlight =>
                  Append (Text, "/QuadPoints[");
                  for I in M.Quads.First_Index .. M.Quads.Last_Index loop
                     for Q in Quad_Order'Range loop
                        Append (Text, (if I > M.Quads.First_Index or else Q > 1 then " " else "")
                                & Point_Text (Geometry.Apply (F, M.Quads (I) (Quad_Order (Q))), False));
                     end loop;
                  end loop;
                  Append (Text, "]");
               when AC.Note => Append (Text, "/Name/Comment");
               when AC.Ink =>
                  Append (Text, "/InkList[");
                  for S of M.Strokes loop
                     Append (Text, "[");
                     for I in S.First_Index .. S.Last_Index loop
                        Append (Text, (if I > S.First_Index then " " else "") & Point_Text (Geometry.Apply (F, S (I)),
                                                                                             False));
                     end loop;
                     Append (Text, "]");
                  end loop;
                  Append (Text, "]" & (if M.Marker then "/CA 0.5" else ""));
               when AC.Free_Text => Append (Text, "/DA" & PDF_Text (Internal.Drawings.DA (M)));
               when AC.Line =>
                  Append (Text, "/L[" & Point_Text (Geometry.Apply (F, M.Anchor), False) & " "
                          & Point_Text (Geometry.Apply (F, M.Line_End), False) & "]"
                          & (if M.Arrow then "/LE[/None/OpenArrow]" else ""));
               when AC.Polygon =>
                  Append (Text, "/Vertices[");
                  for I in M.Strokes (1).First_Index .. M.Strokes (1).Last_Index loop
                     Append (Text, (if I > M.Strokes (1).First_Index then " " else "")
                             & Point_Text (Geometry.Apply (F, M.Strokes (1) (I)), False));
                  end loop;
                  Append (Text, "]");
               when AC.Stamp =>
                  if Internal.Drawings.Stamp_Name (M)'Length > 0 then
                     Append (Text, "/Name/" & Internal.Drawings.Stamp_Name (M));
                  end if;
               when others => null;
            end case;
            Append (Text, ">>" & LF & "endobj" & LF);
         end;
      end loop;
      Append (Text, "trailer" & LF & "<</Root 1 0 R>>" & LF & "%%EOF" & LF);
   end Put_FDF;

   procedure Write
     (Doc       : Documents.Document;
      Markups   : Annotation_Copies.Markup_Vectors.Vector;
      Kind      : Format;
      File_Name : String;
      Emit      : not null access procedure (Data : Byte_Array);
      Result    : out Status)
   is
      From : Matrix_Maps.Map;
      Text : Unbounded_String;
   begin
      if not Doc.Is_Open then
         Result := Invalid_State;
         return;
      end if;
      Result := Invalid_Argument;
      if Natural (Markups.Length) > AC.Max_Markups or else not Is_UTF_8 (File_Name)
        or else (for some M of Markups => not AC.Is_Valid (M, Pages.Count (Doc)))
      then
         return;
      end if;
      Result := Success;
      for M of Markups loop
         if not From.Contains (M.Page) then
            declare
               Page : Pages.Page_Descriptor;
            begin
               Pages.Get (Doc, M.Page, Page, Result);
               if Result /= Success then
                  return;
               end if;
               From.Insert (M.Page, Page.From_Canonical);
            end;
         end if;
      end loop;
      case Kind is
         when XFDF => Put_XFDF (Markups, From, File_Name, Text);
         when FDF => Put_FDF (Markups, From, File_Name, Text);
      end case;
      declare
         Chunk : constant := 65_536;
         Total : constant Natural := Length (Text);
         First : Positive := 1;
      begin
         while First <= Total loop
            declare
               Part : constant String := Slice (Text, First, Natural'Min (Total, First + Chunk - 1));
            begin
               Emit ([for C of Part => Byte (Character'Pos (C))]);
               First := First + Part'Length;
            end;
         end loop;
      end;
   end Write;

   ---------------------------------------------------------------------------------------------------------
   --  Reading
   ---------------------------------------------------------------------------------------------------------

   --  The numbers in Text, separated by commas, semicolons or white space; Valid is False for anything else.
   function Numbers (Text : String; Valid : out Boolean) return AC.Point_Vectors.Vector is separate;

   --  The kind of annotation an XFDF element or an FDF /Subtype names; Found is False for any other.
   procedure Kind_Of (Name : String; Kind : out AC.Markup_Kind; Found : out Boolean) is
   begin
      Found := True;
      for K in AC.Markup_Kind loop
         if Name = Element_Name (K) or else Name = Subtype_Name (K) then
            Kind := K;
            return;
         end if;
      end loop;
      Kind := AC.Note;
      Found := False;
   end Kind_Of;

   --  A width brought into Annotation_Copies.Line_Widths; 1 for none.
   function Width_Of (Value : Long_Float) return Long_Float is
     (if not Value'Valid or else Value <= 0.0 then 1.0
      else Long_Float'Max (AC.Line_Widths'First, Long_Float'Min (AC.Line_Widths'Last, Value)));

   --  A font size brought into Annotation_Copies.Font_Sizes; 12 for none.
   function Size_Of (Value : Long_Float) return Long_Float is
     (if not Value'Valid or else Value <= 0.0 then 12.0
      else Long_Float'Max (AC.Font_Sizes'First, Long_Float'Min (AC.Font_Sizes'Last, Value)));

   --  The size of a default appearance string such as "/Helv 12 Tf 0 g": the number before Tf.
   function DA_Size (DA : String) return Long_Float is
      At_Tf : Natural := 0;
   begin
      for I in DA'First .. DA'Last - 1 loop
         if DA (I .. I + 1) = "Tf" and then (I = DA'First or else DA (I - 1) = ' ') then
            At_Tf := I;
         end if;
      end loop;
      if At_Tf > DA'First then
         declare
            Last : constant Natural := At_Tf - 2;
            First : Natural := Last;
            Valid : Boolean;
         begin
            while First > DA'First and then DA (First - 1) in '0' .. '9' | '.' loop
               First := First - 1;
            end loop;
            if Last >= First and then First >= DA'First then
               declare
                  Found : constant AC.Point_Vectors.Vector := Numbers (DA (First .. Last) & " 0", Valid);
               begin
                  if Valid and then Natural (Found.Length) = 1 then
                     return Size_Of (Found (1).X);
                  end if;
               end;
            end if;
         end;
      end if;
      return 12.0;
   end DA_Size;

   --  The text colour a default appearance string sets, "r g b rg" or "g g", into Colour; left as it is
   --  without one.
   procedure DA_Colour (DA : String; Colour : in out AC.Colour) is
      --  The words of DA before position Stop, as many as Count, as numbers.
      function Before (Stop, Count : Natural; Valid : out Boolean) return AC.Point_Vectors.Vector is
         Start : Natural := Stop;
         Seen : Natural := 0;
      begin
         while Start > DA'First and then Seen < Count loop
            Start := Start - 1;
            while Start > DA'First and then DA (Start) = ' ' loop
               Start := Start - 1;
            end loop;
            while Start > DA'First and then DA (Start - 1) /= ' ' loop
               Start := Start - 1;
            end loop;
            Seen := Seen + 1;
         end loop;
         return Numbers (DA (Start .. Stop - 1) & (if Count mod 2 = 1 then " 0" else ""), Valid);
      end Before;
      function Clamped (V : Long_Float) return Long_Float is (Long_Float'Max (0.0, Long_Float'Min (1.0, V)));
      Valid : Boolean;
   begin
      for K in DA'First + 1 .. DA'Last loop
         if (K = DA'Last or else DA (K + 1) = ' ') and then DA (K - 1) = ' ' then
            if DA (K) = 'g' and then K >= DA'First + 2 and then DA (K - 2) /= ' ' then
               declare
                  Grey : constant AC.Point_Vectors.Vector := Before (K - 1, 1, Valid);
               begin
                  if Valid and then Natural (Grey.Length) = 1 then
                     Colour := (Clamped (Grey (1).X), Clamped (Grey (1).X), Clamped (Grey (1).X));
                  end if;
               end;
            end if;
         elsif K > DA'First + 1 and then DA (K - 1 .. K) = "rg" and then (K = DA'Last or else DA (K + 1) = ' ')
           and then DA (K - 2) = ' '
         then
            declare
               Parts : constant AC.Point_Vectors.Vector := Before (K - 2, 3, Valid);
            begin
               if Valid and then Natural (Parts.Length) = 2 then
                  Colour := (Clamped (Parts (1).X), Clamped (Parts (1).Y), Clamped (Parts (2).X));
               end if;
            end;
         end if;
      end loop;
   end DA_Colour;

   --  A stamp's text from its standard name: NotApproved becomes Not Approved.
   function Stamp_Text (Name : String) return String is
      Result : Unbounded_String;
   begin
      for I in Name'Range loop
         if I > Name'First and then Name (I) in 'A' .. 'Z' and then Name (I - 1) in 'a' .. 'z' then
            Append (Result, ' ');
         end if;
         Append (Result, Name (I));
      end loop;
      return To_String (Result);
   end Stamp_Text;

   --  The 14 digits YYYYMMDDHHmmSS of a PDF date such as D:20261230120000Z, all spaces when it has fewer
   --  than the date's eight; a time is taken as UTC.
   function Modified_Of (Date : String) return String is
      Digits_Of : String (1 .. 14) := "00000000000000";
      Count : Natural := 0;
      I : Positive := Date'First;
   begin
      if Date'Length >= 2 and then Date (Date'First .. Date'First + 1) = "D:" then
         I := Date'First + 2;
      end if;
      while I <= Date'Last and then Date (I) in '0' .. '9' and then Count < 14 loop
         Count := Count + 1;
         Digits_Of (Count) := Date (I);
         I := I + 1;
      end loop;
      return (if Count >= 8 then Digits_Of else [1 .. 14 => ' ']);
   end Modified_Of;

   --  A stamp's name and text completed from each other: a standard name without text shows its name.
   procedure Finish_Stamp (M : in out Markup; Icon : String) is
      Standard : constant String := Internal.Drawings.Standard_Name (Icon);
   begin
      if Standard'Length > 0 then
         M.Stamp_Name := To_Unbounded_String (Standard);
      end if;
      if Length (M.Contents) = 0 then
         M.Contents := To_Unbounded_String (Stamp_Text (if Standard'Length > 0 then Standard else Icon));
      end if;
   end Finish_Stamp;

   --  A line's ends with its arrowhead at the end: one only at the start swaps them.
   procedure Finish_Line (M : in out Markup; Head, Tail : String) is
      Start : constant Geometry.Point := M.Anchor;
   begin
      M.Arrow := Tail'Length > 0 and then Tail /= "None";
      if not M.Arrow and then Head'Length > 0 and then Head /= "None" then
         M.Anchor := M.Line_End;
         M.Line_End := Start;
         M.Arrow := True;
      end if;
   end Finish_Line;

   --  An annotation dictionary as a markup in default user space, its entries resolved by Direct: on Page, or
   --  with Page 0 on the page its zero-based /Page names. Taken is False for a kind Write does not write or
   --  geometry it does not take.
   procedure Take_Annotation
     (Annotation : Internal.Objects.Object;
      Direct     : not null access function (Value : Internal.Objects.Object) return Internal.Objects.Object;
      Page       : Natural;
      Item       : out Markup;
      Taken      : out Boolean) is separate;

   --  The annotations of an XFDF file, in default user space, their pages one-based.
   procedure Read_XFDF
     (Data : Byte_Array; Raw : in out AC.Markup_Vectors.Vector; Skipped : in out Natural; Result : out Status)
   is separate;

   --  The annotations of an FDF file, in default user space, their pages one-based.
   procedure Read_FDF
     (Doc : Documents.Document; Data : Byte_Array; Raw : in out AC.Markup_Vectors.Vector; Skipped : in out Natural;
      Result : out Status)
   is separate;

   --  Raw's annotations moved to canonical page space on Doc's pages, the invalid ones counted in Skipped.
   --  M with every point moved by T, its rectangle to T's bounds of it.
   function In_Page_Space (M : Markup; T : Geometry.Matrix) return Markup is
      Moved : Markup := M;
   begin
      for Q of Moved.Quads loop
         for P of Q loop
            P := Geometry.Apply (T, P);
         end loop;
      end loop;
      for S of Moved.Strokes loop
         for P of S loop
            P := Geometry.Apply (T, P);
         end loop;
      end loop;
      Moved.Anchor := Geometry.Apply (T, Moved.Anchor);
      Moved.Line_End := Geometry.Apply (T, Moved.Line_End);
      Moved.Box := Geometry.Transform_Bounds (T, Moved.Box);
      return Moved;
   end In_Page_Space;


   procedure Document_Markups
     (Doc     : Documents.Document;
      Edits   : Annotation_Copies.Edit_Vectors.Vector;
      Markups : out Annotation_Copies.Markup_Vectors.Vector;
      Skipped : out Natural;
      Result  : out Status) is separate;

   procedure Place
     (Doc : Documents.Document; Raw : AC.Markup_Vectors.Vector; Markups : in out AC.Markup_Vectors.Vector;
      Skipped : in out Natural; Result : out Status)
   is
      Count : constant Natural := Pages.Count (Doc);
      To : Matrix_Maps.Map;
   begin
      Result := Success;
      for R of Raw loop
         if R.Page > Count or else Natural (Markups.Length) >= AC.Max_Markups then
            Skipped := Skipped + 1;
         else
            if not To.Contains (R.Page) then
               declare
                  Page : Pages.Page_Descriptor;
               begin
                  Pages.Get (Doc, R.Page, Page, Result);
                  if Result /= Success then
                     return;
                  end if;
                  To.Insert (R.Page, Page.To_Canonical);
               end;
            end if;
            declare
               M : constant Markup := In_Page_Space (R, To.Element (R.Page));
            begin
               if AC.Is_Valid (M, Count) then
                  Markups.Append (M);
               else
                  Skipped := Skipped + 1;
               end if;
            end;
         end if;
      end loop;
   end Place;

   procedure Read
     (Doc     : Documents.Document;
      Data    : Byte_Array;
      Markups : out Annotation_Copies.Markup_Vectors.Vector;
      Skipped : out Natural;
      Result  : out Status)
   is
      Raw : AC.Markup_Vectors.Vector;
      First : Natural := Data'First;
      function Starts (Word : String) return Boolean is
        (First + Word'Length - 1 <= Data'Last
         and then (for all K in Word'Range => Data (First + K - Word'First) = Character'Pos (Word (K))));
   begin
      Markups.Clear;
      Skipped := 0;
      if not Doc.Is_Open then
         Result := Invalid_State;
         return;
      elsif Data'Length > Max_Exchange_Bytes then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      if Data'Length >= 2 and then ((Data (First) = 16#FE# and then Data (First + 1) = 16#FF#)
                                    or else (Data (First) = 16#FF# and then Data (First + 1) = 16#FE#))
      then
         Result := Unsupported_Feature;
         return;
      end if;
      if Starts ([Character'Val (16#EF#), Character'Val (16#BB#), Character'Val (16#BF#)]) then
         First := First + 3;
      end if;
      while First <= Data'Last and then Data (First) in 9 | 10 | 12 | 13 | 32 loop
         First := First + 1;
      end loop;
      if Starts ("%FDF") then
         Read_FDF (Doc, Data, Raw, Skipped, Result);
      elsif Starts ("<") then
         Read_XFDF (Data (First .. Data'Last), Raw, Skipped, Result);
      else
         Result := Invalid_Document;
      end if;
      if Result = Success then
         Place (Doc, Raw, Markups, Skipped, Result);
      end if;
      if Result /= Success then
         Markups.Clear;
      end if;
   end Read;

end Pdflib.Annotation_Exchange;
