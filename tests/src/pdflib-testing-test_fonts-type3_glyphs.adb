separate (Pdflib.Testing.Test_Fonts)
procedure Type3_Glyphs (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);

   Square : constant Extra := Str (6, "", "1000 0 0 0 1000 1000 d1 0 0 1000 1000 re f");
   Red    : constant Extra := Str (7, "", "1000 0 d0 1 0 0 rg 0 0 500 1000 re f");

   procedure Draw (Content : String; Objects : Extra_List; S : in out R.Surface) is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      Build (File (Content, "/F1 5 0 R", Objects), List, Messages, Result);
      Assert (Result = Success, "build " & Content & ": " & Result'Image);
      R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
      Assert (Result = Success, "render: " & Result'Image);
   end Draw;

   function Colour (S : R.Surface; X, Y : Natural) return String is
     (R.Pixel (S, X, 100 - Y).R'Image & R.Pixel (S, X, 100 - Y).G'Image & R.Pixel (S, X, 100 - Y).B'Image);

   function Is_Blue (S : R.Surface; X, Y : Natural) return Boolean is
     (R.Pixel (S, X, 100 - Y).B > 200 and then R.Pixel (S, X, 100 - Y).R < 50);

   function Is_Red (S : R.Surface; X, Y : Natural) return Boolean is
     (R.Pixel (S, X, 100 - Y).R > 200 and then R.Pixel (S, X, 100 - Y).B < 50);

   function Is_White (S : R.Surface; X, Y : Natural) return Boolean is
     (R.Pixel (S, X, 100 - Y).R > 200 and then R.Pixel (S, X, 100 - Y).G > 200
      and then R.Pixel (S, X, 100 - Y).B > 200);

   Both : constant Extra_List := Type3_Objects ("/a 6 0 R /b 7 0 R", [Square, Red]);
begin
   --  d1: the procedure paints with the text's colour; the glyph space
   --  maps through FontMatrix, size and text position: x 10 .. 30, y 10 .. 30.
   declare
      S : R.Surface;
   begin
      Draw ("0 0 1 rg BT /F1 20 Tf 10 10 Td (a) Tj ET", Both, S);
      Assert (Is_Blue (S, 20, 20), "d1 glyph in the fill colour:" & Colour (S, 20, 20));
      Assert (Is_White (S, 35, 20) and then Is_White (S, 20, 35) and then Is_White (S, 5, 20),
              "d1 glyph within its em square");
   end;
   --  d0: the procedure's own colour; the advance from /Widths (1000 for a, 500 for b).
   declare
      S : R.Surface;
   begin
      Draw ("0 0 1 rg BT /F1 20 Tf 10 10 Td (ab) Tj ET", Both, S);
      Assert (Is_Blue (S, 20, 20), "first glyph");
      Assert (Is_Red (S, 34, 20), "d0 glyph in its own colour, placed after a's width:" & Colour (S, 34, 20));
      Assert (Is_White (S, 42, 20), "the d0 glyph is half an em wide");
   end;
   --  The text matrix, horizontal scale and rise apply; the procedure's
   --  q/Q and its colour do not leak into the text that follows.
   declare
      S : R.Surface;
   begin
      Draw ("0 0 1 rg BT /F1 20 Tf 200 Tz 10 10 Td (b) Tj 0 0 1 rg (a) Tj ET", Both, S);
      Assert (Is_Red (S, 25, 20), "horizontal scale widens the d0 glyph:" & Colour (S, 25, 20));
      Assert (Is_Blue (S, 45, 20), "the following d1 glyph uses the text colour again:" & Colour (S, 45, 20));
   end;
   --  The font's /Resources: a form drawn by the procedure.
   declare
      S : R.Surface;
   begin
      Draw ("0 0 1 rg BT /F1 20 Tf 10 10 Td (a) Tj ET",
            Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 /X Do"),
                                       Str (8, "/Type /XObject /Subtype /Form /BBox [0 0 1000 1000]",
                                            "0 0 1000 500 re f")],
                           Tail => " /Resources << /XObject << /X 8 0 R >> >>"), S);
      Assert (Is_Blue (S, 20, 13) and then Is_White (S, 20, 25), "form from the font's resources");
   end;
   --  Without /Resources, the resources of the content showing the text.
   declare
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      S        : R.Surface;
   begin
      Build (File ("0 0 1 rg BT /F1 20 Tf 10 10 Td (a) Tj ET", "/F1 5 0 R",
                   Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 /X Do"),
                                              Str (8, "/Type /XObject /Subtype /Form /BBox [0 0 1000 1000]",
                                                   "0 500 1000 500 re f")]),
                   Other_Resources => "/XObject << /X 8 0 R >>"), List, Messages, Result);
      Assert (Result = Success, "content resources: " & Result'Image);
      R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
      Assert (Is_Blue (S, 20, 27) and then Is_White (S, 20, 13), "form from the content's resources");
   end;
   --  Invisible text draws nothing. The rendering mode has no effect on
   --  glyph procedures (D12): modes 4 .. 6 paint as 0 .. 2, mode 7 as 3,
   --  and Type3 text adds nothing to a text clip, so it clips nothing.
   declare
      S : R.Surface;
   begin
      Draw ("0 0 1 rg BT /F1 20 Tf 3 Tr 10 10 Td (a) Tj ET", Both, S);
      Assert (Is_White (S, 20, 20), "mode 3 runs no procedure");
   end;
   declare
      S : R.Surface;
   begin
      Draw ("0 0 1 rg BT /F1 20 Tf 4 Tr 10 10 Td (a) Tj ET 1 0 0 rg 40 0 10 10 re f", Both, S);
      Assert (Is_Blue (S, 20, 20), "mode 4 paints the procedure:" & Colour (S, 20, 20));
      Assert (Is_Red (S, 45, 5), "mode 4 Type3 text clips nothing:" & Colour (S, 45, 5));
   end;
   declare
      S : R.Surface;
   begin
      Draw ("0 0 1 rg q BT /F1 20 Tf 7 Tr 10 10 Td (a) Tj ET 1 0 0 rg 0 0 200 100 re f Q", Both, S);
      Assert (Is_Red (S, 20, 20) and then Is_Red (S, 60, 50), "mode 7 Type3 text neither paints nor clips:"
              & Colour (S, 20, 20) & Colour (S, 60, 50));
   end;
   --  Malformed procedures: no d0/d1 first, colour in d1, d0 elsewhere,
   --  unbalanced q, an image that is not a mask in d1, a cycle.
   Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                         Type3_Objects ("/a 6 0 R", [Str (6, "", "0 0 1000 1000 re f")]),
                         Expect => Diag.Font_Invalid) = Invalid_Document, "no d0 or d1");
   Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET", Type3_Objects ("/a 6 0 R", [Str (6, "", "")]),
                         Expect => Diag.Font_Invalid) = Invalid_Document, "an empty procedure");
   Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                         Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 0.5 g 0 0 9 9 re f")]),
                         Expect => Diag.Font_Invalid) = Invalid_Document, "colour in d1");
   Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                         Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 d0 1000 0 d0")]),
                         Expect => Diag.Operator_Context_Invalid) = Invalid_Document, "a second d0");
   Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                         Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 d0 q 0 0 9 9 re f")]),
                         Expect => Diag.Graphics_State_Unbalanced) = Invalid_Document, "unbalanced q");
   Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                         Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 /I Do"),
                                                    Str (8, "/Type /XObject /Subtype /Image /Width 1 /Height 1"
                                                         & " /ColorSpace /DeviceGray /BitsPerComponent 8", "A")],
                                        Tail => " /Resources << /XObject << /I 8 0 R >> >>"),
                         Expect => Diag.Font_Invalid) = Invalid_Document, "a colour image in d1");
   Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                         Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 d0 BT /F1 1 Tf (a) Tj ET")]),
                         Expect => Diag.Object_Cycle) = Invalid_Document, "a procedure showing its own glyph");
   Assert (Build_Status ("1000 0 d0", Both, Expect => Diag.Operator_Context_Invalid) = Invalid_Document,
           "d0 in page content");
   --  Nesting is bounded with forms.
   declare
      P : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      P.Nested_Forms := 1;
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET", Both, Profile => P) = Success, "one level fits");
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                            Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 /X Do"),
                                                       Str (8, "/Type /XObject /Subtype /Form /BBox [0 0 1 1]",
                                                            "")],
                                           Tail => " /Resources << /XObject << /X 8 0 R >> >>"),
                            Profile => P, Expect => Diag.Limit_Exceeded)
              = Resource_Limit_Exceeded, "a form in a procedure is a second level");
   end;
end Type3_Glyphs;
