with Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Internal.Appearance_Text;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Font_Substitutes;
with Pdflib.Internal.Fonts;
with Pdflib.Internal.Text_Strings;

package body Pdflib.Internal.Appearances is

   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Objects.Object_Kind;
   package Texts renames Pdflib.Internal.Appearance_Text;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   --  Raised by the readers below; handled in Synthesize alone.
   Malformed_Entry : exception;
   Oversized_Entry : exception;
   Resolve_Failed  : exception;
   Unavailable_Entry : exception;

   Kappa : constant := 0.552_284_749_8;   --  Bezier control distance of a quarter circle

   --  Ancestors searched for inherited field entries.
   Field_Depth : constant := 32;

   type Point is record
      X, Y : Long_Float;
   end record;

   function "+" (A, B : Point) return Point is ((A.X + B.X, A.Y + B.Y));
   function "-" (A, B : Point) return Point is ((A.X - B.X, A.Y - B.Y));
   function "*" (K : Long_Float; A : Point) return Point is ((K * A.X, K * A.Y));

   function Norm (A : Point) return Long_Float is (Math.Sqrt (A.X * A.X + A.Y * A.Y));

   --  A number with four decimals; Value is bounded by the caller's magnitude.
   function Image (Value : Long_Float) return String is
      Scaled   : constant Long_Long_Integer := Long_Long_Integer (Long_Float'Rounding (Value * 10_000.0));
      Whole    : constant String := Long_Long_Integer'Image (abs Scaled / 10_000);
      Fraction : constant String := Long_Long_Integer'Image (abs Scaled mod 10_000 + 10_000);
   begin
      return (if Scaled < 0 then "-" else "") & Whole (Whole'First + 1 .. Whole'Last) & "."
        & Fraction (Fraction'First + 2 .. Fraction'Last);
   end Image;

   function Image (P : Point) return String is (Image (P.X) & " " & Image (P.Y));

   procedure Synthesize
     (Walk            : in out Resolver.Traversal;
      Dict            : Objects.Object;
      Annotation_Kind : String;
      Catalog         : Objects.Object;
      Max_Points      : Natural;
      Max_Magnitude   : Long_Float;
      Content         : out Unbounded_String;
      Resources       : out Objects.Object;
      Kind            : out Outcome;
      Result          : out Status) is separate;

end Pdflib.Internal.Appearances;
