with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Strings.Unbounded;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Deflate_Output;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Redaction_Log;
with Pdflib.Internal.Resolver;

package body Pdflib.Page_Copies.Redactions is

   use Ada.Strings.Unbounded;
   use type Internal.Objects.Object_Kind;
   use type Internal.Objects.Object_Number;
   use type Internal.Byte_Array_Access;

   package Objects renames Internal.Objects;
   package Log renames Internal.Redaction_Log;

   --  One operator rewritten: the bytes [First, Last) of a stream's decoded data become Text.
   type Edit is record
      First, Last : Natural := 0;
      Text        : Unbounded_String;
   end record;

   function Before (Left, Right : Edit) return Boolean is (Left.First < Right.First);

   package Edit_Vectors is new Ada.Containers.Vectors (Positive, Edit);
   package Edit_Sorting is new Edit_Vectors.Generic_Sorting (Before);
   package Edit_Maps is new Ada.Containers.Ordered_Maps (Natural, Edit_Vectors.Vector, "=" => Edit_Vectors."=");

   package Box_Vectors is new Ada.Containers.Vectors (Positive, Geometry.Rectangle, Geometry."=");

   package Natural_Sets is new Ada.Containers.Ordered_Sets (Natural);

   --  Where a stream draws an XObject name, and which of those drawings a redaction took away,
   --  each by its operator's offset.
   type Tally is record
      Uses, Gone : Natural_Sets.Set;
   end record;

   --  Whether nothing draws the name any more.
   function All_Gone (Item : Tally) return Boolean is (Item.Uses.Is_Subset (Item.Gone));
   package Tally_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Tally);

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number);

   function Meets (Left, Right : Geometry.Rectangle) return Boolean is
     (Left.Lower_Left.X <= Right.Upper_Right.X and then Right.Lower_Left.X <= Left.Upper_Right.X
      and then Left.Lower_Left.Y <= Right.Upper_Right.Y and then Right.Lower_Left.Y <= Left.Upper_Right.Y);

   function Meets_Any (Box : Geometry.Rectangle; Boxes : Box_Vectors.Vector) return Boolean is
     (for some B of Boxes => Meets (Box, B));

   function Inside_Any (P : Geometry.Point; Boxes : Box_Vectors.Vector) return Boolean is
     (for some B of Boxes => P.X >= B.Lower_Left.X and then P.X <= B.Upper_Right.X
                            and then P.Y >= B.Lower_Left.Y and then P.Y <= B.Upper_Right.Y);

   function Good (Box : Geometry.Rectangle) return Boolean is
     (Box.Lower_Left.X'Valid and then Box.Lower_Left.Y'Valid and then Box.Upper_Right.X'Valid
      and then Box.Upper_Right.Y'Valid and then abs Box.Lower_Left.X < 1.0E9 and then abs Box.Lower_Left.Y < 1.0E9
      and then abs Box.Upper_Right.X < 1.0E9 and then abs Box.Upper_Right.Y < 1.0E9
      and then Box.Lower_Left.X < Box.Upper_Right.X and then Box.Lower_Left.Y < Box.Upper_Right.Y);

   --  The inverse of M; the identity when M is singular.
   function Inverse (M : Geometry.Matrix) return Geometry.Matrix is
      Det : constant Long_Float := M.A * M.D - M.B * M.C;
   begin
      if abs Det < 1.0E-12 then
         return Geometry.Identity;
      end if;
      return (A => M.D / Det, B => -M.B / Det, C => -M.C / Det, D => M.A / Det,
              E => (M.C * M.F - M.D * M.E) / Det, F => (M.B * M.E - M.A * M.F) / Det);
   end Inverse;

   --  A number as content stream text, to four decimals.
   function Real_Image (Value : Long_Float) return String is
      Scaled : constant Long_Long_Integer := Long_Long_Integer (Long_Float'Rounding (abs Value * 10_000.0));
      Whole  : constant String := Long_Long_Integer'Image (Scaled / 10_000);
      Part   : String := Long_Long_Integer'Image (10_000 + Scaled mod 10_000);
      Last   : Natural := Part'Last;
   begin
      while Last > Part'First + 1 and then Part (Last) = '0' loop
         Last := Last - 1;
      end loop;
      Part (Part'First + 1) := '.';
      return (if Value < 0.0 and then Scaled /= 0 then "-" else "") & Whole (Whole'First + 1 .. Whole'Last)
        & (if Last > Part'First + 1 then Part (Part'First + 1 .. Last) else "");
   end Real_Image;

   --  Bytes as a hexadecimal string.
   function Hex (Bytes : Byte_Array) return String is
      Digits_Of : constant String := "0123456789ABCDEF";
      Text      : String (1 .. 2 * Bytes'Length + 2);
   begin
      Text (1) := '<';
      for K in Bytes'Range loop
         Text (2 * (K - Bytes'First) + 2) := Digits_Of (Natural (Bytes (K)) / 16 + 1);
         Text (2 * (K - Bytes'First) + 3) := Digits_Of (Natural (Bytes (K)) mod 16 + 1);
      end loop;
      Text (Text'Last) := '>';
      return Text;
   end Hex;

   function To_Bytes (Text : String) return Byte_Array is
     (Byte_Array'[for C of Text => Byte (Character'Pos (C))]);

   --  The text that replaces a text-showing operator so that the glyphs Gone show nothing, each
   --  leaving its displacement as a TJ adjustment: the operator's bytes are Data.
   function Rewritten_Show
     (Data : Byte_Array; Gone : Log.Hit_Vectors.Vector; Op : in out Internal.Budgets.Operation;
      Result : out Status) return String is separate;

   --  The image of Hit with its pixels inside Boxes black, written as new objects in Replacing;
   --  Number is the image's, Done False when it cannot be decoded or is a stencil.
   procedure Redact_Image
     (Walk      : in out Internal.Resolver.Traversal;
      Hit       : Log.Hit;
      Resources : Objects.Object;
      Boxes     : Box_Vectors.Vector;
      Next_New  : in out Objects.Object_Number;
      Replacing : in out Replacement_Maps.Map;
      Number    : out Objects.Object_Number;
      Done      : out Boolean;
      Result    : out Status) is separate;

   procedure Write
     (Doc     : Documents.Document;
      Areas   : Area_Vectors.Vector;
      Emit    : not null access procedure (Data : Byte_Array);
      Result  : out Status;
      Removed : out Report;
      Cancel  : Cancellation.Token_Access := null;
      Protect : access constant Security.Protection := null) is separate;

end Pdflib.Page_Copies.Redactions;
