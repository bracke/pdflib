with Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Optional_Content_States;

package body Pdflib.Text is

   package DD renames Pdflib.Internal.Display_Data;
   package Diag renames Pdflib.Diagnostics;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   use type Ada.Containers.Count_Type;
   use type DD.Text_Source;

   Replacement : constant Natural := 16#FFFD#;
   Space       : constant Natural := 16#20#;
   Line_Feed   : constant Natural := 16#0A#;

   --  Accounted bytes of the stored result.
   Character_Bytes : constant := 12;
   Cluster_Bytes   : constant := 256;
   Line_Bytes      : constant := 64;
   Item_Bytes      : constant := 256;

   --  Heuristic thresholds, in ems of the larger of two glyphs' sizes.
   Space_Gap      : constant := 0.15;   --  a gap wider than this is a space
   Segment_Gap    : constant := 1.5;    --  a gap wider than this splits a line
   Baseline_Slack : constant := 0.4;    --  baselines closer than this share a line
   Line_Break_Shift : constant := 0.5;  --  source order: a baseline moved further starts a line
   Block_Distance : constant := 2.0;    --  segments within this stack into one block
   --  Writing directions within this many degrees form one group (lines of a
   --  slightly skewed scan, each with its own angle, are read together).
   Direction_Tolerance : constant := 3;

   overriding procedure Finalize (Item : in out Extracted_Text) is
   begin
      Clear (Item);
   end Finalize;

   procedure Clear (Item : in out Extracted_Text) is
   begin
      Item.Characters.Clear;
      Item.Owners.Clear;
      Item.Inserted.Clear;
      Item.Clusters.Clear;
      Item.Lines.Clear;
      Item.Words.Clear;
      Item.Complete := True;
      Item.Pool.Release_All;
   end Clear;

   function Text (Item : Extracted_Text) return Wide_Wide_String is
      Result : Wide_Wide_String (1 .. Natural (Item.Characters.Length));
   begin
      for K in Result'Range loop
         Result (K) := Item.Characters (K);
      end loop;
      return Result;
   end Text;

   function UTF_8 (Item : Extracted_Text) return Ada.Strings.UTF_Encoding.UTF_8_String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Text (Item)));

   function Length (Item : Extracted_Text) return Natural is (Natural (Item.Characters.Length));

   function Cluster_Of (Item : Extracted_Text; Index : Positive) return Natural is (Item.Owners (Index));

   function Is_Inserted (Item : Extracted_Text; Index : Positive) return Boolean is (Item.Inserted (Index) = 1);

   function Cluster_Count (Item : Extracted_Text) return Natural is (Natural (Item.Clusters.Length));

   function Cluster (Item : Extracted_Text; Index : Positive) return Text_Cluster is (Item.Clusters (Index));

   function Line_Count (Item : Extracted_Text) return Natural is (Natural (Item.Lines.Length));

   function Line (Item : Extracted_Text; Index : Positive) return Text_Line is (Item.Lines (Index));

   function Word_Count (Item : Extracted_Text) return Natural is (Natural (Item.Words.Length));

   function Word (Item : Extracted_Text; Index : Positive) return Text_Word is (Item.Words (Index));

   function Is_Complete (Item : Extracted_Text) return Boolean is (Item.Complete);

   ---------------------------------------------------------------------------
   --  Geometry

   function Apply (M : Geometry.Matrix; X, Y : Long_Float) return Geometry.Point is
     ((M.A * X + M.C * Y + M.E, M.B * X + M.D * Y + M.F));

   function Dot (P, Q : Geometry.Point) return Long_Float is (P.X * Q.X + P.Y * Q.Y);

   function Box_Of (C : DD.Cluster) return Quad is
     [Apply (C.Placement, 0.0, C.Descent), Apply (C.Placement, C.Width, C.Descent),
      Apply (C.Placement, C.Width, C.Ascent), Apply (C.Placement, 0.0, C.Ascent)];

   function Bounds_Of (Q : Quad) return Geometry.Rectangle is
     (((Long_Float'Min (Long_Float'Min (Q (1).X, Q (2).X), Long_Float'Min (Q (3).X, Q (4).X)),
        Long_Float'Min (Long_Float'Min (Q (1).Y, Q (2).Y), Long_Float'Min (Q (3).Y, Q (4).Y))),
       (Long_Float'Max (Long_Float'Max (Q (1).X, Q (2).X), Long_Float'Max (Q (3).X, Q (4).X)),
        Long_Float'Max (Long_Float'Max (Q (1).Y, Q (2).Y), Long_Float'Max (Q (3).Y, Q (4).Y)))));

   function Union (A, B : Geometry.Rectangle) return Geometry.Rectangle is
     (((Long_Float'Min (A.Lower_Left.X, B.Lower_Left.X), Long_Float'Min (A.Lower_Left.Y, B.Lower_Left.Y)),
       (Long_Float'Max (A.Upper_Right.X, B.Upper_Right.X), Long_Float'Max (A.Upper_Right.Y, B.Upper_Right.Y))));

   --  Whether a convex quad and an axis-aligned rectangle share a point
   --  (separating axes: the rectangle's two and the quad's edge normals).
   function Intersects (Q : Quad; R : Geometry.Rectangle) return Boolean is
      Corners : constant Quad :=
        [R.Lower_Left, (R.Upper_Right.X, R.Lower_Left.Y), R.Upper_Right, (R.Lower_Left.X, R.Upper_Right.Y)];

      function Separated (Axis : Geometry.Point) return Boolean is
         Q_Low, R_Low   : Long_Float := Long_Float'Last;
         Q_High, R_High : Long_Float := Long_Float'First;
      begin
         if Axis.X = 0.0 and then Axis.Y = 0.0 then
            return False;
         end if;
         for K in Quad'Range loop
            Q_Low := Long_Float'Min (Q_Low, Dot (Q (K), Axis));
            Q_High := Long_Float'Max (Q_High, Dot (Q (K), Axis));
            R_Low := Long_Float'Min (R_Low, Dot (Corners (K), Axis));
            R_High := Long_Float'Max (R_High, Dot (Corners (K), Axis));
         end loop;
         return Q_High < R_Low or else R_High < Q_Low;
      end Separated;
   begin
      if Separated ((1.0, 0.0)) or else Separated ((0.0, 1.0)) then
         return False;
      end if;
      for K in Quad'Range loop
         declare
            Next : constant Geometry.Point := Q (K mod 4 + 1);
         begin
            if Separated ((-(Next.Y - Q (K).Y), Next.X - Q (K).X)) then
               return False;
            end if;
         end;
      end loop;
      return True;
   end Intersects;

   function Center_In (Q : Quad; R : Geometry.Rectangle) return Boolean is
      X : constant Long_Float := (Q (1).X + Q (2).X + Q (3).X + Q (4).X) / 4.0;
      Y : constant Long_Float := (Q (1).Y + Q (2).Y + Q (3).Y + Q (4).Y) / 4.0;
   begin
      return X >= R.Lower_Left.X and then X <= R.Upper_Right.X and then Y >= R.Lower_Left.Y
        and then Y <= R.Upper_Right.Y;
   end Center_In;

   ---------------------------------------------------------------------------
   --  Characters

   function Is_White (C : Natural) return Boolean is
     (C in 16#09# .. 16#0D# | 16#20# | 16#85# | 16#A0# | 16#1680# | 16#2000# .. 16#200A# | 16#2028# | 16#2029#
        | 16#202F# | 16#205F# | 16#3000#);

   type Direction_Class is (Left_To_Right, Right_To_Left, Number, Neutral);

   --  An approximation of the bidirectional class: the right-to-left
   --  scripts' blocks are strong right-to-left, ASCII and other digits are
   --  numbers, punctuation, symbols and spaces neutral, other letters strong
   --  left-to-right.
   function Class_Of (C : Natural) return Direction_Class is
     (if C in 16#0590# .. 16#08FF# | 16#FB1D# .. 16#FDFF# | 16#FE70# .. 16#FEFF# | 16#1_0800# .. 16#1_0FFF#
           | 16#1_E800# .. 16#1_EFFF#
      then Right_To_Left
      elsif C in 16#30# .. 16#39# | 16#0660# .. 16#0669# | 16#06F0# .. 16#06F9# | 16#FF10# .. 16#FF19# then Number
      elsif C < 16#41# or else C in 16#5B# .. 16#60# | 16#7B# .. 16#BF# | 16#D7# | 16#F7# | 16#2000# .. 16#2BFF#
        | 16#3000# .. 16#303F# | 16#FE30# .. 16#FE4F# | 16#FF00# .. 16#FF0F# | 16#FF1A# .. 16#FF20#
        | 16#FFF0# .. 16#FFFF#
      then Neutral
      else Left_To_Right);

   ---------------------------------------------------------------------------
   --  Extraction

   type Item is record
      Members_First : Positive := 1;   --  in Members
      Members_Count : Natural := 0;
      Text_First    : Positive := 1;   --  in Texts
      Text_Count    : Natural := 0;
      Geometric     : Boolean := True;
      Anchor        : Natural := 0;    --  a text-only item: the item it follows
      Faulty        : Boolean := False;   --  unmapped or invalid text
      Invalid       : Boolean := False;
      Start         : Geometry.Point := (0.0, 0.0);
      Finish        : Geometry.Point := (0.0, 0.0);
      Dir           : Geometry.Point := (1.0, 0.0);
      Size          : Long_Float := 1.0;
      Key           : Natural := 0;    --  writing direction in whole degrees
      U0, U1, V     : Long_Float := 0.0;   --  along the line, and across it
      Bounds        : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Left, Right   : Natural := 0;    --  strong characters of each direction
      Reversed      : Boolean := False;   --  read against its advance (right to left)
   end record;

   package Item_Vectors is new Ada.Containers.Vectors (Positive, Item);

   type Index_Array is array (Positive range <>) of Positive;

   --  A stable merge sort of indices by Less.
   procedure Sort (Data : in out Index_Array; Less : not null access function (A, B : Positive) return Boolean) is
      Work : Index_Array (Data'Range);
      Width : Natural := 1;
   begin
      while Width < Data'Length loop
         declare
            Low : Natural := Data'First;
         begin
            while Low <= Data'Last loop
               declare
                  Mid  : constant Natural := Natural'Min (Low + Width - 1, Data'Last);
                  High : constant Natural := Natural'Min (Low + 2 * Width - 1, Data'Last);
                  I    : Natural := Low;
                  J    : Natural := Mid + 1;
               begin
                  for K in Low .. High loop
                     if I <= Mid and then (J > High or else not Less (Data (J), Data (I))) then
                        Work (K) := Data (I);
                        I := I + 1;
                     else
                        Work (K) := Data (J);
                        J := J + 1;
                     end if;
                  end loop;
               end;
               Low := Low + 2 * Width;
            end loop;
         end;
         Data := Work;
         Width := 2 * Width;
      end loop;
   end Sort;

   function Log_Cost (N : Natural) return Byte_Count is
      Bits : Byte_Count := 1;
      V    : Natural := N;
   begin
      while V > 1 loop
         V := V / 2;
         Bits := Bits + 1;
      end loop;
      return Byte_Count (N) * Bits;
   end Log_Cost;

   procedure Run
     (List       : Display_Lists.Display_List;
      Use_Region : Boolean;
      Region     : Geometry.Rectangle;
      Mode       : Selection_Mode;
      Target     : in out Extracted_Text;
      Messages   : out Diagnostics.Diagnostic_List;
      Result     : out Status;
      Options    : Extraction_Options;
      Cancel     : Cancellation.Token_Access) is separate;

   procedure Extract
     (List     : Display_Lists.Display_List;
      Target   : in out Extracted_Text;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Extraction_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null) is
   begin
      Run (List, False, ((0.0, 0.0), (0.0, 0.0)), Intersecting, Target, Messages, Result, Options, Cancel);
   end Extract;

   procedure Extract_Region
     (List     : Display_Lists.Display_List;
      Region   : Geometry.Rectangle;
      Mode     : Selection_Mode;
      Target   : in out Extracted_Text;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Extraction_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null) is
   begin
      --  'Valid on the components themselves (it is False for an infinity or a NaN): passed to
      --  Geometry.Is_Finite, a non-finite value would fail that call's validity check instead.
      if not (Region.Lower_Left.X'Valid and then Region.Lower_Left.Y'Valid and then Region.Upper_Right.X'Valid
              and then Region.Upper_Right.Y'Valid)
      then
         Clear (Target);
         Messages.Clear;
         Messages.Add (Diag.Invalid_Argument_Value, Diag.Error);
         Result := Invalid_Argument;
         return;
      end if;
      Run (List, True, Geometry.Normalize (Region.Lower_Left.X, Region.Lower_Left.Y, Region.Upper_Right.X,
                                           Region.Upper_Right.Y),
           Mode, Target, Messages, Result, Options, Cancel);
   end Extract_Region;

end Pdflib.Text;
