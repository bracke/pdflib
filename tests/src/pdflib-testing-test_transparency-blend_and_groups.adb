separate (Pdflib.Testing.Test_Transparency)
procedure Blend_And_Groups (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;
   --  Independent expected vectors for backdrop (0.8 0.4 0.2) and source
   --  (0.3 0.6 0.9): opaque, source alpha 0.5, and backdrop alpha 0.5
   --  over a transparent page (computed from the ISO 32000-2 formulas).
   type Triple is array (1 .. 3) of Natural;
   type Case_Row is record
      Mode    : Unbounded_String;
      Opaque  : Triple;
      Half    : Triple;
      Partial : Triple;
   end record;
   function Row (Mode : String; O, H, P : Triple) return Case_Row is ((To_Unbounded_String (Mode), O, H, P));
   Rows : constant array (Positive range <>) of Case_Row :=
     [Row ("Normal", [77, 153, 230], [140, 128, 140], [77, 153, 230]),
      Row ("Multiply", [61, 61, 46], [133, 82, 48], [69, 107, 138]),
      Row ("Screen", [219, 194, 235], [212, 148, 143], [148, 173, 232]),
      Row ("Overlay", [184, 122, 92], [194, 112, 71], [130, 138, 161]),
      Row ("Darken", [77, 102, 51], [140, 102, 51], [77, 128, 140]),
      Row ("Lighten", [204, 153, 230], [204, 128, 140], [140, 153, 230]),
      Row ("ColorDodge", [255, 255, 255], [230, 179, 153], [166, 204, 242]),
      Row ("ColorBurn", [85, 0, 28], [145, 51, 40], [81, 77, 129]),
      Row ("HardLight", [122, 133, 214], [163, 117, 133], [99, 143, 222]),
      Row ("SoftLight", [188, 114, 102], [196, 108, 76], [132, 133, 166]),
      Row ("Difference", [128, 51, 179], [166, 77, 115], [102, 102, 204]),
      Row ("Exclusion", [158, 133, 189], [181, 117, 120], [117, 143, 209])];
   Transparent : constant R.Render_Options := (Background => R.Transparent, others => <>);
begin
   for Item of Rows loop
      declare
         Mode : constant String := To_String (Item.Mode);
         Res  : constant String := "/ExtGState << /B << /BM /" & Mode & " >> /H << /BM /" & Mode
           & " /ca 0.5 >> /Back << /ca 0.5 >> /One << /ca 1 /BM /" & Mode & " >> >>";
      begin
         Draw (File ("0.8 0.4 0.2 rg 0 0 1 1 re f /B gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1, Res), S, Mode);
         Check_Pixel (S, 0, 0, Item.Opaque (1), Item.Opaque (2), Item.Opaque (3), 1, Mode & " opaque");
         Draw (File ("0.8 0.4 0.2 rg 0 0 1 1 re f /H gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1, Res), S, Mode);
         Check_Pixel (S, 0, 0, Item.Half (1), Item.Half (2), Item.Half (3), 1, Mode & " source alpha 0.5");
         Draw (File ("/Back gs 0.8 0.4 0.2 rg 0 0 1 1 re f /One gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1, Res), S,
               Mode, Transparent);
         Check_Pixel (S, 0, 0, Item.Partial (1), Item.Partial (2), Item.Partial (3), 1, Mode & " backdrop alpha");
         Assert (R.Pixel (S, 0, 0).A = 255, Mode & " result alpha");
         --  Alpha zero leaves the backdrop untouched.
         Draw (File ("0.8 0.4 0.2 rg 0 0 1 1 re f /Z gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1,
                     "/ExtGState << /Z << /BM /" & Mode & " /ca 0 >> >>"), S, Mode);
         Check_Pixel (S, 0, 0, 204, 102, 51, 0, Mode & " alpha zero");
      end;
   end loop;
   --  An array BM uses its first supported mode.
   Draw (File ("0.8 0.4 0.2 rg 0 0 1 1 re f /B gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1,
               "/ExtGState << /B << /BM [/Bogus /Multiply] >> >>"), S, "array");
   Check_Pixel (S, 0, 0, 61, 61, 46, 1, "BM array falls back to Multiply");

   --  Groups on a 10 x 10 page over an opaque red backdrop.
   declare
      function Group_Page (Group : String; Content : String; Before : String := "") return Byte_Array is
        (File ("1 0 0 rg 0 0 10 10 re f " & Before & " /Fm Do", 10, 10,
               "/XObject << /Fm 5 0 R >> /ExtGState << /H << /ca 0.5 >> /M << /BM /Multiply >> >>",
               [Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Group << /S /Transparency " & Group
                     & " >> /Resources << /ExtGState << /H << /ca 0.5 >> /M << /BM /Multiply >> >> >>",
                     Content)]));
   begin
      Draw (Group_Page ("/I true", "/M gs 0.5 g 0 0 10 10 re f"), S, "isolated");
      Check_Grey (S, 5, 5, 128, 1, "isolated: Multiply against a transparent backdrop");
      Draw (Group_Page ("/I false", "/M gs 0.5 g 0 0 10 10 re f"), S, "non-isolated");
      Check_Pixel (S, 5, 5, 128, 0, 0, 1, "non-isolated: Multiply against the page");
      Draw (Group_Page ("/I true", "0.5 g 0 0 10 10 re f", "/M gs"), S, "group mode");
      Check_Pixel (S, 5, 5, 128, 0, 0, 1, "group composited with the blend mode at Do");
      Draw (Group_Page ("/I true", "0 g 0 0 10 10 re f", "/H gs"), S, "group alpha");
      Check_Pixel (S, 5, 5, 128, 0, 0, 1, "group composited with the alpha at Do");
      Draw (Group_Page ("/I true", "/H gs 0 g 0 0 6 10 re f 4 0 6 10 re f"), S, "accumulate");
      Check_Pixel (S, 5, 5, 64, 0, 0, 1, "overlap accumulates");
      Check_Pixel (S, 1, 5, 128, 0, 0, 1, "single coat");
      Draw (Group_Page ("/I true /K true", "/H gs 0 g 0 0 6 10 re f 4 0 6 10 re f"), S, "knockout");
      Check_Pixel (S, 5, 5, 128, 0, 0, 1, "knockout: the later object replaces the earlier");
      Draw (Group_Page ("/I false /K true", "/H gs 0 g 0 0 6 10 re f 4 0 6 10 re f"), S, "knockout backdrop");
      Check_Pixel (S, 5, 5, 128, 0, 0, 1, "non-isolated knockout over the group backdrop");
      --  Alpha and mode are reset inside the group.
      Draw (Group_Page ("/I true", "0 g 0 0 10 10 re f", "/M gs"), S, "reset");
      Check_Pixel (S, 5, 5, 0, 0, 0, 1, "inside opaque, then Multiply");
   end;

   --  Soft masks: the mask group paints the left half white, the right black.
   declare
      function Masked (Mask : String; Group_Content : String; BBox : String := "[0 0 10 10]";
                       Content : String := "/SM gs 1 0 0 rg 0 0 10 10 re f") return Byte_Array is
        (File (Content, 10, 10, "/ExtGState << /SM << /SMask << " & Mask & " /G 5 0 R >> >> /None << /SMask"
               & " /None >> >>",
               [Str ("/Type /XObject /Subtype /Form /BBox " & BBox & " /Group << /S /Transparency /CS"
                     & " /DeviceGray >> /Resources << /ExtGState << /H << /ca 0.5 >> >> >>", Group_Content)]));
      Halves : constant String := "1 g 0 0 5 10 re f 0 g 5 0 5 10 re f";
   begin
      Draw (Masked ("/S /Luminosity", Halves), S, "luminosity");
      Check_Pixel (S, 2, 5, 255, 0, 0, 0, "luminosity 1 paints");
      Check_Pixel (S, 7, 5, 255, 255, 255, 0, "luminosity 0 masks out");
      Draw (Masked ("/S /Luminosity /TR << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>", Halves), S,
            "transfer");
      Check_Pixel (S, 2, 5, 255, 255, 255, 0, "transfer function inverts");
      Check_Pixel (S, 7, 5, 255, 0, 0, 0, "transfer function inverts");
      Draw (Masked ("/S /Luminosity", "1 g 0 0 5 10 re f", "[0 0 5 10]"), S, "bc default");
      Check_Pixel (S, 7, 5, 255, 255, 255, 0, "outside the group: BC black");
      Draw (Masked ("/S /Luminosity /BC [1]", "1 g 0 0 5 10 re f", "[0 0 5 10]"), S, "bc white");
      Check_Pixel (S, 7, 5, 255, 0, 0, 0, "outside the group: BC white");
      Draw (Masked ("/S /Alpha", "/H gs 0 g 0 0 10 10 re f"), S, "alpha mask");
      Check_Pixel (S, 5, 5, 255, 128, 128, 1, "alpha mask 0.5");
      Draw (Masked ("/S /Luminosity", Halves, Content => "q /SM gs Q 1 0 0 rg 0 0 10 10 re f"), S, "restore");
      Check_Pixel (S, 7, 5, 255, 0, 0, 0, "Q restores the mask");
      Draw (Masked ("/S /Luminosity", Halves, Content => "/SM gs /None gs 1 0 0 rg 0 0 10 10 re f"), S, "none");
      Check_Pixel (S, 7, 5, 255, 0, 0, 0, "SMask None");
      Expect_Failure (Masked ("/S /Bogus", Halves), Invalid_Document, Diagnostics.Resource_Invalid,
                      "mask subtype");
      Expect_Failure (Masked ("/S /Luminosity /BC [1 1 1]", Halves), Invalid_Document,
                      Diagnostics.Resource_Invalid, "BC component count");
   end;
end Blend_And_Groups;
