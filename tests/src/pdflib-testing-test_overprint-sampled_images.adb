with Jpeglib.Encoding;
with Jpeglib.Errors;
with Jpeglib.Images;
with Jpeglib.Results;
with Jpeglib.Streams;

separate (Pdflib.Testing.Test_Overprint)
procedure Sampled_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);

   type Natural_List is array (Positive range <>) of Natural;

   function Chars (Values : Natural_List) return String is
     ([for K in Values'Range => Character'Val (Values (K))]);

   --  A Width x 1 image XObject in Space with samples Values and further dictionary Entries.
   function Image (Space : String; Values : Natural_List; Entries : String := ""; Width : Positive := 1)
     return Extra is
     (Str ("/Type /XObject /Subtype /Image /Width" & Width'Image & " /Height 1 /BitsPerComponent 8 /ColorSpace "
           & Space & Entries, Chars (Values)));

   --  A page drawing image Im (object 6) with Content; More are objects 7 and on.
   function With_Image (Content : String; Im : Extra; More : Extra_List := []) return Byte_Array is
     (File (Content, States & " " & Spaces & " /XObject << /Im 6 0 R >>", Extra_List'[Two_Tints, Im] & More));

   Draw : constant String := "q 10 0 0 10 0 0 cm /Im Do Q ";

   --  Magenta 0.2 in nonzero mode over the lower half (pixel rows 5 .. 9): it keeps cyan, yellow and black.
   Over_Magenta : constant String := "/O1 gs 0 0.2 0 0 k 0 0 10 5 re f";

   --  CMYK 0 0.5 0 0.5 (8-bit samples).
   Dark_Magenta : constant Extra := Image ("/DeviceCMYK", [0, 128, 0, 128]);

   --  An 8 x 8 DeviceCMYK JPEG of one colour: the samples Values (stored inverted, as Adobe writes them).
   function Inverted_JPEG (Values : Natural_List) return String is
      Size    : constant := 8;
      Input   : aliased Jpeglib.Streams.Byte_Array := [1 .. Size * Size * 4 => 0];
      Storage : aliased Jpeglib.Streams.Byte_Array := [1 .. 16_384 => 0];
      Target  : aliased Jpeglib.Streams.Fixed_Buffer_Destination;
      Coder   : Jpeglib.Encoding.Encoder;
      Outcome : Jpeglib.Results.Result;
   begin
      for P in 0 .. Size * Size - 1 loop
         for K in 1 .. 4 loop
            Input (1 + P * 4 + K - 1) := Jpeglib.Byte (255 - Values (K));
         end loop;
      end loop;
      Jpeglib.Streams.Open (Target, Storage'Unchecked_Access);
      Jpeglib.Encoding.Initialize
        (Coder, Target'Access, (Quality => 100, Subsampling => Jpeglib.Encoding.Subsampling_444, others => <>));
      Outcome := Jpeglib.Encoding.Encode_Image
        (Coder, (Descriptor => (Width => Size, Height => Size, Format => Jpeglib.Images.CMYK_32,
                                Stride => Jpeglib.Row_Stride (Size * 4),
                                Accessible_Bytes => Jpeglib.Byte_Count (Size * Size * 4)),
                 Storage => Input'Unchecked_Access));
      Assert (Jpeglib.Results.Succeeded (Outcome),
              "jpeg encode: " & Jpeglib.Errors.Error_Code'Image (Outcome.First_Error.Code));
      declare
         Last : constant Natural := Natural (Jpeglib.Streams.Offset (Target));
         Text : String (1 .. Last);
      begin
         for K in 1 .. Last loop
            Text (K) := Character'Val (Natural (Storage (K)));
         end loop;
         return Text;
      end;
   end Inverted_JPEG;

   --  Two pages sharing image object 7: page 1 (object 3) only draws it, page 2 (object 4) also overprints.
   function Two_Pages return Byte_Array is
      W : Writer.Writer;
      Resources : constant String := "/Resources << " & States & " /XObject << /Im 7 0 R >> >>";
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] " & Resources & " /Contents 5 0 R >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] " & Resources & " /Contents 6 0 R >>");
      W.Stream (5, "", Draw);
      W.Stream (6, "", Draw & Over_Magenta);
      W.Stream (7, To_String (Dark_Magenta.Dict), To_String (Dark_Magenta.Data));
      W.Classic_Xref ("<< /Size 8 /Root 1 0 R >>");
      return W.Bytes;
   end Two_Pages;

   --  Renders page Page of the open document Doc; its pixel at (X, Y).
   function Page_Pixel (Doc : Documents.Document; Page : Positive; Y : Natural) return R.Pixel_Value is
      List     : DL.Display_List;
      S        : R.Surface;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      DL.Build (List, Doc, Page, Messages, Result);
      Assert (Result = Success, "build page" & Page'Image);
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Result = Success, "render page" & Page'Image);
      return R.Pixel (S, 5, Y);
   end Page_Pixel;
begin
   --  DeviceCMYK: the image's black stays on the K plate under a later nonzero-mode magenta, which
   --  keeps it (as RGB complements it was C, M and Y without black: 127 204 127).
   Expect (With_Image (Draw & Over_Magenta, Dark_Magenta), 127, 63, 127, "CMYK image", Y => 2);
   Expect (With_Image (Draw & Over_Magenta, Dark_Magenta), 127, 102, 127, "CMYK image: black kept", Y => 8);
   Expect (With_Image (Draw & Over_Magenta, Dark_Magenta), 255, 204, 255, "knockout when off", Y => 8,
           Simulate => False);
   --  Images ignore the nonzero overprint mode (8.6.7, Table 146): every process plate is painted,
   --  the spot plates kept.
   Expect (With_Image (Cyan_Backdrop & "/O1 gs " & Draw & Over_Magenta, Image ("/DeviceCMYK", [0, 128, 0, 0])),
           255, 127, 255, "CMYK image erases cyan in nonzero mode", Y => 2);
   Expect (With_Image (Gold_Backdrop & "/O1 gs " & Draw, Dark_Magenta), 127, 50, 47, "CMYK image over gold",
           Tolerance => 1);
   --  Decode inverts the samples; Indexed over DeviceCMYK puts its base values on the plates.
   Expect (With_Image (Draw & Over_Magenta, Image ("/DeviceCMYK", [255, 127, 255, 127], " /Decode [1 0 1 0 1 0 1 0]")),
           127, 102, 127, "Decode", Y => 8);
   Expect (With_Image (Draw & Over_Magenta, Image ("[/Indexed /DeviceCMYK 0 <00000080>]", [0])),
           127, 102, 127, "Indexed CMYK", Y => 8);
   --  Separation and DeviceN images paint their colorants' plates and keep the others.
   Expect (With_Image (Cyan_Backdrop & "/O1 gs " & Draw, Image ("/Gold", [153])), 153, 209, 102,
           "Separation image over cyan");
   Expect (With_Image (Cyan_Backdrop & Draw & "/O1 gs 0 0 0 0 k 0 0 1 1 re f", Image ("/Gold", [153])),
           255, 209, 102, "Separation image without overprint erases cyan");
   Expect (With_Image ("0.5 0 0 0.2 k 0 0 10 10 re f /O0 gs " & Draw, Image ("/DN", [102, 179])), 102, 95, 59,
           "DeviceN image over CMYK", Tolerance => 1);
   Expect (With_Image (Cyan_Backdrop & "/O1 gs " & Draw, Image ("/Al", [77])), 124, 124, 124,
           "/All image", Tolerance => 1);
   --  A soft mask: half the image over the cyan, then the magenta keeps the result's black.
   Expect (With_Image (Cyan_Backdrop & Draw & Over_Magenta, Image ("/DeviceCMYK", [0, 128, 0, 128], " /SMask 7 0 R"),
                       [Image ("/DeviceGray", [128])]),
           153, 153, 191, "soft-masked CMYK image", Y => 8, Tolerance => 1);
   --  Interpolation samples the tints bilinearly: where nothing overprints, as on the RGB path.
   declare
      Ramp : constant Extra := Image ("/DeviceCMYK", [0, 0, 0, 0, 0, 0, 0, 255], " /Interpolate true", Width => 2);
      On   : constant R.Pixel_Value := Run (With_Image (Draw & Over_Magenta, Ramp), X => 5, Y => 2).Pixel;
      Off  : constant R.Pixel_Value := Run (With_Image (Draw & Over_Magenta, Ramp), False, X => 5, Y => 2).Pixel;
   begin
      Assert (On.R in 1 .. 254 and then abs (Integer (On.R) - Integer (Off.R)) <= 1, "interpolated tints" & On.R'Image
              & Off.R'Image);
   end;
   --  A DCTDecode CMYK image stored inverted, with the Decode that says so.
   Expect (With_Image (Draw & Over_Magenta,
                       Str ("/Type /XObject /Subtype /Image /Width 8 /Height 8 /BitsPerComponent 8 /ColorSpace"
                            & " /DeviceCMYK /Decode [1 0 1 0 1 0 1 0] /Filter /DCTDecode",
                            Inverted_JPEG ([0, 128, 0, 128]))),
           127, 102, 127, "JPEG CMYK, inverted", Y => 8, Tolerance => 3);
   --  The image cache keeps the RGB-only decode of page 1 apart from the plate decode of page 2.
   declare
      Doc    : Documents.Document;
      Result : Status;
      Data   : constant Byte_Array := Two_Pages;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open two pages");
      Assert (Page_Pixel (Doc, 1, 8) = (127, 63, 127, 255), "page 1: the image alone");
      Assert (Page_Pixel (Doc, 2, 8) = (127, 102, 127, 255), "page 2: black kept");
      Assert (Page_Pixel (Doc, 1, 8) = (127, 63, 127, 255), "page 1 again");
   end;
   --  A page with CMYK and spot images but no overprint renders as without the simulation.
   declare
      Page : constant Byte_Array :=
        File (Gold_Backdrop & Draw & "q 5 0 0 5 0 0 cm /Im2 Do Q",
              States & " " & Spaces & " /XObject << /Im 6 0 R /Im2 7 0 R >>",
              [Two_Tints, Dark_Magenta, Image ("/Gold", [200])]);
   begin
      Assert (Run (Page).Bytes = Run (Page, Simulate => False).Bytes, "images without overprint: unchanged");
   end;
end Sampled_Images;
