--  @summary
--  ICC profiles built in memory for the tests.
--
--  @description
--  Small, well-defined profiles whose transforms have closed forms, so the
--  tests can state the exact connection-space colour of a value:
--
--  - RGB_Matrix: a display profile with the D50-adapted sRGB colorants
--    (rXYZ 0.4361 0.2225 0.0139, gXYZ 0.3851 0.7169 0.0971, bXYZ 0.1431
--    0.0606 0.7141) and the TRC Curve on every channel.
--  - Gray: kTRC Curve.
--  - CMYK_Lut16: an output profile, Lab connection space, A2B0 lut16 with a
--    2-point grid and identity tables: L* = 100 (1 - K), a* = b* = 0.
--  - CMYK_AtoB: version 4, XYZ connection space, A2B1 lutAtoB: A curves
--    (identity on C, M, Y; gamma 2 on K), a 2-point 16-bit grid giving
--    0.5 (1 - K') on each output, identity M curves, the matrix
--    diag (0.9642, 1, 0.8249), identity B curves: XYZ = D50 (1 - K ** 2).
--  - RGB_Lut8: Lab connection space, A2B0 lut8 with a 2-point grid:
--    L* = 100 R, a* = b* = 0.
--  - Gray_Intents: Lab connection space, one lut16 per rendering intent
--    tag, each a constant: A2B0 L* 25, A2B1 L* 50, A2B2 L* 75 (a* = b* = 0),
--    and the media white point White times D50.
--  - RGB_Output_Lut: an RGB output profile, Lab connection space, lut16
--    B2A tags with a 2-point grid: B2A0 a constant 0.25 on R, G and B; B2A1
--    R = G = B = the encoded L* (version 2: L* 100 is 0xFF00); media white
--    White times D50.
--  - CMYK_Press: an output profile, Lab connection space, version 2 lut16
--    A2B tags with a 2-point grid whose corners are a press-like Lab: paper
--    (95, 0, -2) plus, for each ink at 100 %, cyan (-40, -37, -48), magenta
--    (-47, 74, -1), yellow (-6, -5, 92) and black (-79, 0, 2), L* clamped to
--    [0, 100]; between corners the grid is multilinear in Lab. A2B1 is that;
--    A2B0 has L* 20 lower and A2B2 L* 40 lower (clamped).
--  - RGB_BtoA: version 4, XYZ connection space, B2A1 lutBtoA: identity B
--    curves, a 2-point 16-bit grid giving the encoded Y on R, G and B, and
--    identity A curves: device gray Y * 32768 / 65535.
package Pdflib.Testing.ICC_Builder is

   --  A tone curve.
   --  @enum Linear curv with no entries (identity).
   --  @enum Gamma_2 curv with one entry, gamma 2.
   --  @enum Quarter curv table [0, 0.25, 1].
   --  @enum Parametric para type 3: (X / 1.055 + 0.055 / 1.055) ** 2.4 above 0.04045, X / 12.92 below.
   type Curve_Kind is (Linear, Gamma_2, Quarter, Parametric);

   --  A defect.
   --  @enum Intact None.
   --  @enum Truncated The profile is cut in half.
   --  @enum Bad_Offset The last tag (a needed one) points past the end.
   --  @enum Device_Link The class is a device link.
   --  @enum Lab_Data The data colour space is Lab.
   --  @enum No_Signature The 'acsp' signature is missing.
   type Defect is (Intact, Truncated, Bad_Offset, Device_Link, Lab_Data, No_Signature);

   function RGB_Matrix (Curve : Curve_Kind := Linear; Fault : Defect := Intact; Version : Positive := 2)
                        return String;

   function Gray (Curve : Curve_Kind := Linear) return String;

   function CMYK_Lut16 return String;

   --  @param Grid Grid points per dimension (2 for the closed form).
   --  @param Claimed When nonzero, the grid size the tag declares (its data stays Grid's).
   function CMYK_AtoB (Grid : Positive := 2; Claimed : Natural := 0) return String;

   function RGB_Lut8 return String;

   --  @param Tags The tags present, as digits of A2B0, A2B1, A2B2 ("012": all three).
   --  @param White The media white point as a multiple of D50.
   function Gray_Intents (Tags : String := "012"; White : Long_Float := 0.8) return String;

   --  @param Tags The tags present, as digits of B2A0, B2A1 ("01": both).
   --  @param White The media white point as a multiple of D50.
   function RGB_Output_Lut (Tags : String := "01"; White : Long_Float := 0.8) return String;

   --  @param Tags The tags present, as digits of A2B0, A2B1, A2B2 ("1": A2B1 only).
   function CMYK_Press (Tags : String := "1") return String;

   function RGB_BtoA return String;

   --  Parameters of a parametric curve, in the order of ICC.1 Table 68 (g, a, b, c, d, e, f).
   type Parameter_List is array (Positive range <>) of Long_Float;

   --  A gray profile whose kTRC is a para curve of function type Kind (0 .. 4 are defined).
   --  @param Kind The function type written.
   --  @param Parameters Its parameters, written as given.
   function Gray_Parametric (Kind : Natural; Parameters : Parameter_List) return String;

   --  RGB_Matrix without its bTRC tag.
   function RGB_Without_Blue_TRC return String;

end Pdflib.Testing.ICC_Builder;
