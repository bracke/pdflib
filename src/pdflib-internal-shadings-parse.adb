separate (Pdflib.Internal.Shadings)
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

         --  The points and colours of a patch with edge flag Flag (the shared edge taken from the previous
         --  patch); False when the data ends first.
         function Read_Patch return Boolean is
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
                  return False;
               end if;
               P (Boundary (K).I, Boundary (K).J) := Point;
            end loop;
            if Tensor then
               for K in Interior'Range loop
                  if not Read_Point (Point) then
                     return False;
                  end if;
                  P (Interior (K).I, Interior (K).J) := Point;
               end loop;
            end if;
            for K in Colour_New .. 3 loop
               if not Read_Values (C (K)) then
                  return False;
               end if;
            end loop;
            return True;
         end Read_Patch;

         --  Appends the patch's sixteen points and four corner colours to the mesh.
         procedure Append_Patch is
         begin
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
         end Append_Patch;
      begin
         while not Stop and then Pos < Total loop
            if not Read_Flag (Flag) or else (Flag /= 0 and then not Have) then
               Damaged;
               return;
            end if;
            if not Read_Patch then
               Damaged;
               return;
            end if;
            Align;
            if not Tensor then
               Interior_From_Coons;
            end if;
            Ensure (Byte_Count (Natural (Item.Mesh.Length) + Stride) * 8, Byte_Count (Stride));
            exit when Stop;
            Append_Patch;
            Prev := P;
            Prev_C := C;
            Have := True;
         end loop;
      end Patch_Mesh;

      --  The bit widths and the lattice row length; False after reporting.
      function Read_Layout return Boolean is
      begin
         if not Integer_Entry ("BitsPerCoordinate", [1, 2, 4, 8, 12, 16, 24, 32], 0, Coord_Bits)
           or else not Integer_Entry ("BitsPerComponent", [1, 2, 4, 8, 12, 16], 0, Comp_Bits)
         then
            return False;
         end if;
         if Kind = 5 then
            return Integer_Entry ("VerticesPerRow", [], 2, Per_Row);
         end if;
         return Integer_Entry ("BitsPerFlag", [2, 4, 8], 0, Flag_Bits);
      end Read_Layout;

      --  The decoded stream data (what remains of it when Keep_Partial allows a truncated stream).
      procedure Decode_Data is
      begin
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
      end Decode_Data;

      --  The vertices or patches of the shading type.
      procedure Read_Elements is
      begin
         case Kind is
            when 4 => Free_Form;
            when 5 => Lattice;
            when 6 => Patch_Mesh (Tensor => False);
            when others => Patch_Mesh (Tensor => True);
         end case;
      end Read_Elements;
   begin
      Base.Indexed := False;
      if Objects.Kind (Object) /= Objects.Stream_Object then
         Bad;
         return;
      end if;
      if not Read_Layout then
         return;
      end if;
      Decode_Data;
      if Result /= Success then
         return;
      end if;
      Read_Elements;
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

   --  The shading dictionary (of a stream for types 4 to 7) and its ShadingType.
   procedure Read_Type is
   begin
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
   end Read_Type;

   --  /ColorSpace, which an Indexed space may only be with a mesh of colour values.
   procedure Read_Space is
   begin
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
      end if;
   end Read_Space;

   --  Whether V is an array of two booleans.
   function Boolean_Pair return Boolean is
     (not (Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) /= 2
           or else Objects.Kind (Objects.Element (V, 1)) /= Objects.Boolean_Object
           or else Objects.Kind (Objects.Element (V, 2)) /= Objects.Boolean_Object));

   --  Axial and radial /Extend.
   procedure Read_Extend is
   begin
      Walk.Direct (Objects.Get (Dict, "Extend"), V, Result);
      if Result /= Success then
         return;
      end if;
      if not Boolean_Pair then
         Bad;
         return;
      end if;
      Item.Extend_Start := Objects.Boolean_Value (Objects.Element (V, 1));
      Item.Extend_End := Objects.Boolean_Value (Objects.Element (V, 2));
   end Read_Extend;

   --  Types 2 and 3: /Coords, /Domain and /Extend.
   procedure Read_Axis is
   begin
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
         Read_Extend;
      end if;
   end Read_Axis;

   --  Type 1: /Domain and /Matrix.
   procedure Read_Function_Domain is
   begin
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
   end Read_Function_Domain;

   --  /Background: one colour value (an index for an Indexed space).
   procedure Read_Background is
   begin
      if Item.Space.Indexed then
         if not Number_Array ("Background", 1, Values) then
            return;
         end if;
         Item.Background := CS.Lookup_Colour
           (Item.Space, Store,
            Natural (Long_Float'Max (0.0, Long_Float'Min (255.0, Long_Float'Rounding (Values (1))))));
         Item.Background_Values := CS.Index_Values
           (Item.Space, Natural (Long_Float'Max (0.0, Long_Float'Min (255.0, Long_Float'Rounding (Values (1))))));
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
            Item.Background_Values := Colour_Values;
         end;
      end if;
      Item.Has_Background := not Item.Space.No_Marks;
   end Read_Background;

   --  The entries of the shading type, then /BBox and /Background.
   procedure Read_Geometry is
   begin
      case Item.Kind is
         when Axial | Radial =>
            Read_Axis;
         when Function_Based =>
            Read_Function_Domain;
         when Triangles | Patches =>
            null;   --  read below, after the Function
      end case;
      if Result /= Success then
         return;
      end if;
      if Objects.Has_Key (Dict, "BBox") then
         if not Number_Array ("BBox", 4, Values) then
            return;
         end if;
         Item.Has_BBox := True;
         Item.BBox := Geometry.Normalize (Values (1), Values (2), Values (3), Values (4));
      end if;
      if Objects.Has_Key (Dict, "Background") then
         Read_Background;
      end if;
   end Read_Geometry;

   --  Types 4 to 7: /Decode, the colour tolerances and the mesh data.
   procedure Read_Mesh_Data is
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
      end if;
   end Read_Mesh_Data;
begin
   Item := (others => <>);
   Partial := False;
   Read_Type;
   if Result /= Success then
      return;
   end if;
   Read_Space;
   if Result /= Success then
      return;
   end if;
   N := CS.Value_Components (Item.Space);
   Read_Geometry;
   if Result /= Success then
      return;
   end if;
   if not Is_Mesh (Item) or else Item.Parametric then
      Parse_Function ((if Item.Kind = Function_Based then 2 else 1), N);
      if Result /= Success then
         return;
      end if;
   end if;
   if Is_Mesh (Item) then
      Read_Mesh_Data;
      if Result /= Success then
         return;
      end if;
   end if;
   Result := Success;
end Parse;
