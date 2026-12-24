with Ada.Unchecked_Deallocation;
with Ada.Numerics.Long_Elementary_Functions;
with Pdflib.Diagnostics;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Scan;

package body Pdflib.Internal.Shadings is

   use type Objects.Object_Kind;
   use type Interfaces.Unsigned_8;
   use type Interfaces.Unsigned_64;

   package CS renames Pdflib.Internal.Colour_Spaces;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   Ceiling : constant := 1.0E7;

   --  The numbers of a Decode array: 4 for the coordinates, 2 per value.
   type Number_List is array (1 .. 4 + 2 * Max_Values) of Long_Float;

   type Vertex is record
      X, Y : Long_Float := 0.0;
      V    : CS.Value_Array := [others => 0.0];
   end record;

   --  Boundary points of a patch in stream order (ISO 32000-2 8.7.4.5.7),
   --  as (i, j) of p(i, j), then the interior points of a tensor patch.
   type Index_Pair is record
      I, J : Natural range 0 .. 3;
   end record;

   Boundary : constant array (0 .. 11) of Index_Pair :=
     [(0, 0), (0, 1), (0, 2), (0, 3), (1, 3), (2, 3), (3, 3), (3, 2), (3, 1), (3, 0), (2, 0), (1, 0)];
   Interior : constant array (0 .. 3) of Index_Pair := [(1, 1), (1, 2), (2, 2), (2, 1)];

   type Vertex_List is array (1 .. 3) of Vertex;
   type Position_List is array (1 .. 4) of Natural range 0 .. 3;
   type Value_Quad is array (0 .. 3) of CS.Value_Array;

   type Patch_Points is array (0 .. 3, 0 .. 3) of Geometry.Point;
   type Corner_Values is array (0 .. 1, 0 .. 1) of CS.Value_Array;   --  at (3 i, 3 j)

   --  The colour values of Item's function(s) at Input.
   function Function_Values (Item : Shading; Store : Functions.Store; Input : Functions.Value_Array)
                             return CS.Value_Array
   is
      N      : constant Positive := CS.Value_Components (Item.Space);
      Values : CS.Value_Array := [others => 0.0];
   begin
      if Item.Function_Count = 1 then
         declare
            Out_Values : Functions.Value_Array (1 .. N);
         begin
            Functions.Evaluate (Store, Item.Funcs (1), Input, Out_Values);
            for K in 1 .. N loop
               Values (K) := Out_Values (K);
            end loop;
         end;
      else
         for K in 1 .. N loop
            declare
               One : Functions.Value_Array (1 .. 1);
            begin
               Functions.Evaluate (Store, Item.Funcs (K), Input, One);
               Values (K) := One (1);
            end;
         end loop;
      end if;
      return Values;
   end Function_Values;

   procedure Parse
     (Walk         : in out Resolver.Traversal;
      Value        : Objects.Object;
      Resources    : Objects.Object;
      Store        : in out Functions.Store;
      Item         : out Shading;
      Partial      : out Boolean;
      Result       : out Status;
      Intent       : ICC.Intent := ICC.Relative_Colorimetric;
      Keep_Partial : Boolean := False)
   is
      Op     : constant not null access Budgets.Operation := Walk.Op;
      Object : Objects.Object;
      Dict   : Objects.Object;
      V      : Objects.Object;
      Kind   : Integer;

      procedure Bad is
      begin
         Op.Fail (Diagnostics.Pattern_Invalid, Invalid_Document, Result);
      end Bad;

      function Number_Array (Key : String; Length : Positive; Into : out Number_List) return Boolean
      with Pre => Length <= Number_List'Length
      is
      begin
         Into := [others => 0.0];
         Walk.Direct (Objects.Get (Dict, Key), V, Result);
         if Result /= Success then
            return False;
         end if;
         if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) /= Length then
            Bad;
            return False;
         end if;
         for K in 1 .. Length loop
            if not Objects.Is_Number (Objects.Element (V, K))
              or else abs Objects.Number_Value (Objects.Element (V, K)) > Ceiling
            then
               Bad;
               return False;
            end if;
            Into (K) := Objects.Number_Value (Objects.Element (V, K));
         end loop;
         return True;
      end Number_Array;

      type Integer_List is array (Positive range <>) of Natural;

      --  An integer entry that must be one of Allowed (or, when Allowed is
      --  empty, at least Minimum).
      function Integer_Entry (Key : String; Allowed : Integer_List; Minimum : Natural; Into : out Natural)
                              return Boolean
      is
      begin
         Into := 0;
         Walk.Direct (Objects.Get (Dict, Key), V, Result);
         if Result /= Success then
            return False;
         end if;
         if Objects.Kind (V) /= Objects.Integer_Object
           or else Objects.Integer_Value (V) not in Long_Long_Integer (Minimum) .. Long_Long_Integer (Natural'Last)
         then
            Bad;
            return False;
         end if;
         Into := Natural (Objects.Integer_Value (V));
         if Allowed'Length > 0 and then (for all A of Allowed => A /= Into) then
            Bad;
            return False;
         end if;
         return True;
      end Integer_Entry;

      --  Function: one N-output function or N one-output functions of Inputs inputs.
      procedure Parse_Function (Inputs : Positive; N : Positive) is
      begin
         Walk.Direct (Objects.Get (Dict, "Function"), V, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (V) = Objects.Array_Object then
            if Objects.Length (V) /= N then
               Bad;
               return;
            end if;
            Item.Function_Count := N;
            for K in 1 .. N loop
               Functions.Parse (Walk, Objects.Element (V, K), Store, Inputs, 1, Item.Funcs (K), Result);
               if Result /= Success then
                  return;
               end if;
            end loop;
         elsif Objects.Kind (V) in Objects.Dictionary_Object | Objects.Stream_Object then
            Item.Function_Count := 1;
            Functions.Parse (Walk, Objects.Get (Dict, "Function"), Store, Inputs, N, Item.Funcs (1), Result);
         else
            Bad;
         end if;
      end Parse_Function;

      --  Reads the mesh data of a type 4 .. 7 shading into Item.Mesh.
      procedure Read_Mesh (Decode : Number_List; Components : Positive) is
         Data       : Byte_Buffers.Owned;
         Truncated  : Boolean := False;
         Coord_Bits : Natural := 0;
         Comp_Bits  : Natural := 0;
         Flag_Bits  : Natural := 0;
         Per_Row    : Natural := 0;
         Held       : Byte_Count := 0;   --  work bytes reserved for the mesh and the lattice rows
         Base       : CS.Space := Item.Space;
         Stop       : Boolean := False;

         procedure Damaged is
         begin
            if Keep_Partial then
               Partial := True;
               Op.Note (Diagnostics.Pattern_Invalid, Diagnostics.Warning);
               Result := Success;
            else
               Bad;
            end if;
            Stop := True;
         end Damaged;

         --  Keeps Used bytes reserved; charges Units of work.
         procedure Ensure (Used : Byte_Count; Units : Byte_Count) is
         begin
            if Used > Held then
               declare
                  Chunk : constant Byte_Count := Byte_Count'Max (Used - Held, 512 * 1_024);
               begin
                  Op.Reserve_Work (Chunk, Result);
                  if Result /= Success then
                     Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
                     Stop := True;
                     return;
                  end if;
                  Held := Held + Chunk;
               end;
            end if;
            Op.Charge (Units, Result);
            if Result /= Success then
               Stop := True;
            end if;
         end Ensure;

         Bytes : Byte_Array_Access;
         Total : Long_Long_Integer := 0;   --  bits of data
         Pos   : Long_Long_Integer := 0;   --  bit position

         function Read (Count : Positive; Into : out Interfaces.Unsigned_64) return Boolean
         with Pre => Count <= 32
         is
         begin
            Into := 0;
            if Total - Pos < Long_Long_Integer (Count) then
               return False;
            end if;
            for B in 1 .. Count loop
               declare
                  Current : constant Byte := Bytes (Bytes'First + Natural (Pos / 8));
                  Bit     : constant Natural := 7 - Natural (Pos mod 8);
               begin
                  Into := Interfaces.Shift_Left (Into, 1)
                    or Interfaces.Unsigned_64 (Interfaces.Shift_Right (Current, Bit) and 1);
               end;
               Pos := Pos + 1;
            end loop;
            return True;
         end Read;

         --  Each vertex (types 4, 5) and patch (types 6, 7) starts at a byte boundary.
         procedure Align is
         begin
            Pos := (Pos + 7) / 8 * 8;
         end Align;

         function Sample (Raw : Interfaces.Unsigned_64; Bits : Positive; Low, High : Long_Float) return Long_Float is
           (Low + Long_Float (Raw) * (High - Low) / (2.0 ** Bits - 1.0));

         function Read_Flag (Flag : out Natural) return Boolean is
            Raw : Interfaces.Unsigned_64;
         begin
            Flag := 0;
            if not Read (Flag_Bits, Raw) then
               return False;
            end if;
            Flag := Natural (Raw and 3);   --  only the two low-order bits are used
            return True;
         end Read_Flag;

         function Read_Point (Into : out Geometry.Point) return Boolean is
            RX, RY : Interfaces.Unsigned_64;
         begin
            Into := (0.0, 0.0);
            if not Read (Coord_Bits, RX) or else not Read (Coord_Bits, RY) then
               return False;
            end if;
            Into := (Sample (RX, Coord_Bits, Decode (1), Decode (2)), Sample (RY, Coord_Bits, Decode (3), Decode (4)));
            return True;
         end Read_Point;

         --  One colour (or t) as stored: Indexed entries looked up in the base space.
         function Read_Values (Into : out CS.Value_Array) return Boolean is
            Raw : Interfaces.Unsigned_64;
         begin
            Into := [others => 0.0];
            for K in 1 .. Components loop
               if not Read (Comp_Bits, Raw) then
                  return False;
               end if;
               Into (K) := Sample (Raw, Comp_Bits, Decode (3 + 2 * K), Decode (4 + 2 * K));
            end loop;
            if Item.Space.Indexed then
               declare
                  N     : constant Positive := CS.Value_Components (Base);
                  Index : constant Natural :=
                    Natural (Long_Float'Max (0.0, Long_Float'Min (Long_Float (Item.Space.Hival),
                                                                  Long_Float'Rounding (Into (1)))));
               begin
                  for K in 1 .. N loop
                     declare
                        Low, High : Long_Float;
                     begin
                        CS.Default_Decode (Base, K, Low, High);
                        Into (K) := Low + Long_Float (Item.Space.Lookup (Index * N + K)) * (High - Low) / 255.0;
                     end;
                  end loop;
               end;
            end if;
            return True;
         end Read_Values;

         function Read_Vertex (Into : out Vertex) return Boolean is
            P : Geometry.Point;
         begin
            Into := (others => <>);
            if not Read_Point (P) or else not Read_Values (Into.V) then
               return False;
            end if;
            Into.X := P.X;
            Into.Y := P.Y;
            return True;
         end Read_Vertex;

         procedure Add_Triangle (A, B, C : Vertex) is
            Stride : constant Positive := Triangle_Stride (Item);
         begin
            Ensure (Byte_Count (Natural (Item.Mesh.Length) + Stride) * 8, Byte_Count (Stride));
            if Stop then
               return;
            end if;
            for P of Vertex_List'[A, B, C] loop
               Item.Mesh.Append (P.X);
               Item.Mesh.Append (P.Y);
               for K in 1 .. Item.Values loop
                  Item.Mesh.Append (P.V (K));
               end loop;
            end loop;
         end Add_Triangle;

         --  Type 4: edge flag 0 starts a triangle (the next two flags are not
         --  used), 1 continues with (vb, vc, new), 2 with (va, vc, new).
         procedure Free_Form is
            A, B, C, Next : Vertex;
            Pending       : Natural := 0;       --  vertices of a fresh triangle read so far
            Have          : Boolean := False;   --  a previous triangle exists
            Flag          : Natural;
         begin
            while not Stop and then Pos < Total loop
               if not Read_Flag (Flag) or else not Read_Vertex (Next) then
                  Damaged;
                  return;
               end if;
               Align;
               if Pending > 0 then
                  if Pending = 1 then
                     B := Next;
                     Pending := 2;
                  else
                     C := Next;
                     Pending := 0;
                     Have := True;
                     Add_Triangle (A, B, C);
                  end if;
               elsif Flag = 0 then
                  A := Next;
                  Pending := 1;
               elsif not Have or else Flag = 3 then
                  Damaged;
                  return;
               else
                  if Flag = 1 then
                     A := B;
                  end if;
                  B := C;
                  C := Next;
                  Add_Triangle (A, B, C);
               end if;
            end loop;
            if not Stop and then Pending > 0 then
               Damaged;
            end if;
         end Free_Form;

         --  Type 5: rows of Per_Row vertices; each cell of two adjacent rows is two triangles.
         procedure Lattice is
            Width : constant Positive := 2 + Item.Values;
            Rows  : array (0 .. 1) of Float_Vectors.Vector;   --  x, y, values per vertex
            Last  : Natural := 0;       --  the row being read
            Count : Natural := 0;       --  vertices read into it
            Full  : Boolean := False;   --  the other row is complete
            Next  : Vertex;

            function Get (Row : Natural; Index : Natural) return Vertex is
               R : Vertex;
               B : constant Positive := Index * Width + 1;
            begin
               R.X := Rows (Row) (B);
               R.Y := Rows (Row) (B + 1);
               for K in 1 .. Item.Values loop
                  R.V (K) := Rows (Row) (B + 1 + K);
               end loop;
               return R;
            end Get;
         begin
            while not Stop and then Pos < Total loop
               if not Read_Vertex (Next) then
                  Damaged;
                  exit;
               end if;
               Align;
               Ensure ((Byte_Count (Item.Mesh.Length) + Byte_Count (Rows (0).Length) + Byte_Count (Rows (1).Length)
                        + Byte_Count (Width)) * 8, Byte_Count (Width));
               exit when Stop;
               Rows (Last).Append (Next.X);
               Rows (Last).Append (Next.Y);
               for K in 1 .. Item.Values loop
                  Rows (Last).Append (Next.V (K));
               end loop;
               Count := Count + 1;
               if Count = Per_Row then
                  if Full then
                     for K in 0 .. Per_Row - 2 loop
                        Add_Triangle (Get (1 - Last, K), Get (1 - Last, K + 1), Get (Last, K));
                        exit when Stop;
                        Add_Triangle (Get (1 - Last, K + 1), Get (Last, K + 1), Get (Last, K));
                        exit when Stop;
                     end loop;
                  end if;
                  Full := True;
                  Last := 1 - Last;
                  Rows (Last).Clear;
                  Count := 0;
               end if;
            end loop;
            if not Stop and then Count > 0 then
               Damaged;
            end if;
         end Lattice;

         --  Types 6 and 7: flag 0 starts afresh; 1, 2 and 3 take the previous
         --  patch's edge D2, D3 or D4 (and its colours) as the new edge D1.
         procedure Patch_Mesh (Tensor : Boolean) is
            P, Prev   : Patch_Points := [others => [others => (0.0, 0.0)]];
            C, Prev_C : Value_Quad := [others => [others => 0.0]];   --  corners in stream order c00, c03, c33, c30
            Have      : Boolean := False;
            Flag      : Natural;
            Stride    : constant Positive := Patch_Stride (Item);

            procedure Interior_From_Coons is
               Ninth : constant Long_Float := 1.0 / 9.0;

               function Combine (Q00, Q01, Q10, Q03, Q30, Q31, Q13, Q33 : Geometry.Point) return Geometry.Point is
                 ((X => Ninth * (-4.0 * Q00.X + 6.0 * (Q01.X + Q10.X) - 2.0 * (Q03.X + Q30.X)
                                 + 3.0 * (Q31.X + Q13.X) - Q33.X),
                   Y => Ninth * (-4.0 * Q00.Y + 6.0 * (Q01.Y + Q10.Y) - 2.0 * (Q03.Y + Q30.Y)
                                 + 3.0 * (Q31.Y + Q13.Y) - Q33.Y)));
            begin
               --  ISO 32000-2 8.7.4.5.8: the Coons patch as a tensor-product patch.
               P (1, 1) := Combine (P (0, 0), P (0, 1), P (1, 0), P (0, 3), P (3, 0), P (3, 1), P (1, 3), P (3, 3));
               P (1, 2) := Combine (P (0, 3), P (0, 2), P (1, 3), P (0, 0), P (3, 3), P (3, 2), P (1, 0), P (3, 0));
               P (2, 1) := Combine (P (3, 0), P (3, 1), P (2, 0), P (3, 3), P (0, 0), P (0, 1), P (2, 3), P (0, 3));
               P (2, 2) := Combine (P (3, 3), P (3, 2), P (2, 3), P (3, 0), P (0, 3), P (0, 2), P (2, 0), P (0, 0));
            end Interior_From_Coons;
         begin
            while not Stop and then Pos < Total loop
               if not Read_Flag (Flag) or else (Flag /= 0 and then not Have) then
                  Damaged;
                  return;
               end if;
               declare
                  First_New  : constant Natural := (if Flag = 0 then 0 else 4);
                  Colour_New : constant Natural := (if Flag = 0 then 0 else 2);
                  Point      : Geometry.Point;
               begin
                  if Flag /= 0 then
                     for K in 0 .. 3 loop
                        P (Boundary (K).I, Boundary (K).J) :=
                          Prev (Boundary ((3 * Flag + K) mod 12).I, Boundary ((3 * Flag + K) mod 12).J);
                     end loop;
                     C (0) := Prev_C (Flag mod 4);
                     C (1) := Prev_C ((Flag + 1) mod 4);
                  end if;
                  for K in First_New .. 11 loop
                     if not Read_Point (Point) then
                        Damaged;
                        return;
                     end if;
                     P (Boundary (K).I, Boundary (K).J) := Point;
                  end loop;
                  if Tensor then
                     for K in Interior'Range loop
                        if not Read_Point (Point) then
                           Damaged;
                           return;
                        end if;
                        P (Interior (K).I, Interior (K).J) := Point;
                     end loop;
                  end if;
                  for K in Colour_New .. 3 loop
                     if not Read_Values (C (K)) then
                        Damaged;
                        return;
                     end if;
                  end loop;
               end;
               Align;
               if not Tensor then
                  Interior_From_Coons;
               end if;
               Ensure (Byte_Count (Natural (Item.Mesh.Length) + Stride) * 8, Byte_Count (Stride));
               exit when Stop;
               for I in 0 .. 3 loop
                  for J in 0 .. 3 loop
                     Item.Mesh.Append (P (I, J).X);
                     Item.Mesh.Append (P (I, J).Y);
                  end loop;
               end loop;
               --  Corners (0, 0), (0, 3), (3, 0), (3, 3): stream positions 0, 1, 3, 2.
               for S of Position_List'[0, 1, 3, 2] loop
                  for K in 1 .. Item.Values loop
                     Item.Mesh.Append (C (S) (K));
                  end loop;
               end loop;
               Prev := P;
               Prev_C := C;
               Have := True;
            end loop;
         end Patch_Mesh;
      begin
         Base.Indexed := False;
         if Objects.Kind (Object) /= Objects.Stream_Object then
            Bad;
            return;
         end if;
         if not Integer_Entry ("BitsPerCoordinate", [1, 2, 4, 8, 12, 16, 24, 32], 0, Coord_Bits)
           or else not Integer_Entry ("BitsPerComponent", [1, 2, 4, 8, 12, 16], 0, Comp_Bits)
         then
            return;
         end if;
         if Kind = 5 then
            if not Integer_Entry ("VerticesPerRow", [], 2, Per_Row) then
               return;
            end if;
         elsif not Integer_Entry ("BitsPerFlag", [2, 4, 8], 0, Flag_Bits) then
            return;
         end if;
         if Keep_Partial then
            Filters.Decode_Stream_Partial (Op.all, Walk.Owner.Source.all, Object, Data, Truncated, Result);
         else
            Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Object, Data, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         if Truncated then
            Partial := True;   --  Stream_Truncated_Kept was noted
         end if;
         if not Data.Is_Empty then
            Bytes := Data.Data;
            Total := Long_Long_Integer (Data.Length) * 8;
         end if;
         case Kind is
            when 4 => Free_Form;
            when 5 => Lattice;
            when 6 => Patch_Mesh (Tensor => False);
            when others => Patch_Mesh (Tensor => True);
         end case;
         if not Stop then
            Result := Success;
         end if;
         if Held > 0 then
            Op.Release_Work (Held);
         end if;
         Data.Free;
         if Result = Success then
            Item.Space := Base;   --  stored values are of the base space
         end if;
      end Read_Mesh;

      Values : Number_List;
      N      : Positive;
   begin
      Item := (others => <>);
      Partial := False;
      Walk.Direct (Value, Object, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Object) = Objects.Stream_Object then
         Dict := Objects.Stream_Dictionary (Object);
      elsif Objects.Kind (Object) = Objects.Dictionary_Object then
         Dict := Object;
      else
         Bad;
         return;
      end if;
      Walk.Direct (Objects.Get (Dict, "ShadingType"), V, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (V) /= Objects.Integer_Object or else Objects.Integer_Value (V) not in 1 .. 7 then
         Bad;
         return;
      end if;
      Kind := Integer (Objects.Integer_Value (V));
      Item.Kind :=
        (case Kind is
            when 1 => Function_Based,
            when 2 => Axial,
            when 3 => Radial,
            when 4 | 5 => Triangles,
            when others => Patches);
      if not Objects.Has_Key (Dict, "ColorSpace") then
         Bad;
         return;
      end if;
      CS.Resolve (Walk, Objects.Get (Dict, "ColorSpace"), Resources, False, Store, Item.Space, Result);
      if Result /= Success then
         return;
      end if;
      Item.Space.Intent := Intent;   --  its colours are converted, now and when rendered, under it
      Item.Parametric := Is_Mesh (Item) and then Objects.Has_Key (Dict, "Function");
      if Item.Space.Indexed and then (not Is_Mesh (Item) or else Item.Parametric) then
         Bad;   --  an Indexed space cannot be used with a shading function
         return;
      end if;
      N := CS.Value_Components (Item.Space);
      case Item.Kind is
         when Axial | Radial =>
            if not Number_Array ("Coords", (if Item.Kind = Axial then 4 else 6), Values) then
               return;
            end if;
            for K in Item.Coords'Range loop
               Item.Coords (K) := Values (K);
            end loop;
            if Item.Kind = Radial and then (Item.Coords (3) < 0.0 or else Item.Coords (6) < 0.0) then
               Bad;
               return;
            end if;
            Item.T0 := 0.0;
            Item.T1 := 1.0;
            if Objects.Has_Key (Dict, "Domain") then
               if not Number_Array ("Domain", 2, Values) then
                  return;
               end if;
               Item.T0 := Values (1);
               Item.T1 := Values (2);
            end if;
            if Objects.Has_Key (Dict, "Extend") then
               Walk.Direct (Objects.Get (Dict, "Extend"), V, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) /= 2
                 or else Objects.Kind (Objects.Element (V, 1)) /= Objects.Boolean_Object
                 or else Objects.Kind (Objects.Element (V, 2)) /= Objects.Boolean_Object
               then
                  Bad;
                  return;
               end if;
               Item.Extend_Start := Objects.Boolean_Value (Objects.Element (V, 1));
               Item.Extend_End := Objects.Boolean_Value (Objects.Element (V, 2));
            end if;
         when Function_Based =>
            Item.Coords (1 .. 4) := [0.0, 1.0, 0.0, 1.0];
            if Objects.Has_Key (Dict, "Domain") then
               if not Number_Array ("Domain", 4, Values) then
                  return;
               end if;
               if Values (1) > Values (2) or else Values (3) > Values (4) then
                  Bad;
                  return;
               end if;
               Item.Coords (1 .. 4) := [Values (1), Values (2), Values (3), Values (4)];
            end if;
            if Objects.Has_Key (Dict, "Matrix") then
               declare
                  Valid : Boolean;
               begin
                  if not Number_Array ("Matrix", 6, Values) then
                     return;
                  end if;
                  Geometry.Invert ((Values (1), Values (2), Values (3), Values (4), Values (5), Values (6)),
                                   Item.Inverse, Valid);
                  if not Valid then
                     Bad;   --  a singular Matrix maps the domain onto nothing
                     return;
                  end if;
               end;
            end if;
         when Triangles | Patches =>
            null;   --  read below, after the Function
      end case;
      if Objects.Has_Key (Dict, "BBox") then
         if not Number_Array ("BBox", 4, Values) then
            return;
         end if;
         Item.Has_BBox := True;
         Item.BBox := Geometry.Normalize (Values (1), Values (2), Values (3), Values (4));
      end if;
      if Objects.Has_Key (Dict, "Background") then
         if Item.Space.Indexed then
            if not Number_Array ("Background", 1, Values) then
               return;
            end if;
            Item.Background := CS.Lookup_Colour
              (Item.Space, Store,
               Natural (Long_Float'Max (0.0, Long_Float'Min (255.0, Long_Float'Rounding (Values (1))))));
         else
            if not Number_Array ("Background", N, Values) then
               return;
            end if;
            declare
               Colour_Values : CS.Value_Array := [others => 0.0];
            begin
               for K in 1 .. N loop
                  Colour_Values (K) := Values (K);
               end loop;
               Item.Background := CS.To_Colour (Item.Space, Store, Colour_Values);
            end;
         end if;
         Item.Has_Background := not Item.Space.No_Marks;
      end if;
      if not Is_Mesh (Item) or else Item.Parametric then
         Parse_Function ((if Item.Kind = Function_Based then 2 else 1), N);
         if Result /= Success then
            return;
         end if;
      end if;
      if Is_Mesh (Item) then
         declare
            Components : constant Positive := (if Item.Parametric then 1 else CS.Components (Item.Space));
            Decode     : Number_List;
         begin
            if not Number_Array ("Decode", 4 + 2 * Components, Decode) then
               return;
            end if;
            if Item.Space.Indexed then
               Item.Values := N;
               for K in 1 .. N loop
                  declare
                     Low, High : Long_Float;
                     Base      : CS.Space := Item.Space;
                  begin
                     Base.Indexed := False;
                     CS.Default_Decode (Base, K, Low, High);
                     Item.Tolerance (K) := abs (High - Low) / 255.0;
                  end;
               end loop;
            else
               Item.Values := Components;
               for K in 1 .. Components loop
                  Item.Tolerance (K) := abs (Decode (4 + 2 * K) - Decode (3 + 2 * K)) / 255.0;
               end loop;
            end if;
            Read_Mesh (Decode, Components);
            if Result /= Success then
               Item.Mesh.Clear;
               return;
            end if;
         end;
      end if;
      Result := Success;
   end Parse;

   procedure Colour_At
     (Item    : Shading;
      Store   : Functions.Store;
      Point   : Geometry.Point;
      Colour  : out DC.Colour;
      Defined : out Boolean;
      Clamp   : Boolean := False)
   is
      S : Long_Float := 0.0;   --  parameter in [0, 1] (or beyond when extended)
   begin
      Colour := DC.Black;
      Defined := False;
      if Item.Has_BBox
        and then (Point.X < Item.BBox.Lower_Left.X or else Point.X > Item.BBox.Upper_Right.X
                  or else Point.Y < Item.BBox.Lower_Left.Y or else Point.Y > Item.BBox.Upper_Right.Y)
      then
         return;
      end if;
      if Item.Space.No_Marks then
         return;   --  a /None colorant never marks the page
      end if;
      case Item.Kind is
         when Function_Based =>
            declare
               P : Geometry.Point := Geometry.Apply (Item.Inverse, Point);
            begin
               if P.X < Item.Coords (1) or else P.X > Item.Coords (2)
                 or else P.Y < Item.Coords (3) or else P.Y > Item.Coords (4)
               then
                  if not Clamp or else not (Geometry.Is_Finite (P.X) and then Geometry.Is_Finite (P.Y)) then
                     return;   --  nothing is painted outside the Domain
                  end if;
                  P := (Long_Float'Max (Item.Coords (1), Long_Float'Min (Item.Coords (2), P.X)),
                        Long_Float'Max (Item.Coords (3), Long_Float'Min (Item.Coords (4), P.Y)));
               end if;
               Colour := CS.To_Colour (Item.Space, Store, Function_Values (Item, Store, [P.X, P.Y]));
               Defined := True;
               return;
            end;
         when Axial =>
            declare
               DX : constant Long_Float := Item.Coords (3) - Item.Coords (1);
               DY : constant Long_Float := Item.Coords (4) - Item.Coords (2);
               L2 : constant Long_Float := DX * DX + DY * DY;
            begin
               if L2 = 0.0 then
                  return;   --  a degenerate axis paints nothing
               end if;
               S := ((Point.X - Item.Coords (1)) * DX + (Point.Y - Item.Coords (2)) * DY) / L2;
               if S < 0.0 then
                  if not Item.Extend_Start then
                     return;
                  end if;
                  S := 0.0;
               elsif S > 1.0 then
                  if not Item.Extend_End then
                     return;
                  end if;
                  S := 1.0;
               end if;
            end;
         when Radial =>
            declare
               X0 : constant Long_Float := Item.Coords (1);
               Y0 : constant Long_Float := Item.Coords (2);
               R0 : constant Long_Float := Item.Coords (3);
               DX : constant Long_Float := Item.Coords (4) - X0;
               DY : constant Long_Float := Item.Coords (5) - Y0;
               DR : constant Long_Float := Item.Coords (6) - R0;
               PX : constant Long_Float := Point.X - X0;
               PY : constant Long_Float := Point.Y - Y0;
               A  : constant Long_Float := DX * DX + DY * DY - DR * DR;
               B  : constant Long_Float := PX * DX + PY * DY + R0 * DR;
               C  : constant Long_Float := PX * PX + PY * PY - R0 * R0;

               function Valid (T : Long_Float) return Boolean is
                 (R0 + T * DR >= 0.0
                  and then (T >= 0.0 or else Item.Extend_Start) and then (T <= 1.0 or else Item.Extend_End));

               Found : Boolean := False;
            begin
               if abs A < 1.0E-12 then
                  --  Linear case: 2 B s = C.
                  if B /= 0.0 then
                     declare
                        T : constant Long_Float := C / (2.0 * B);
                     begin
                        if Valid (T) then
                           S := T;
                           Found := True;
                        end if;
                     end;
                  end if;
               else
                  declare
                     Disc : constant Long_Float := B * B - A * C;
                  begin
                     if Disc >= 0.0 then
                        declare
                           Root  : constant Long_Float := Math.Sqrt (Disc);
                           First : constant Long_Float := (B + Root) / A;
                           Other : constant Long_Float := (B - Root) / A;
                           Big   : constant Long_Float := Long_Float'Max (First, Other);
                           Small : constant Long_Float := Long_Float'Min (First, Other);
                        begin
                           if Valid (Big) then
                              S := Big;
                              Found := True;
                           elsif Valid (Small) then
                              S := Small;
                              Found := True;
                           end if;
                        end;
                     end if;
                  end;
               end if;
               if not Found then
                  return;
               end if;
               S := Long_Float'Max (0.0, Long_Float'Min (1.0, S));
            end;
         when Triangles | Patches =>
            return;   --  excluded by the precondition
      end case;
      Colour := CS.To_Colour
        (Item.Space, Store, Function_Values (Item, Store, [1 => Item.T0 + S * (Item.T1 - Item.T0)]));
      Defined := True;
   end Colour_At;

   procedure Bounds (Item : Shading; M : Geometry.Matrix; X0, Y0, X1, Y1 : out Long_Float) is
      Stride : constant Positive := (if Item.Kind = Triangles then 2 + Item.Values else Patch_Stride (Item));
      Points : constant Positive := (if Item.Kind = Triangles then 1 else 16);
      K      : Positive := 1;
   begin
      X0 := Long_Float'Last;
      Y0 := Long_Float'Last;
      X1 := Long_Float'First;
      Y1 := Long_Float'First;
      while K + Stride - 1 <= Natural (Item.Mesh.Length) loop
         for P in 0 .. Points - 1 loop
            declare
               D : constant Geometry.Point :=
                 Geometry.Apply (M, (Item.Mesh (K + 2 * P), Item.Mesh (K + 2 * P + 1)));
            begin
               X0 := Long_Float'Min (X0, D.X);
               Y0 := Long_Float'Min (Y0, D.Y);
               X1 := Long_Float'Max (X1, D.X);
               Y1 := Long_Float'Max (Y1, D.Y);
            end;
         end loop;
         K := K + Stride;
      end loop;
   end Bounds;

   procedure Rasterize
     (Item      : Shading;
      Store     : Functions.Store;
      M         : Geometry.Matrix;
      X0, Y0    : Integer;
      Columns   : Positive;
      Rows      : Positive;
      Grid      : Positive;
      Flatness  : Long_Float;
      Max_Depth : Natural;
      Pieces    : in out Long_Long_Integer;
      Op        : in out Budgets.Operation;
      Result    : out Status)
   is
      Max_Pieces : constant Long_Long_Integer := Long_Long_Integer (Op.Profile.Shading_Pieces);
      Count      : constant Positive := Item.Values;
      Inv        : Geometry.Matrix := Geometry.Identity;
      Invertible : Boolean := True;

      type Device_Vertex is record
         X, Y : Long_Float := 0.0;
         V    : CS.Value_Array := [others => 0.0];
      end record;

      procedure Count_Piece is
      begin
         if Pieces >= Max_Pieces then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Pieces := Pieces + 1;
      end Count_Piece;

      function Colour_Of (Values : CS.Value_Array) return DC.Colour is
        (CS.To_Colour (Item.Space, Store,
                       (if Item.Parametric then Function_Values (Item, Store, [1 => Values (1)]) else Values)));

      --  Paints the pixels whose centres lie in triangle A B C (edges included)
      --  and reports the samples it covers.
      procedure Triangle (A, B, C : Device_Vertex) is
         Area      : constant Long_Float := (B.X - A.X) * (C.Y - A.Y) - (C.X - A.X) * (B.Y - A.Y);
         Eps       : constant := 1.0E-9;
         G         : constant Long_Float := Long_Float (Grid);
         LG        : constant Long_Long_Integer := Long_Long_Integer (Grid);
         Full_Bits : constant Interfaces.Unsigned_64 := Scan.Full (Grid);
         Low_X     : constant Long_Float := Long_Float'Min (A.X, Long_Float'Min (B.X, C.X));
         High_X    : constant Long_Float := Long_Float'Max (A.X, Long_Float'Max (B.X, C.X));
         Low_Y     : constant Long_Float := Long_Float'Min (A.Y, Long_Float'Min (B.Y, C.Y));
         High_Y    : constant Long_Float := Long_Float'Max (A.Y, Long_Float'Max (B.Y, C.Y));

         --  An edge with its end points in a fixed order (lower Y first, then
         --  lower X), so the two triangles sharing it compute the same crossings.
         type Edge_Line is record
            PX, PY, QX, QY : Long_Float;
         end record;

         function Canonical (U, V : Device_Vertex) return Edge_Line is
           (if U.Y < V.Y or else (U.Y = V.Y and then U.X <= V.X) then (U.X, U.Y, V.X, V.Y)
            else (V.X, V.Y, U.X, U.Y));

         Edges : constant array (1 .. 3) of Edge_Line := [Canonical (A, B), Canonical (B, C), Canonical (C, A)];

         --  First and last block index of the pixels meeting [Low, High] along
         --  an axis of Size cells starting at device pixel Origin.
         procedure Span (Low, High : Long_Float; Origin : Integer; Size : Positive; First, Last : out Integer) is
            F : constant Long_Float := Long_Float'Floor (Low - Long_Float (Origin));
            L : constant Long_Float := Long_Float'Floor (High - Long_Float (Origin));
         begin
            First := Integer (Long_Float'Max (0.0, Long_Float'Min (Long_Float (Size), F)));
            Last := Integer (Long_Float'Max (-1.0, Long_Float'Min (Long_Float (Size - 1), L)));
         end Span;

         --  Global sample columns First .. Last whose positions lie on the
         --  triangle's span of the sample row at YS (ends included); First >
         --  Last when the row misses the triangle.
         procedure Row_Span (YS : Long_Float; First, Last : out Long_Long_Integer) is
            Low   : Long_Float := Long_Float'Last;
            High  : Long_Float := Long_Float'First;
         begin
            First := 1;
            Last := 0;
            for E of Edges loop
               if E.PY <= YS and then YS <= E.QY then
                  if E.PY = E.QY then
                     Low := Long_Float'Min (Low, E.PX);
                     High := Long_Float'Max (High, E.QX);
                  else
                     declare
                        X : constant Long_Float := E.PX + (YS - E.PY) * (E.QX - E.PX) / (E.QY - E.PY);
                     begin
                        Low := Long_Float'Min (Low, X);
                        High := Long_Float'Max (High, X);
                     end;
                  end if;
               end if;
            end loop;
            --  Within the triangle's bounds and the block (so the columns are in range).
            Low := Long_Float'Max (Long_Float'Max (Low, Low_X), Long_Float (X0) - 1.0);
            High := Long_Float'Min (Long_Float'Min (High, High_X), Long_Float (X0 + Columns) + 1.0);
            if Low <= High then
               --  Columns K with Low <= (K + 0.5) / G <= High.
               First := Long_Long_Integer (Long_Float'Ceiling (Low * G - 0.5));
               Last := Long_Long_Integer (Long_Float'Floor (High * G - 0.5));
            end if;
         end Row_Span;

         function In_BBox (PX, PY : Long_Float) return Boolean is
            P : constant Geometry.Point := Geometry.Apply (Inv, (PX, PY));
         begin
            return P.X >= Item.BBox.Lower_Left.X and then P.X <= Item.BBox.Upper_Right.X
              and then P.Y >= Item.BBox.Lower_Left.Y and then P.Y <= Item.BBox.Upper_Right.Y;
         end In_BBox;

         C0, C1, R0, R1 : Integer;
      begin
         if not Geometry.Is_Finite (Area) or else abs Area < 1.0E-12 then
            return;   --  a degenerate triangle covers no pixel centre or sample
         end if;
         Span (Low_X, High_X, X0, Columns, C0, C1);
         Span (Low_Y, High_Y, Y0, Rows, R0, R1);
         if C0 > C1 then
            return;
         end if;
         for Row in R0 .. R1 loop
            Op.Charge (Byte_Count (C1 - C0 + 1) * Byte_Count (Grid), Result);
            exit when Result /= Success;
            declare
               Top        : constant Long_Float := Long_Float (Y0 + Row);
               PY         : constant Long_Float := Top + 0.5;
               Firsts     : array (0 .. Grid - 1) of Long_Long_Integer := [others => 1];
               Lasts      : array (0 .. Grid - 1) of Long_Long_Integer := [others => 0];
            begin
               if Grid > 1 then
                  for J in 0 .. Grid - 1 loop
                     if Top + (Long_Float (J) + 0.5) / G >= Low_Y and then Top + (Long_Float (J) + 0.5) / G <= High_Y
                     then
                        Row_Span (Top + (Long_Float (J) + 0.5) / G, Firsts (J), Lasts (J));
                     end if;
                  end loop;
               end if;
               for Column in C0 .. C1 loop
                  declare
                     Left    : constant Long_Float := Long_Float (X0 + Column);
                     PX      : constant Long_Float := Left + 0.5;
                     Base    : constant Long_Long_Integer := Long_Long_Integer (X0 + Column) * LG;
                     WA      : constant Long_Float := ((B.X - PX) * (C.Y - PY) - (C.X - PX) * (B.Y - PY)) / Area;
                     WB      : constant Long_Float := ((C.X - PX) * (A.Y - PY) - (A.X - PX) * (C.Y - PY)) / Area;
                     WC      : constant Long_Float := 1.0 - WA - WB;
                     Centre  : Boolean := WA >= -Eps and then WB >= -Eps and then WC >= -Eps;
                     Samples : Interfaces.Unsigned_64 := 0;
                     Settled : Boolean := False;   --  all samples covered, centre painted
                  begin
                     if Centre and then Item.Has_BBox then
                        Centre := In_BBox (PX, PY);
                     end if;
                     if Grid = 1 then
                        Samples := (if Centre then 1 else 0);   --  the only sample is the centre
                     elsif Covered (Column, Row) = Full_Bits and then Centre_Painted (Column, Row) then
                        Settled := True;
                     else
                        for J in 0 .. Grid - 1 loop
                           declare
                              Low  : constant Long_Long_Integer := Long_Long_Integer'Max (Firsts (J), Base);
                              High : constant Long_Long_Integer := Long_Long_Integer'Min (Lasts (J), Base + LG - 1);
                           begin
                              if Low <= High then
                                 Samples := Samples or Interfaces.Shift_Left
                                   (Interfaces.Shift_Left (1, Natural (High - Low) + 1) - 1,
                                    J * Grid + Natural (Low - Base));
                              end if;
                           end;
                        end loop;
                        if Samples /= 0 and then Item.Has_BBox then
                           for Bit in 0 .. Grid * Grid - 1 loop
                              if (Samples and Interfaces.Shift_Left (1, Bit)) /= 0
                                and then not In_BBox (Left + (Long_Float (Bit mod Grid) + 0.5) / G,
                                                      Top + (Long_Float (Bit / Grid) + 0.5) / G)
                              then
                                 Samples := Samples and not Interfaces.Shift_Left (1, Bit);
                              end if;
                           end loop;
                        end if;
                     end if;
                     if Samples /= 0 then
                        Cover (Column, Row, Samples);
                     end if;
                     if Centre then
                        declare
                           Values : CS.Value_Array := [others => 0.0];
                        begin
                           for K in 1 .. Count loop
                              Values (K) := WA * A.V (K) + WB * B.V (K) + WC * C.V (K);
                           end loop;
                           Paint (Column, Row, Colour_Of (Values), Centre => True);
                        end;
                     elsif Samples /= 0 and then not Settled and then not Centre_Painted (Column, Row) then
                        --  The centre clamped into the triangle: negative weights dropped.
                        declare
                           CA     : constant Long_Float := Long_Float'Max (0.0, WA);
                           CB     : constant Long_Float := Long_Float'Max (0.0, WB);
                           CC     : constant Long_Float := Long_Float'Max (0.0, WC);
                           Sum    : constant Long_Float := CA + CB + CC;
                           Values : CS.Value_Array := [others => 0.0];
                        begin
                           for K in 1 .. Count loop
                              Values (K) := (CA * A.V (K) + CB * B.V (K) + CC * C.V (K)) / Sum;
                           end loop;
                           Paint (Column, Row, Colour_Of (Values), Centre => False);
                        end;
                     end if;
                  end;
               end loop;
            end;
         end loop;
      end Triangle;

      type Point_Row is array (Natural range <>) of Geometry.Point;
      type Row_Access is access Point_Row;
      procedure Free is new Ada.Unchecked_Deallocation (Point_Row, Row_Access);

      type Weights is array (0 .. 3) of Long_Float;

      --  The cubic Bernstein weights at K / N, both T and 1 - T from integers.
      function Bernstein (K, N : Natural) return Weights is
         T : constant Long_Float := Long_Float (K) / Long_Float (N);
         S : constant Long_Float := Long_Float (N - K) / Long_Float (N);
      begin
         return [S * S * S, 3.0 * (S * S) * T, 3.0 * (T * T) * S, T * T * T];
      end Bernstein;

      function Distance (A, B : Geometry.Point) return Long_Float is
        (Math.Sqrt ((A.X - B.X) ** 2 + (A.Y - B.Y) ** 2));

      --  Draws a patch (device space) as a uniform grid of N_U x N_V cells
      --  in (u, v), each grid point evaluated once and shared by the cells
      --  around it, so the cells tile the patch without T-junctions (folds
      --  included); cells in order of v, then u, both ascending (later over
      --  earlier: where the patch folds, larger v, then larger u, is on top).
      --  N_U and N_V keep the surface within Flatness of the triangles and
      --  the colour within Tolerance of its bilinear interpolation:
      --  0.75 D_U / N_U ** 2 + 0.75 D_V / N_V ** 2 + 2.25 D_UV / (N_U N_V)
      --  bounds the geometric error (D_U, D_V the largest second differences
      --  of the control net along u and v, D_UV its largest mixed difference),
      --  each term held to a third of Flatness, and the colour twist of a cell
      --  is that of the patch divided by N_U N_V; neither count exceeds the
      --  patch's control polygon length along it (cells at most a pixel long)
      --  or 2 ** Max_Depth.
      procedure Patch (P : Patch_Points; C : Corner_Values) is
         Huge                 : constant := 1.0E18;
         Third                : constant Long_Float := Flatness / 3.0;
         Second_U, Second_V   : Long_Float := 0.0;
         Twist                : Long_Float := 0.0;
         Length_U, Length_V   : Long_Float := 0.0;
         Colour_Need          : Long_Float := 0.0;
         Lo_X, Lo_Y           : Long_Float := Long_Float'Last;
         Hi_X, Hi_Y           : Long_Float := Long_Float'First;

         function Norm (X, Y : Long_Float) return Long_Float is (Math.Sqrt (X * X + Y * Y));
      begin
         for A in 0 .. 3 loop
            declare
               Along_U, Along_V : Long_Float := 0.0;
            begin
               for B in 0 .. 3 loop
                  Lo_X := Long_Float'Min (Lo_X, P (A, B).X);
                  Lo_Y := Long_Float'Min (Lo_Y, P (A, B).Y);
                  Hi_X := Long_Float'Max (Hi_X, P (A, B).X);
                  Hi_Y := Long_Float'Max (Hi_Y, P (A, B).Y);
               end loop;
               for B in 0 .. 1 loop
                  Second_U := Long_Float'Max
                    (Second_U, Norm (P (B, A).X - 2.0 * P (B + 1, A).X + P (B + 2, A).X,
                                     P (B, A).Y - 2.0 * P (B + 1, A).Y + P (B + 2, A).Y));
                  Second_V := Long_Float'Max
                    (Second_V, Norm (P (A, B).X - 2.0 * P (A, B + 1).X + P (A, B + 2).X,
                                     P (A, B).Y - 2.0 * P (A, B + 1).Y + P (A, B + 2).Y));
               end loop;
               for B in 0 .. 2 loop
                  Along_U := Along_U + Distance (P (B, A), P (B + 1, A));
                  Along_V := Along_V + Distance (P (A, B), P (A, B + 1));
               end loop;
               Length_U := Long_Float'Max (Length_U, Along_U);
               Length_V := Long_Float'Max (Length_V, Along_V);
            end;
         end loop;
         for A in 0 .. 2 loop
            for B in 0 .. 2 loop
               Twist := Long_Float'Max
                 (Twist, Norm (P (A, B).X - P (A + 1, B).X - P (A, B + 1).X + P (A + 1, B + 1).X,
                               P (A, B).Y - P (A + 1, B).Y - P (A, B + 1).Y + P (A + 1, B + 1).Y));
            end loop;
         end loop;
         for K in 1 .. Count loop
            declare
               D : constant Long_Float := 0.25 * abs (C (0, 0) (K) - C (1, 0) (K) - C (0, 1) (K) + C (1, 1) (K));
            begin
               if D > Item.Tolerance (K) then
                  Colour_Need := Long_Float'Max
                    (Colour_Need, (if Item.Tolerance (K) > 0.0 then Long_Float'Min (Huge, D / Item.Tolerance (K))
                                   else Huge));
               end if;
            end;
         end loop;
         if not (Geometry.Is_Finite (Lo_X) and then Geometry.Is_Finite (Lo_Y)
                 and then Geometry.Is_Finite (Hi_X) and then Geometry.Is_Finite (Hi_Y)
                 and then Geometry.Is_Finite (Second_U) and then Geometry.Is_Finite (Second_V)
                 and then Geometry.Is_Finite (Twist)
                 and then Geometry.Is_Finite (Length_U) and then Geometry.Is_Finite (Length_V))
           or else Hi_X < Long_Float (X0) or else Lo_X > Long_Float (X0 + Columns)
           or else Hi_Y < Long_Float (Y0) or else Lo_Y > Long_Float (Y0 + Rows)
         then
            Count_Piece;   --  outside the block (the control points bound the patch)
            return;
         end if;
         declare
            Cap     : constant Long_Float := 2.0 ** Natural'Min (Max_Depth, 60);
            Small   : constant Boolean := Hi_X - Lo_X <= 1.0 and then Hi_Y - Lo_Y <= 1.0;
            Cap_U   : constant Long_Float :=
              (if Small then 1.0 else Long_Float'Min (Cap, Long_Float'Max (1.0, Long_Float'Ceiling (Length_U))));
            Cap_V   : constant Long_Float :=
              (if Small then 1.0 else Long_Float'Min (Cap, Long_Float'Max (1.0, Long_Float'Ceiling (Length_V))));
            Product : constant Long_Float := Long_Float'Max (2.25 * Twist / Third, Colour_Need);
            N_U     : Long_Float := Long_Float'Max (1.0, Long_Float'Ceiling (Math.Sqrt (0.75 * Second_U / Third)));
            N_V     : Long_Float := Long_Float'Max (1.0, Long_Float'Ceiling (Math.Sqrt (0.75 * Second_V / Third)));
         begin
            if N_U * N_V < Product then
               --  More cells for the twists, shared in proportion to the lengths.
               N_U := Long_Float'Max (N_U, Long_Float'Ceiling (Math.Sqrt
                 (Product * Long_Float'Max (1.0, Length_U) / Long_Float'Max (1.0, Length_V))));
               N_V := Long_Float'Max (N_V, Long_Float'Ceiling (Product / N_U));
            end if;
            N_U := Long_Float'Min (N_U, Cap_U);
            N_V := Long_Float'Min (N_V, Cap_V);
            if Long_Float (Pieces) + N_U * N_V > Long_Float (Max_Pieces) then
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Pieces := Pieces + Long_Long_Integer (N_U * N_V);
            declare
               Steps_U  : constant Positive := Positive (N_U);
               Steps_V  : constant Positive := Positive (N_V);
               Bytes    : constant Byte_Count := 2 * Byte_Count (Steps_U + 1) * 16;
               Low_Row  : Row_Access;
               High_Row : Row_Access;

               --  The grid points of row K (v = K / Steps_V).
               procedure Evaluate (K : Natural; Into : out Point_Row) is
                  W : constant Weights := Bernstein (K, Steps_V);
                  Q : array (0 .. 3) of Geometry.Point;
               begin
                  for I in 0 .. 3 loop
                     Q (I) := ((W (0) * P (I, 0).X + W (3) * P (I, 3).X) + (W (1) * P (I, 1).X + W (2) * P (I, 2).X),
                               (W (0) * P (I, 0).Y + W (3) * P (I, 3).Y) + (W (1) * P (I, 1).Y + W (2) * P (I, 2).Y));
                  end loop;
                  for Column in 0 .. Steps_U loop
                     declare
                        WU : constant Weights := Bernstein (Column, Steps_U);
                     begin
                        Into (Column) :=
                          ((WU (0) * Q (0).X + WU (3) * Q (3).X) + (WU (1) * Q (1).X + WU (2) * Q (2).X),
                           (WU (0) * Q (0).Y + WU (3) * Q (3).Y) + (WU (1) * Q (1).Y + WU (2) * Q (2).Y));
                     end;
                  end loop;
               end Evaluate;

               --  The grid point (Column, K) of Row with its bilinear colour.
               function Grid_Vertex (Row : Point_Row; Column, K : Natural) return Device_Vertex is
                  U  : constant Long_Float := Long_Float (Column) / Long_Float (Steps_U);
                  V  : constant Long_Float := Long_Float (K) / Long_Float (Steps_V);
                  R  : Device_Vertex;
               begin
                  R.X := Row (Column).X;
                  R.Y := Row (Column).Y;
                  for N in 1 .. Count loop
                     R.V (N) := (C (0, 0) (N) * (1.0 - U) + C (1, 0) (N) * U) * (1.0 - V)
                       + (C (0, 1) (N) * (1.0 - U) + C (1, 1) (N) * U) * V;
                  end loop;
                  return R;
               end Grid_Vertex;

               Swap : Row_Access;
            begin
               Op.Reserve_Work (Bytes, Result);
               if Result /= Success then
                  Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
                  return;
               end if;
               Low_Row := new Point_Row (0 .. Steps_U);
               High_Row := new Point_Row (0 .. Steps_U);
               Evaluate (0, Low_Row.all);
               for K in 0 .. Steps_V - 1 loop
                  Op.Charge (Byte_Count (Steps_U + 1) * 4, Result);
                  exit when Result /= Success;
                  Evaluate (K + 1, High_Row.all);
                  for Column in 0 .. Steps_U - 1 loop
                     declare
                        A : Geometry.Point renames Low_Row (Column);
                        B : Geometry.Point renames Low_Row (Column + 1);
                        E : Geometry.Point renames High_Row (Column + 1);
                        F : Geometry.Point renames High_Row (Column);
                     begin
                        --  Cells outside the block cover none of its pixels.
                        if Long_Float'Max (Long_Float'Max (A.X, B.X), Long_Float'Max (E.X, F.X)) >= Long_Float (X0)
                          and then Long_Float'Min (Long_Float'Min (A.X, B.X), Long_Float'Min (E.X, F.X))
                                   <= Long_Float (X0 + Columns)
                          and then Long_Float'Max (Long_Float'Max (A.Y, B.Y), Long_Float'Max (E.Y, F.Y))
                                   >= Long_Float (Y0)
                          and then Long_Float'Min (Long_Float'Min (A.Y, B.Y), Long_Float'Min (E.Y, F.Y))
                                   <= Long_Float (Y0 + Rows)
                        then
                           declare
                              VA : constant Device_Vertex := Grid_Vertex (Low_Row.all, Column, K);
                              VC : constant Device_Vertex := Grid_Vertex (High_Row.all, Column + 1, K + 1);
                           begin
                              Triangle (VA, Grid_Vertex (Low_Row.all, Column + 1, K), VC);
                              exit when Result /= Success;
                              Triangle (VA, VC, Grid_Vertex (High_Row.all, Column, K + 1));
                              exit when Result /= Success;
                           end;
                        end if;
                     end;
                  end loop;
                  exit when Result /= Success;
                  Swap := Low_Row;
                  Low_Row := High_Row;
                  High_Row := Swap;
               end loop;
               Free (Low_Row);
               Free (High_Row);
               Op.Release_Work (Bytes);
            end;
         end;
      end Patch;

      K : Positive := 1;
   begin
      Result := Success;
      if Item.Space.No_Marks then
         return;   --  a /None colorant never marks the page
      end if;
      if Item.Has_BBox then
         Geometry.Invert (M, Inv, Invertible);
         if not Invertible then
            return;
         end if;
      end if;
      case Item.Kind is
         when Triangles =>
            declare
               Stride : constant Positive := Triangle_Stride (Item);
               Width  : constant Positive := 2 + Count;

               function Corner (Base : Positive) return Device_Vertex is
                  R : Device_Vertex;
                  P : constant Geometry.Point := Geometry.Apply (M, (Item.Mesh (Base), Item.Mesh (Base + 1)));
               begin
                  R.X := P.X;
                  R.Y := P.Y;
                  for V in 1 .. Count loop
                     R.V (V) := Item.Mesh (Base + 1 + V);
                  end loop;
                  return R;
               end Corner;
            begin
               while Result = Success and then K + Stride - 1 <= Natural (Item.Mesh.Length) loop
                  Count_Piece;
                  exit when Result /= Success;
                  Triangle (Corner (K), Corner (K + Width), Corner (K + 2 * Width));
                  K := K + Stride;
               end loop;
            end;
         when Patches =>
            declare
               Stride    : constant Positive := Patch_Stride (Item);
               Points    : Patch_Points;
               Values_At : Corner_Values;
            begin
               while Result = Success and then K + Stride - 1 <= Natural (Item.Mesh.Length) loop
                  for I in 0 .. 3 loop
                     for J in 0 .. 3 loop
                        Points (I, J) := Geometry.Apply
                          (M, (Item.Mesh (K + 2 * (4 * I + J)), Item.Mesh (K + 2 * (4 * I + J) + 1)));
                     end loop;
                  end loop;
                  for S in 0 .. 3 loop
                     declare
                        Values : CS.Value_Array := [others => 0.0];
                     begin
                        for V in 1 .. Count loop
                           Values (V) := Item.Mesh (K + 32 + S * Count + V - 1);
                        end loop;
                        Values_At (S / 2, S mod 2) := Values;
                     end;
                  end loop;
                  Patch (Points, Values_At);
                  K := K + Stride;
               end loop;
            end;
         when Function_Based | Axial | Radial =>
            null;   --  excluded by the precondition
      end case;
   end Rasterize;

end Pdflib.Internal.Shadings;
