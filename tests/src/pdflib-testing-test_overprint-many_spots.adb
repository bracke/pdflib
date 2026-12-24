with Ada.Strings.Fixed;

separate (Pdflib.Testing.Test_Overprint)
procedure Many_Spots (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);

   function Image (K : Positive) return String is
     (Ada.Strings.Fixed.Trim (K'Image, Ada.Strings.Left));

   --  Colour spaces S1 .. S33, spot colorants N1 .. N33 shown as yellow, and content painting a pixel in each.
   Names : Unbounded_String;
   Paint : Unbounded_String;

   --  A page whose spots each paint a pixel of the top row, then Content.
   function Page (Content : String; Image_Spot : Boolean := False) return Byte_Array is
     (File (To_String (Paint) & Content,
            States & " /ColorSpace <<" & To_String (Names) & " >>"
            & (if Image_Spot then " /XObject << /Im 6 0 R >>" else ""),
            [Two_Tints,
             Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /S33",
                  [1 => Character'Val (153)])]));
begin
   for K in 1 .. 33 loop
      Append (Names, " /S" & Image (K) & " [/Separation /N" & Image (K)
              & " /DeviceCMYK << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [0 0 1 0] /N 1 >>]");
      Append (Paint, "/S" & Image (K) & " cs 1 scn" & Natural'Image ((K - 1) mod 10) & " 9 1 1 re f ");
   end loop;
   --  Spots on every pass keep the cyan under them; the 32nd has the last plate (pass 12).
   Expect (Page (Cyan_Backdrop & "/O1 gs /S1 cs 0.6 scn 0 0 10 9 re f"), 153, 255, 102, "first spot: a plate");
   Expect (Page (Cyan_Backdrop & "/O1 gs /S20 cs 0.6 scn 0 0 10 9 re f"), 153, 255, 102, "20th spot: a plate");
   Expect (Page (Cyan_Backdrop & "/O1 gs /S32 cs 0.6 scn 0 0 10 9 re f"), 153, 255, 102, "32nd spot: a plate");
   --  Process paint keeps all 32 plates; where the spots overlap, all of them show.
   Expect (Page (Cyan_Backdrop & "/S32 cs 1 scn 0 0 1 10 re f /O1 gs 0 0.5 0 0 k 0 0 10 10 re f"), 255, 128, 0,
           "magenta over the 32nd spot", X => 0, Y => 5);
   --  The 33rd shows through its alternate as a process colour, erasing the cyan; so does an image in it.
   Expect (Page (Cyan_Backdrop & "/O1 gs /S33 cs 0.6 scn 0 0 10 9 re f"), 255, 255, 102, "33rd spot: no plate");
   Expect (Page (Cyan_Backdrop & "/O1 gs q 10 0 0 9 0 0 cm /Im Do Q", Image_Spot => True), 255, 255, 102,
           "33rd spot image: no plate");
   Assert (Run (Page (Cyan_Backdrop & "/O1 gs /S33 cs 0.6 scn 0 0 10 9 re f")).Messages.Flags
             (Diagnostics.Approximate_Colour), "33rd spot: Approximate_Colour");
end Many_Spots;
