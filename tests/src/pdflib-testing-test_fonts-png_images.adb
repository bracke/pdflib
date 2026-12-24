separate (Pdflib.Testing.Test_Fonts)
procedure PNG_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   package TS renames Pdflib.Internal.Test_Support;
   package Images renames Pdflib.Internal.Images;

   use type Images.Image_Access;
   use type Pdflib.Internal.Byte_Array_Access;
   use type FB.Sample_Array;

   function U16 (V : Natural) return String is [Character'Val (V / 256 mod 256), Character'Val (V mod 256)];
   function U32 (V : Natural) return String is (U16 (V / 65_536) & U16 (V mod 65_536));

   function Decode (File : String; Profile : Limits.Limit_Profile := Limits.Default_Profile;
                    Image : out Images.Image_Access) return Status
   is
      Env      : TS.Environment;
      Result   : Status;
      Reserved : Byte_Count;
   begin
      TS.Start (Env, Profile);
      Pdflib.Internal.PNG.Decode (Env.Op, TS.To_Bytes (File), Image, Reserved, Result);
      Assert ((Result = Success) = (Image /= null), "an image only on success");
      Env.Op.Release_Work (Reserved);
      return Result;
   end Decode;

   --  4 x 3 samples of 0 .. Max, one channel.
   function Ramp (Channels, Max : Natural) return FB.Sample_Array is
     [for I in 1 .. 12 * Channels => ((I - 1) * 5 + (I - 1) / 4) mod (Max + 1)];

   --  Decodes File and compares it with the expected 8-bit RGB and alpha.
   procedure Expect (Label, File : String; RGB : FB.Sample_Array; Alpha : FB.Sample_Array := []) is
      Image  : Images.Image_Access;
      Result : constant Status := Decode (File, Image => Image);
   begin
      Assert (Result = Success, Label & ": " & Result'Image);
      Assert (Image.Width = 4 and then Image.Height = 3 and then not Image.Stencil, Label & ": size");
      for I in RGB'Range loop
         Assert (Natural (Image.Colour (I)) = RGB (I), Label & ": colour byte" & I'Image & " is"
                 & Image.Colour (I)'Image & ", not" & RGB (I)'Image);
      end loop;
      Assert ((Alpha'Length > 0) = (Image.Alpha /= null), Label & ": alpha plane");
      for I in Alpha'Range loop
         Assert (Natural (Image.Alpha (I)) = Alpha (I), Label & ": alpha" & I'Image);
      end loop;
      Images.Free (Image);
   end Expect;

   function Grey (Samples : FB.Sample_Array; Max : Natural) return FB.Sample_Array is
     [for I in 1 .. 3 * Samples'Length => Samples ((I - 1) / 3 + 1) * 255 / Max];

   Image : Images.Image_Access;
   Good  : constant String := FB.PNG (4, 3, 2, 8, Ramp (3, 255));
begin
   for Depth of FB.Sample_Array'[1, 2, 4, 8, 16] loop
      for Interlaced in Boolean loop
         for Filter in 0 .. 5 loop
            declare
               Max  : constant Natural := 2 ** Depth - 1;
               Raw  : constant FB.Sample_Array := Ramp (1, Max);
               Want : constant FB.Sample_Array :=
                 (if Depth = 16 then [for I in 1 .. 36 => Raw ((I - 1) / 3 + 1) / 256] else Grey (Raw, Max));
            begin
               Expect ("grey" & Depth'Image & Interlaced'Image & Filter'Image,
                       FB.PNG (4, 3, 0, Depth, Raw, Interlaced => Interlaced, Filter => Filter), Want);
            end;
         end loop;
      end loop;
   end loop;
   Expect ("grey key", FB.PNG (4, 3, 0, 4, Ramp (1, 15), Transparency => U16 (7)), Grey (Ramp (1, 15), 15),
           [for I in 1 .. 12 => (if Ramp (1, 15) (I) = 7 then 0 else 255)]);
   Expect ("RGB", Good, Ramp (3, 255));
   Expect ("RGB 16", FB.PNG (4, 3, 2, 16, Ramp (3, 65_535), Interlaced => True, Filter => 5),
           [for V of Ramp (3, 65_535) => V / 256]);
   declare
      Raw : constant FB.Sample_Array := Ramp (3, 255);
      Key : constant String := U16 (Raw (4)) & U16 (Raw (5)) & U16 (Raw (6));
   begin
      Expect ("RGB key", FB.PNG (4, 3, 2, 8, Raw, Transparency => Key), Raw,
              [for I in 1 .. 12 => (if Raw (3 * I - 2 .. 3 * I) = Raw (4 .. 6) then 0 else 255)]);
   end;
   for Depth of FB.Sample_Array'[1, 2, 4, 8] loop
      declare
         Entries : constant Natural := 2 ** Depth;
         Palette : constant String := [for I in 1 .. 3 * Entries => Character'Val ((I * 37) mod 256)];
         Alpha   : constant String := [for I in 1 .. Entries / 2 + 1 => Character'Val ((I * 91) mod 256)];
         Raw     : constant FB.Sample_Array := Ramp (1, Entries - 1);
      begin
         Expect ("palette" & Depth'Image,
                 FB.PNG (4, 3, 3, Depth, Raw, Palette => Palette, Transparency => Alpha, Interlaced => True,
                         Filter => 5),
                 [for I in 1 .. 36 => Character'Pos (Palette (3 * Raw ((I - 1) / 3 + 1) + (I - 1) mod 3 + 1))],
                 [for I in 1 .. 12 => (if Raw (I) < Alpha'Length then Character'Pos (Alpha (Raw (I) + 1))
                                       else 255)]);
      end;
   end loop;
   Expect ("grey alpha", FB.PNG (4, 3, 4, 8, Ramp (2, 255), Filter => 5),
           [for I in 1 .. 36 => Ramp (2, 255) (2 * ((I - 1) / 3) + 1)],
           [for I in 1 .. 12 => Ramp (2, 255) (2 * I)]);
   Expect ("RGBA 16", FB.PNG (4, 3, 6, 16, Ramp (4, 65_535), Interlaced => True, Filter => 4),
           [for I in 1 .. 36 => Ramp (4, 65_535) (4 * ((I - 1) / 3) + (I - 1) mod 3 + 1) / 256],
           [for I in 1 .. 12 => Ramp (4, 65_535) (4 * I) / 256]);
   Expect ("ancillary chunks skipped", FB.PNG (4, 3, 2, 8, Ramp (3, 255), Extra => FB.PNG_Chunk ("gAMA",
           U32 (45_455)) & FB.PNG_Chunk ("tEXt", "Comment" & Character'Val (0) & "x")), Ramp (3, 255));

   --  Malformed files: each is Invalid_Document, with no image.
   declare
      type Case_Entry is record
         Label : Unbounded_String;
         File  : Unbounded_String;
      end record;
      Sig  : constant String := Good (1 .. 8);
      IHDR : constant String := Good (9 .. 33);
      Rest : constant String := Good (34 .. Good'Last);
      Bad_CRC : String := Good;
      Cases : constant array (Positive range <>) of Case_Entry :=
        [(+"empty", +""),
         (+"signature", +("x" & Good (2 .. Good'Last))),
         (+"no IEND", +Good (1 .. Good'Last - 12)),
         (+"cut chunk", +Good (1 .. Good'Last - 20)),
         (+"no IHDR first", +(Sig & Rest)),
         (+"two IHDR", +(Sig & IHDR & IHDR & Rest)),
         (+"unknown critical chunk", +(Sig & IHDR & FB.PNG_Chunk ("ABCD", "") & Rest)),
         (+"no IDAT", +(Sig & IHDR & FB.PNG_Chunk ("IEND", ""))),
         (+"zero width", +FB.PNG (0, 3, 2, 8, [])),
         (+"depth 3", +FB.PNG (4, 3, 0, 3, Ramp (1, 7))),
         (+"RGB depth 4", +FB.PNG (4, 3, 2, 4, Ramp (3, 15))),
         (+"palette missing", +FB.PNG (4, 3, 3, 2, Ramp (1, 3))),
         (+"palette index", +FB.PNG (4, 3, 3, 2, Ramp (1, 3), Palette => "abcdef")),
         (+"palette on grey", +FB.PNG (4, 3, 0, 8, Ramp (1, 255), Palette => "abc")),
         (+"tRNS on RGBA", +FB.PNG (4, 3, 6, 8, Ramp (4, 255), Transparency => "ab")),
         (+"filter 6", +FB.PNG (4, 3, 2, 8, Ramp (3, 255), Filter => 6)),
         (+"short data", +(Sig & FB.PNG_Chunk ("IHDR", U32 (4) & U32 (4) & [Character'Val (8), Character'Val (2),
                                                 Character'Val (0), Character'Val (0), Character'Val (0)])
                           & Good (34 .. Good'Last)))];
   begin
      Bad_CRC (Bad_CRC'Last - 20) := Character'Val ((Character'Pos (Bad_CRC (Bad_CRC'Last - 20)) + 1) mod 256);
      Assert (Decode (Bad_CRC, Image => Image) = Invalid_Document, "a wrong CRC");
      for C of Cases loop
         Assert (Decode (To_String (C.File), Image => Image) = Invalid_Document,
                 To_String (C.Label) & " is malformed");
      end loop;
   end;
   declare
      Small : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Small.Image_Width := 3;
      Assert (Decode (Good, Small, Image) = Resource_Limit_Exceeded, "Image_Width");
      Small := Limits.Default_Profile;
      Small.Image_Decoded_Bytes := 47;
      Assert (Decode (Good, Small, Image) = Resource_Limit_Exceeded, "Image_Decoded_Bytes");
   end;
end PNG_Images;
