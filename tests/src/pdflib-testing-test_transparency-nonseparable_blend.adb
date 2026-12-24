separate (Pdflib.Testing.Test_Transparency)
procedure Nonseparable_Blend (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;
   --  Expected vectors for backdrop (0.8 0.4 0.2) and source (0.2 0.5 0.6):
   --  opaque, source alpha 0.5, and backdrop alpha 0.5 over a transparent
   --  page, computed by hand from Lum, SetLum, ClipColor, Sat and SetSat of
   --  ISO 32000-2 11.3.5.3 and the compositing formula of 11.3.6.
   type Triple is array (1 .. 3) of Natural;
   type Case_Row is record
      Mode    : Unbounded_String;
      Opaque  : Triple;
      Half    : Triple;
      Partial : Triple;
   end record;
   function Row (Mode : String; O, H, P : Triple) return Case_Row is ((To_Unbounded_String (Mode), O, H, P));
   Rows : constant array (Positive range <>) of Case_Row :=
     [Row ("Hue", [42, 157, 195], [123, 130, 123], [47, 142, 174]),
      Row ("Saturation", [178, 110, 76], [191, 106, 64], [115, 119, 115]),
      Row ("Color", [71, 147, 173], [137, 125, 112], [61, 137, 163]),
      Row ("Luminosity", [184, 82, 31], [194, 92, 41], [118, 105, 92])];
   Transparent : constant R.Render_Options := (Background => R.Transparent, others => <>);
   Backdrop    : constant String := "0.8 0.4 0.2 rg 0 0 1 1 re f ";
   Source      : constant String := " 0.2 0.5 0.6 rg 0 0 1 1 re f";

   --  Backdrop Back, then Front painted with mode Mode, on a 1 x 1 page.
   function Pair (Back, Mode, Front : String) return Byte_Array is
     (File (Back & " rg 0 0 1 1 re f /B gs " & Front & " rg 0 0 1 1 re f", 1, 1,
            "/ExtGState << /B << /BM /" & Mode & " >> >>"));
begin
   for Item of Rows loop
      declare
         Mode : constant String := To_String (Item.Mode);
         Res  : constant String := "/ExtGState << /B << /BM /" & Mode & " >> /H << /BM /" & Mode
           & " /ca 0.5 >> /Back << /ca 0.5 >> /One << /ca 1 /BM /" & Mode & " >> >>";
      begin
         Draw (File (Backdrop & "/B gs" & Source, 1, 1, Res), S, Mode);
         Check_Pixel (S, 0, 0, Item.Opaque (1), Item.Opaque (2), Item.Opaque (3), 1, "D32 " & Mode & " opaque");
         Draw (File (Backdrop & "/H gs" & Source, 1, 1, Res), S, Mode);
         Check_Pixel (S, 0, 0, Item.Half (1), Item.Half (2), Item.Half (3), 1, "D32 " & Mode & " source alpha 0.5");
         Draw (File ("/Back gs " & Backdrop & "/One gs" & Source, 1, 1, Res), S, Mode, Transparent);
         Check_Pixel (S, 0, 0, Item.Partial (1), Item.Partial (2), Item.Partial (3), 1,
                      "D32 " & Mode & " backdrop alpha 0.5");
         Assert (R.Pixel (S, 0, 0).A = 255, "D32 " & Mode & " result alpha");
         --  Over a transparent backdrop the source colour is kept.
         Draw (File ("/B gs" & Source, 1, 1, Res), S, Mode, Transparent);
         Check_Pixel (S, 0, 0, 51, 128, 153, 1, "D32 " & Mode & " over nothing");
      end;
   end loop;

   --  ClipColor: SetLum leaves [0, 1] above (x > 1) and below (n < 0).
   Draw (Pair ("1 1 1", "Color", "1 0 0"), S, "color white");
   Check_Pixel (S, 0, 0, 255, 255, 255, 1, "D32 Color: red at luminosity 1 clips to white");
   Draw (Pair ("0.5 0.5 0.5", "Color", "1 0 0"), S, "color grey");
   Check_Pixel (S, 0, 0, 255, 73, 73, 1, "D32 Color: red at luminosity 0.5, x > 1 clipped");
   Draw (Pair ("0 0 1", "Luminosity", "0.9 0.9 0.9"), S, "luminosity blue");
   Check_Pixel (S, 0, 0, 226, 226, 255, 1, "D32 Luminosity: blue lifted to 0.9, x > 1 clipped");
   Draw (Pair ("1 1 0", "Luminosity", "0.1 0.1 0.1"), S, "luminosity yellow");
   Check_Pixel (S, 0, 0, 29, 29, 0, 1, "D32 Luminosity: yellow lowered to 0.1, n < 0 clipped");
   --  SetSat of a grey has no hue: Saturation and Hue on a grey backdrop keep it.
   Draw (Pair ("0.5 0.5 0.5", "Saturation", "1 0 0"), S, "saturation grey");
   Check_Grey (S, 0, 0, 128, 1, "D32 Saturation on a grey backdrop changes nothing");
   Draw (Pair ("0.5 0.5 0.5", "Hue", "1 0 0"), S, "hue grey");
   Check_Grey (S, 0, 0, 128, 1, "D32 Hue onto a grey backdrop stays grey");
   --  Equal components with a tie in SetSat (min = mid).
   Draw (Pair ("0.8 0.4 0.2", "Hue", "0.2 0.2 0.6"), S, "hue tie");
   Check_Pixel (S, 0, 0, 111, 111, 255, 1, "D32 Hue with two equal source components, x > 1 clipped");

   --  The BM array form: the first recognised name is used.
   Draw (File (Backdrop & "/B gs" & Source, 1, 1, "/ExtGState << /B << /BM [/Bogus /Luminosity /Multiply] >> >>"),
         S, "array");
   Check_Pixel (S, 0, 0, 184, 82, 31, 1, "D32 BM array: Luminosity is the first recognised name");

   --  Transparency groups on a 10 x 10 page over the backdrop colour.
   declare
      function Group_Page (Group : String; Content : String; Before : String := "") return Byte_Array is
        (File ("0.8 0.4 0.2 rg 0 0 10 10 re f " & Before & " /Fm Do", 10, 10,
               "/XObject << /Fm 5 0 R >> /ExtGState << /L << /BM /Luminosity >> /C << /BM /Color >> >>",
               [Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Group << /S /Transparency " & Group
                     & " >> /Resources << /ExtGState << /L << /BM /Luminosity >> /C << /BM /Color >> >> >>",
                     Content)]));
   begin
      Draw (Group_Page ("/I false", "/L gs 0.2 0.5 0.6 rg 0 0 10 10 re f"), S, "non-isolated");
      Check_Pixel (S, 5, 5, 184, 82, 31, 1, "D32 Luminosity inside a non-isolated group blends with the page");
      Draw (Group_Page ("/I true", "/L gs 0.2 0.5 0.6 rg 0 0 10 10 re f"), S, "isolated");
      Check_Pixel (S, 5, 5, 51, 128, 153, 1, "D32 Luminosity inside an isolated group: nothing to blend with");
      Draw (Group_Page ("/I true", "0.2 0.5 0.6 rg 0 0 10 10 re f", "/C gs"), S, "group mode");
      Check_Pixel (S, 5, 5, 71, 147, 173, 1, "D32 group composited with Color at Do");
      Draw (Group_Page ("/I false /K true", "/C gs 0 0 1 rg 0 0 6 10 re f 0.2 0.5 0.6 rg 4 0 6 10 re f"), S,
            "knockout");
      Check_Pixel (S, 5, 5, 71, 147, 173, 1, "D32 knockout: Color against the group's initial backdrop");
   end;
end Nonseparable_Blend;
