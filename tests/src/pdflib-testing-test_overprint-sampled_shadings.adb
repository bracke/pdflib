separate (Pdflib.Testing.Test_Overprint)
procedure Sampled_Shadings (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);

   --  A constant function of one input to Values.
   function Constant_Function (Values : String) return String is
     ("<< /FunctionType 2 /Domain [0 1] /C0 [" & Values & "] /C1 [" & Values & "] /N 1 >>");

   --  Object 7: 0.6 at every point of [0 10] x [0 10], sampled.
   Two_Inputs : constant Extra :=
     Str ("/FunctionType 0 /Domain [0 10 0 10] /Range [0 1] /Size [2 2] /BitsPerSample 8",
          [1 .. 4 => Character'Val (153)]);

   --  The Separation Gold space, inline (a shading's /ColorSpace).
   Gold_Space : constant String := "[/Separation /Gold /DeviceCMYK " & Gold_Tint & "]";

   --  Shading resources: Ax (axial), Ra (radial), Fb (function-based, function 7) in gold 0.6, Me (a type 4 mesh,
   --  object 6) in gold 0.6, Dn (axial, DeviceN magenta 0.4 gold 0.7), Bg (axial over x 0 .. 5, not
   --  extended, Background gold 0.3), Ck (DeviceCMYK cyan 0.4); patterns P (Ax), Q (Dn), R (Bg), S (Ck).
   Ax : constant String :=
     "<< /ShadingType 2 /ColorSpace " & Gold_Space & " /Coords [0 0 10 0] /Function " & Constant_Function ("0.6")
     & " /Extend [true true] >>";
   Dn : constant String :=
     "<< /ShadingType 2 /ColorSpace [/DeviceN [/Magenta /Gold] /DeviceCMYK 5 0 R] /Coords [0 0 10 0] /Function "
     & Constant_Function ("0.4 0.7") & " /Extend [true true] >>";
   Bg : constant String :=
     "<< /ShadingType 2 /ColorSpace " & Gold_Space & " /Coords [0 0 5 0] /Function " & Constant_Function ("0.6")
     & " /Background [0.3] >>";
   Ck : constant String :=
     "<< /ShadingType 2 /ColorSpace /DeviceCMYK /Coords [0 0 10 0] /Function " & Constant_Function ("0.4 0 0 0")
     & " /Extend [true true] >>";
   Shading_Resources : constant String :=
     " /Shading << /Ax " & Ax
     & " /Ra << /ShadingType 3 /ColorSpace " & Gold_Space & " /Coords [5 5 0 5 5 20] /Function "
     & Constant_Function ("0.6") & " >>"
     & " /Fb << /ShadingType 1 /ColorSpace " & Gold_Space & " /Domain [0 10 0 10] /Function 7 0 R >>"
     & " /Me 6 0 R /Dn " & Dn & " /Ck " & Ck & " >>"
     & " /Pattern << /P << /PatternType 2 /Shading " & Ax & " >> /Q << /PatternType 2 /Shading " & Dn & " >>"
     & " /R << /PatternType 2 /Shading " & Bg & " >> /S << /PatternType 2 /Shading " & Ck & " >> >>";

   --  Two triangles over the page, every vertex gold 0.6 (153).
   function Mesh_Data return String is
      V : constant array (1 .. 6, 1 .. 2) of Natural := [[0, 0], [255, 0], [0, 255], [255, 0], [255, 255], [0, 255]];
      Text : String (1 .. 24);
   begin
      for K in V'Range (1) loop
         Text (4 * K - 3 .. 4 * K) :=
           [Character'Val (0), Character'Val (V (K, 1)), Character'Val (V (K, 2)), Character'Val (153)];
      end loop;
      return Text;
   end Mesh_Data;

   Mesh : constant Extra :=
     Str ("/ShadingType 4 /ColorSpace " & Gold_Space & " /BitsPerCoordinate 8 /BitsPerComponent 8 /BitsPerFlag 8"
          & " /Decode [0 10 0 10 0 1]", Mesh_Data);

   function Page (Content : String; Intents : String := ""; More : Extra_List := []) return Byte_Array is
     (File (Content, States & " " & Spaces & Shading_Resources, Extra_List'[Two_Tints, Mesh, Two_Inputs] & More,
            Intents => Intents));
begin
   --  sh: the gold on its plate, the cyan kept (as the alternate's process colour the cyan was erased: 255 209 102).
   Expect (Page (Cyan_Backdrop & "/O1 gs /Ax sh"), 153, 209, 102, "axial gold over cyan");
   Expect (Page (Cyan_Backdrop & "/O1 gs /Ra sh"), 153, 209, 102, "radial gold over cyan");
   Expect (Page (Cyan_Backdrop & "/O1 gs /Fb sh"), 153, 209, 102, "function-based gold over cyan");
   Expect (Page (Cyan_Backdrop & "/O1 gs /Me sh"), 153, 209, 102, "mesh gold over cyan");
   Expect (Page (Cyan_Backdrop & "/Ax sh /O1 gs 0 0 0 0 k 0 0 1 1 re f"), 255, 209, 102,
           "axial gold without overprint erases cyan");
   --  Shading patterns, filled and stroked; DeviceN; the Background where the shading is not defined.
   Expect (Page (Cyan_Backdrop & "/O1 gs /Pattern cs /P scn 0 0 10 10 re f"), 153, 209, 102, "pattern fill");
   Expect (Page (Cyan_Backdrop & "/O1 gs /Pattern CS /P SCN 10 w 0 5 m 10 5 l S"), 153, 209, 102, "pattern stroke");
   Expect (Page ("0.5 0 0 0.2 k 0 0 10 10 re f /O0 gs /Pattern cs /Q scn 0 0 10 10 re f"), 102, 95, 59,
           "DeviceN pattern over CMYK", Tolerance => 1);
   Expect (Page (Cyan_Backdrop & "/O1 gs /Pattern cs /R scn 0 0 10 10 re f"), 153, 233, 178, "Background",
           X => 8, Tolerance => 1);
   Expect (Page (Cyan_Backdrop & "/O1 gs /Pattern cs /R scn 0 0 10 10 re f"), 153, 209, 102, "inside the axis",
           X => 2);
   --  DeviceCMYK under an output intent: its tints on the process plates, as a CMYK fill shows them.
   declare
      Intent : constant String := "[<< /Type /OutputIntent /S /GTS_PDFX /OutputConditionIdentifier (T)"
        & " /DestOutputProfile 8 0 R >>]";
      Press  : constant Extra_List := [Str ("/N 4", IB.CMYK_Press ("1"))];
      Shaded : constant R.Pixel_Value :=
        Run (Page ("/O1 gs /Ck sh 0 0 0 0 k 0 0 1 1 re f", Intent, Press), X => 5).Pixel;
      Filled : constant R.Pixel_Value :=
        Run (Page ("/O1 gs 0.4 0 0 0 k 0 0 10 10 re f 0 0 0 0 k 0 0 1 1 re f", Intent, Press), X => 5).Pixel;
   begin
      Assert (abs (Integer (Shaded.R) - Integer (Filled.R)) <= 1 and then abs (Integer (Shaded.G) - Integer (Filled.G))
              <= 1 and then abs (Integer (Shaded.B) - Integer (Filled.B)) <= 1, "CMYK shading under an output intent:"
              & Shaded.R'Image & Shaded.G'Image & Shaded.B'Image & " /" & Filled.R'Image & Filled.G'Image
              & Filled.B'Image);
   end;
   --  Without overprint, spot shadings render as without the simulation.
   Assert (Run (Page (Cyan_Backdrop & "/Ax sh /Pattern cs /Q scn 0 0 5 5 re f")).Bytes
           = Run (Page (Cyan_Backdrop & "/Ax sh /Pattern cs /Q scn 0 0 5 5 re f"), Simulate => False).Bytes,
           "shadings without overprint: unchanged");
end Sampled_Shadings;
