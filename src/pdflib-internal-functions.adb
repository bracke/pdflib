with Ada.Numerics.Long_Elementary_Functions;
with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;

package body Pdflib.Internal.Functions is

   use type Objects.Object_Kind;
   use type Interfaces.Unsigned_64;
   use type Interfaces.Unsigned_8;

   package Math renames Ada.Numerics.Long_Elementary_Functions;

   Number_Ceiling : constant := 1.0E9;

   --  Calculator steps to a work unit.
   Steps_Per_Unit : constant := 16;

   function Interpolate (X, X0, X1, Y0, Y1 : Long_Float) return Long_Float is
     (if X1 = X0 then Y0 else Y0 + (X - X0) * (Y1 - Y0) / (X1 - X0));

   function Clip (X, Lo, Hi : Long_Float) return Long_Float is (Long_Float'Max (Lo, Long_Float'Min (Hi, X)));

   procedure Parse
     (Walk    : in out Resolver.Traversal;
      Value   : Objects.Object;
      Target  : in out Store;
      Inputs  : Positive;
      Outputs : Natural;
      Id      : out Function_Id;
      Result  : out Status)
   is
      Op : constant not null access Budgets.Operation := Walk.Op;

      procedure Bad is
      begin
         Op.Fail (Diagnostics.Function_Invalid, Invalid_Document, Result);
      end Bad;

      procedure Parse_One (Raw : Objects.Object; M : Positive; N_Wanted : Natural; Depth : Natural;
                           Item_Id : out Function_Id)
      is
         Object : Objects.Object;
         Dict   : Objects.Object;
         Item   : Node;
         V      : Objects.Object;

         --  Reads an array of exactly Length numbers into Values; False after reporting.
         function Numbers (Key : String; Length : Natural; Values : out Value_Array; Required : Boolean)
                           return Boolean
         is
         begin
            Values := [others => 0.0];
            Walk.Direct (Objects.Get (Dict, Key), V, Result);
            if Result /= Success then
               return False;
            end if;
            if Objects.Is_Null (V) then
               if Required then
                  Bad;
                  return False;
               end if;
               Result := Success;
               return True;
            end if;
            if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) /= Length then
               Bad;
               return False;
            end if;
            for K in 1 .. Length loop
               declare
                  E : constant Objects.Object := Objects.Element (V, K);
               begin
                  if not Objects.Is_Number (E) or else abs Objects.Number_Value (E) > Number_Ceiling then
                     Bad;
                     return False;
                  end if;
                  Values (Values'First + K - 1) := Objects.Number_Value (E);
               end;
            end loop;
            Result := Success;
            return True;
         end Numbers;

         function Present (Key : String) return Boolean is (Objects.Has_Key (Dict, Key));

         --  Whether a number is finite and within Number_Ceiling.
         function Bounded_Number (E : Objects.Object) return Boolean is
           (not (not Objects.Is_Number (E) or else abs Objects.Number_Value (E) > Number_Ceiling));

         --  The function object (within the nesting limit) and its dictionary.
         procedure Resolve_Dictionary is
         begin
            if Depth > Natural (Op.Profile.Function_Depth) then
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Op.Charge (64, Result);
            if Result /= Success then
               return;
            end if;
            Walk.Direct (Raw, Object, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Object) = Objects.Stream_Object then
               Dict := Objects.Stream_Dictionary (Object);
            elsif Objects.Kind (Object) = Objects.Dictionary_Object then
               Dict := Object;
            else
               Bad;
            end if;
         end Resolve_Dictionary;

         --  /FunctionType: 0 or 4 (streams), 2 or 3 (dictionaries).
         procedure Read_Type is
         begin
            Walk.Direct (Objects.Get (Dict, "FunctionType"), V, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (V) /= Objects.Integer_Object then
               Bad;
               return;
            end if;
            case Objects.Integer_Value (V) is
               when 0 =>
                  Item.Kind := Sampled;
               when 2 =>
                  Item.Kind := Exponential;
               when 3 =>
                  Item.Kind := Stitching;
               when 4 =>
                  Item.Kind := Calculator;
               when others =>
                  Bad;
                  return;
            end case;
            if (Item.Kind in Sampled | Calculator) = (Objects.Kind (Object) /= Objects.Stream_Object) then
               Bad;   --  types 0 and 4 are streams; types 2 and 3 are dictionaries
            end if;
         end Read_Type;

         --  Domain: M ordered pairs (one input unless sampled or a calculator).
         procedure Read_Domain is
            D : Value_Array (1 .. 2 * M);
         begin
            if not Numbers ("Domain", 2 * M, D, True) then
               return;
            end if;
            for K in 1 .. M loop
               Item.Domain_Lo (K) := D (2 * K - 1);
               Item.Domain_Hi (K) := D (2 * K);
               if Item.Domain_Lo (K) > Item.Domain_Hi (K) then
                  Bad;
                  return;
               end if;
            end loop;
            Item.M := M;
            if Item.Kind not in Sampled | Calculator and then M /= 1 then
               Bad;
            end if;
         end Read_Domain;

         --  The ordered pairs of a present Range array V.
         procedure Read_Range_Pairs is
            R : Value_Array (1 .. 2 * Item.N);
         begin
            if not Numbers ("Range", 2 * Item.N, R, True) then
               return;
            end if;
            for K in 1 .. Item.N loop
               Item.Range_Lo (K) := R (2 * K - 1);
               Item.Range_Hi (K) := R (2 * K);
               if Item.Range_Lo (K) > Item.Range_Hi (K) then
                  Bad;
                  return;
               end if;
            end loop;
            Item.Has_Range := True;
         end Read_Range_Pairs;

         --  Range: its length fixes the output count when present.
         procedure Read_Range is
         begin
            Walk.Direct (Objects.Get (Dict, "Range"), V, Result);
            if Result /= Success then
               return;
            end if;
            if not Objects.Is_Null (V) then
               if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) mod 2 /= 0
                 or else Objects.Length (V) not in 2 .. 2 * Max_Outputs
               then
                  Bad;
                  return;
               end if;
               Item.N := Objects.Length (V) / 2;
               Read_Range_Pairs;
            elsif Item.Kind in Sampled | Calculator then
               Bad;
            end if;
         end Read_Range;

         --  Type 2 output count: Range, else the length of C0 or C1, else 1.
         procedure Exponential_Count (C0_Present, C1_Present : Boolean; Count : out Natural) is
         begin
            Count := (if Item.Has_Range then Item.N else 1);
            if not Item.Has_Range and then (C0_Present or else C1_Present) then
               Walk.Direct (Objects.Get (Dict, (if C0_Present then "C0" else "C1")), V, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) not in 1 .. Max_Outputs then
                  Bad;
                  return;
               end if;
               Count := Objects.Length (V);
            end if;
         end Exponential_Count;

         --  The Count values of C0 or C1 (Key) into Into.
         procedure Read_Coefficients (Key : String; Count : Natural; Into : in out Range_Array) is
            Values : Value_Array (1 .. Count);
         begin
            if not Numbers (Key, Count, Values, True) then
               return;
            end if;
            for K in 1 .. Count loop
               Into (K) := Values (K);
            end loop;
         end Read_Coefficients;

         --  Type 2 /N: a bounded exponent defined over the whole domain.
         procedure Read_Exponent is
            N_Value : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Dict, "N"), N_Value, Result);
            if Result /= Success then
               return;
            end if;
            if not Objects.Is_Number (N_Value) or else abs Objects.Number_Value (N_Value) > 1.0E3 then
               Bad;
               return;
            end if;
            Item.Exponent := Objects.Number_Value (N_Value);
            if Item.Exponent /= Long_Float'Floor (Item.Exponent) and then Item.Domain_Lo (1) < 0.0 then
               Bad;   --  non-integral exponent of a negative input
               return;
            end if;
            if Item.Exponent < 0.0 and then Item.Domain_Lo (1) <= 0.0 and then Item.Domain_Hi (1) >= 0.0 then
               Bad;   --  negative exponent at 0
            end if;
         end Read_Exponent;

         --  Type 2: exponential interpolation between C0 and C1.
         procedure Parse_Exponential is
            C0_Present : constant Boolean := Present ("C0");
            C1_Present : constant Boolean := Present ("C1");
            Count      : Natural;
         begin
            Exponential_Count (C0_Present, C1_Present, Count);
            if Result /= Success then
               return;
            end if;
            Item.N := Count;
            Item.C0 := [others => 0.0];
            Item.C1 := [others => 1.0];
            if C0_Present then
               Read_Coefficients ("C0", Count, Item.C0);
               if Result /= Success then
                  return;
               end if;
            end if;
            if C1_Present then
               Read_Coefficients ("C1", Count, Item.C1);
               if Result /= Success then
                  return;
               end if;
            end if;
            Read_Exponent;
         end Parse_Exponential;

         --  Type 3 /Bounds: K - 1 increasing values inside the domain, appended to the floats.
         procedure Read_Bounds (Bounds : Objects.Object; K : Natural) is
            Previous : Long_Float := Item.Domain_Lo (1);
         begin
            for J in 1 .. K - 1 loop
               declare
                  B : constant Objects.Object := Objects.Element (Bounds, J);
               begin
                  if not Objects.Is_Number (B) then
                     Bad;
                     return;
                  end if;
                  --  Bounds are increasing inside the domain; the first
                  --  may equal Domain (0) (a degenerate first interval).
                  if Objects.Number_Value (B) < Previous
                    or else (J > 1 and then Objects.Number_Value (B) <= Previous)
                    or else Objects.Number_Value (B) > Item.Domain_Hi (1)
                  then
                     Bad;
                     return;
                  end if;
                  Previous := Objects.Number_Value (B);
                  Target.Floats.Append (Previous);
               end;
            end loop;
         end Read_Bounds;

         --  Type 3 /Encode: 2 * K bounded numbers, appended to the floats.
         procedure Read_Encode (Enc : Objects.Object; K : Natural) is
         begin
            for J in 1 .. 2 * K loop
               declare
                  E : constant Objects.Object := Objects.Element (Enc, J);
               begin
                  if not Bounded_Number (E) then
                     Bad;
                     return;
                  end if;
                  Target.Floats.Append (Objects.Number_Value (E));
               end;
            end loop;
         end Read_Encode;

         --  Subfunctions: parsed first, then their ids stored contiguously; all have N_Sub outputs.
         procedure Parse_Subfunctions (Subs : Objects.Object; K : Natural; N_Sub : in out Natural) is
            Sub_Ids : array (1 .. K) of Function_Id;
         begin
            for J in 1 .. K loop
               Parse_One (Objects.Element (Subs, J), 1, N_Sub, Depth + 1, Sub_Ids (J));
               if Result /= Success then
                  return;
               end if;
               if N_Sub = 0 then
                  N_Sub := Target.Nodes (Positive (Sub_Ids (J))).N;
               elsif Target.Nodes (Positive (Sub_Ids (J))).N /= N_Sub then
                  Bad;
                  return;
               end if;
            end loop;
            Item.First_Id := Natural (Target.Ids.Length) + 1;
            for J in 1 .. K loop
               Item.Extra := Natural'Max (Item.Extra, Target.Nodes (Positive (Sub_Ids (J))).Extra);
               Target.Ids.Append (Sub_Ids (J));
            end loop;
         end Parse_Subfunctions;

         --  Whether /Bounds and /Encode are arrays of K - 1 and 2 * K entries.
         function Stitching_Arrays (Bounds, Enc : Objects.Object; K : Natural) return Boolean is
           (not (Objects.Kind (Bounds) /= Objects.Array_Object or else Objects.Length (Bounds) /= K - 1
                 or else Objects.Kind (Enc) /= Objects.Array_Object or else Objects.Length (Enc) /= 2 * K));

         --  Type 3: stitching of K one-input subfunctions.
         procedure Parse_Stitching is
            Subs   : Objects.Object;
            K      : Natural;
            Bounds : Objects.Object;
            Enc    : Objects.Object;
            N_Sub  : Natural := (if Item.Has_Range then Item.N else N_Wanted);
         begin
            Walk.Direct (Objects.Get (Dict, "Functions"), Subs, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Subs) /= Objects.Array_Object or else Objects.Length (Subs) = 0 then
               Bad;
               return;
            end if;
            K := Objects.Length (Subs);
            if K > Natural (Op.Profile.Container_Entries) then
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Walk.Direct (Objects.Get (Dict, "Bounds"), Bounds, Result);
            if Result /= Success then
               return;
            end if;
            Walk.Direct (Objects.Get (Dict, "Encode"), Enc, Result);
            if Result /= Success then
               return;
            end if;
            if not Stitching_Arrays (Bounds, Enc, K) then
               Bad;
               return;
            end if;
            Item.K := K;
            Item.First := Natural (Target.Floats.Length) + 1;
            Read_Bounds (Bounds, K);
            if Result /= Success then
               return;
            end if;
            Read_Encode (Enc, K);
            if Result /= Success then
               return;
            end if;
            Parse_Subfunctions (Subs, K, N_Sub);
            if Result /= Success then
               return;
            end if;
            Item.N := N_Sub;
         end Parse_Stitching;

         --  Type 0 /Size: M positive integral sizes within the sample limit; Total is the sample count.
         procedure Read_Sizes (Total : in out Long_Long_Integer) is
            Sizes : Value_Array (1 .. M);
         begin
            if not Numbers ("Size", M, Sizes, True) then
               return;
            end if;
            for K in 1 .. M loop
               if Sizes (K) < 1.0 or else Sizes (K) /= Long_Float'Floor (Sizes (K)) then
                  Bad;
                  return;
               end if;
               if Sizes (K) > Long_Float (Op.Profile.Function_Samples) then
                  Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
                  return;
               end if;
               Item.Size (K) := Positive (Sizes (K));
               Total := Total * Long_Long_Integer (Item.Size (K));
            end loop;
            Total := Total * Long_Long_Integer (Item.N);
            if Total > Long_Long_Integer (Op.Profile.Function_Samples) then
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            end if;
         end Read_Sizes;

         --  Type 0 /BitsPerSample and /Order.
         procedure Read_Sample_Format (BPS : out Objects.Object) is
            Order : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Dict, "BitsPerSample"), BPS, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (BPS) /= Objects.Integer_Object
              or else Objects.Integer_Value (BPS) not in 1 | 2 | 4 | 8 | 12 | 16 | 24 | 32
            then
               Bad;
               return;
            end if;
            Walk.Direct (Objects.Get (Dict, "Order"), Order, Result);
            if Result /= Success then
               return;
            end if;
            if not Objects.Is_Null (Order) then
               if Objects.Kind (Order) /= Objects.Integer_Object
                 or else Objects.Integer_Value (Order) not in 1 | 3
               then
                  Bad;
                  return;
               end if;
               Item.Cubic := Objects.Integer_Value (Order) = 3 and then Item.M <= Max_Cubic_Inputs;
            end if;
         end Read_Sample_Format;

         --  Type 0 /Encode and /Decode, defaulting to the sample grid and the range.
         procedure Read_Sample_Mapping is
            Encode : Value_Array (1 .. 2 * M);
            Decode : Value_Array (1 .. 2 * Item.N);
         begin
            if not Numbers ("Encode", 2 * M, Encode, False) then
               return;
            end if;
            if not Present ("Encode") then
               for K in 1 .. M loop
                  Encode (2 * K - 1) := 0.0;
                  Encode (2 * K) := Long_Float (Item.Size (K) - 1);
               end loop;
            end if;
            if not Numbers ("Decode", 2 * Item.N, Decode, False) then
               return;
            end if;
            if not Present ("Decode") then
               for K in 1 .. Item.N loop
                  Decode (2 * K - 1) := Item.Range_Lo (K);
                  Decode (2 * K) := Item.Range_Hi (K);
               end loop;
            end if;
            for K in 1 .. M loop
               Item.Encode_Lo (K) := Encode (2 * K - 1);
               Item.Encode_Hi (K) := Encode (2 * K);
            end loop;
            for K in 1 .. Item.N loop
               Item.Decode_Lo (K) := Decode (2 * K - 1);
               Item.Decode_Hi (K) := Decode (2 * K);
            end loop;
         end Read_Sample_Mapping;

         --  Type 0 samples: Total values of Bits bits from the decoded stream Data, appended to the floats.
         procedure Read_Samples (Data : Byte_Buffers.Owned; Bits : Positive; Total : Long_Long_Integer) is
            Needed : constant Long_Long_Integer := (Total * Long_Long_Integer (Bits) + 7) / 8;
            Bytes  : constant Byte_Array_Access := Byte_Buffers.Data (Data);
            Pos    : Long_Long_Integer := 0;   --  bit position
         begin
            if Long_Long_Integer (Byte_Buffers.Length (Data)) < Needed then
               Bad;   --  too few samples
               return;
            end if;
            Op.Reserve_Work (Byte_Count (Total) * 8, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Op.Release_Work (Byte_Count (Total) * 8);
            Item.Max_Sample := 2.0 ** Bits - 1.0;
            Item.First := Natural (Target.Floats.Length) + 1;
            for S in 1 .. Total loop
               declare
                  Sample : Interfaces.Unsigned_64 := 0;
               begin
                  for B in 1 .. Bits loop
                     declare
                        Byte_Index : constant Natural := Natural (Pos / 8);
                        Bit        : constant Natural := 7 - Natural (Pos mod 8);
                        Current    : constant Byte := Bytes (Bytes'First + Byte_Index);
                     begin
                        Sample := Interfaces.Shift_Left (Sample, 1)
                          or Interfaces.Unsigned_64 (Interfaces.Shift_Right (Current, Bit) and 1);
                     end;
                     Pos := Pos + 1;
                  end loop;
                  Target.Floats.Append (Long_Float (Sample));
               end;
               if S mod 4096 = 0 then
                  Op.Charge (4096, Result);
                  if Result /= Success then
                     return;
                  end if;
               end if;
            end loop;
         end Read_Samples;

         --  Type 0: a sampled function.
         procedure Parse_Sampled is
            BPS   : Objects.Object;
            Total : Long_Long_Integer := 1;
            Data  : Byte_Buffers.Owned;
         begin
            Read_Sizes (Total);
            if Result /= Success then
               return;
            end if;
            Read_Sample_Format (BPS);
            if Result /= Success then
               return;
            end if;
            Read_Sample_Mapping;
            if Result /= Success then
               return;
            end if;
            Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Object, Data, Result);
            if Result /= Success then
               return;
            end if;
            Read_Samples (Data, Positive (Objects.Integer_Value (BPS)), Total);
         end Parse_Sampled;

         --  Type 4: compiled, then tried at the low end, the middle and the high end of its Domain.
         procedure Parse_Calculator is
            use type Calculators.Outcome;
            Data    : Byte_Buffers.Owned;
            Outcome : Calculators.Outcome := Calculators.Malformed;
            Input   : Value_Array (1 .. M);
            Output  : Value_Array (1 .. Item.N);
            Valid   : Boolean;
         begin
            Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Object, Data, Result);
            if Result /= Success then
               return;
            end if;
            Op.Charge (Byte_Count (Byte_Buffers.Length (Data)), Result);
            if Result /= Success then
               return;
            end if;
            Item.First := Natural (Target.Steps.Length) + 1;
            if Byte_Buffers.Length (Data) > 0 then
               declare
                  Bytes : constant Byte_Array_Access := Byte_Buffers.Data (Data);
               begin
                  Calculators.Compile
                    (Bytes (Bytes'First .. Bytes'First + Byte_Buffers.Length (Data) - 1), Target.Steps, Outcome);
               end;
            end if;
            if Outcome = Calculators.Too_Large then
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            elsif Outcome /= Calculators.Compiled then
               Bad;
               return;
            end if;
            Item.K := Natural (Target.Steps.Length) - Item.First + 1;
            Item.Extra := Item.K / Steps_Per_Unit + 1;
            Op.Charge (3 * Byte_Count (Item.Extra), Result);
            if Result /= Success then
               return;
            end if;
            for Place in 0 .. 2 loop
               for J in Input'Range loop
                  Input (J) := Interpolate (Long_Float (Place), 0.0, 2.0, Item.Domain_Lo (J), Item.Domain_Hi (J));
               end loop;
               Calculators.Run (Target.Steps, Item.First, Item.First + Item.K - 1, Input, Output, Valid);
               if not Valid then
                  Bad;
                  return;
               end if;
            end loop;
         end Parse_Calculator;
      begin
         Item_Id := No_Function;
         Resolve_Dictionary;
         if Result /= Success then
            return;
         end if;
         Read_Type;
         if Result /= Success then
            return;
         end if;
         Read_Domain;
         if Result /= Success then
            return;
         end if;
         Read_Range;
         if Result /= Success then
            return;
         end if;
         case Item.Kind is
            when Exponential =>
               Parse_Exponential;
            when Stitching =>
               Parse_Stitching;
            when Sampled =>
               Parse_Sampled;
            when Calculator =>
               Parse_Calculator;
         end case;
         if Result /= Success then
            return;
         end if;
         if N_Wanted /= 0 and then Item.N /= N_Wanted then
            Bad;
            return;
         end if;
         Target.Nodes.Append (Item);
         Item_Id := Function_Id (Target.Nodes.Length);
         Result := Success;
      end Parse_One;
      Key : Parsed_Key;
   begin
      if Objects.Kind (Value) = Objects.Reference_Object then
         Key := (Objects.Reference_Value (Value).Number, Objects.Reference_Value (Value).Generation, Inputs, Outputs);
         if Target.Parsed.Contains (Key) then
            Id := Target.Parsed.Element (Key);   --  parsed once per store
            Result := Success;
            return;
         end if;
      end if;
      Parse_One (Value, Inputs, Outputs, 0, Id);
      if Result /= Success then
         Id := No_Function;
      elsif Objects.Kind (Value) = Objects.Reference_Object then
         Target.Parsed.Insert (Key, Id);
      end if;
   end Parse;

   function Outputs (Source : Store; Id : Function_Id) return Positive is (Source.Nodes (Positive (Id)).N);

   procedure Evaluate (Source : Store; Id : Function_Id; Input : Value_Array; Output : out Value_Array) is
      Item : constant Node := Source.Nodes (Positive (Id));
      X    : Value_Array (1 .. Max_Inputs) := [others => 0.0];

      --  Type 2: C0 + X ** N * (C1 - C0).
      procedure Exponential_Value is
         P : constant Long_Float :=
           (if Item.Exponent = 1.0 then X (1)
            elsif X (1) = 0.0 then (if Item.Exponent = 0.0 then 1.0 else 0.0)
            elsif Item.Exponent = Long_Float'Floor (Item.Exponent) and then X (1) < 0.0 then
              (if Long_Long_Integer (Item.Exponent) mod 2 = 0 then Math."**" (abs X (1), Item.Exponent)
               else -Math."**" (abs X (1), Item.Exponent))
            else Math."**" (X (1), Item.Exponent));
      begin
         for J in 1 .. Item.N loop
            Output (Output'First + J - 1) := Item.C0 (J) + P * (Item.C1 (J) - Item.C0 (J));
         end loop;
      end Exponential_Value;

      --  Type 3: the subfunction of the interval holding X, at X encoded into its domain.
      procedure Stitched_Value is
         Index : Positive := Item.K;
         Lo    : Long_Float := Item.Domain_Lo (1);
         Hi    : Long_Float := Item.Domain_Hi (1);
      begin
         for J in 1 .. Item.K - 1 loop
            if X (1) < Source.Floats (Item.First + J - 1) then
               Index := J;
               exit;
            end if;
         end loop;
         --  The first function owns Domain (0) when Bounds (0) equals it.
         if Item.K > 1 and then X (1) = Item.Domain_Lo (1) and then Source.Floats (Item.First) = X (1) then
            Index := 1;
         end if;
         if Index > 1 then
            Lo := Source.Floats (Item.First + Index - 2);
         end if;
         if Index < Item.K then
            Hi := Source.Floats (Item.First + Index - 1);
         end if;
         declare
            Enc_Base : constant Positive := Item.First + Item.K - 1 + 2 * (Index - 1);
            Mapped   : constant Long_Float :=
              Interpolate (X (1), Lo, Hi, Source.Floats (Enc_Base), Source.Floats (Enc_Base + 1));
         begin
            Evaluate (Source, Source.Ids (Item.First_Id + Index - 1), [1 => Mapped], Output);
         end;
      end Stitched_Value;

      --  Type 0: multilinear interpolation in the sample grid, or with /Order 3 a
      --  separable cubic spline (Catmull-Rom: the curve through the samples whose
      --  tangent at a sample is half the difference of its neighbours; an end sample
      --  is its own outer neighbour) in every dimension with at least 4 samples.
      procedure Sampled_Value is
         E     : Input_Array := [others => 0.0];
         Lo    : array (1 .. Max_Inputs) of Natural := [others => 0];
         Frac  : Input_Array := [others => 0.0];
         Value : Range_Array := [others => 0.0];
         --  Per dimension the weights of the samples Lo - 1 .. Lo + 2 (offsets -1 .. 2).
         W     : array (1 .. Max_Inputs, -1 .. 2) of Long_Float := [others => [others => 0.0]];

         function Sample_At (Indices : Size_Array; Channel : Positive) return Long_Float is
            Offset : Natural := 0;
            Stride : Natural := 1;
         begin
            for K in 1 .. Item.M loop
               Offset := Offset + (Indices (K) - 1) * Stride;
               Stride := Stride * Item.Size (K);
            end loop;
            return Source.Floats (Item.First + Offset * Item.N + Channel - 1);
         end Sample_At;

         --  Neighbours per dimension: 4 (offsets -1 .. 2) for a cubic function, else 2
         --  (offsets 0 .. 1).
         Base  : constant Positive := (if Item.Cubic then 4 else 2);
         Shift : constant Natural := (if Item.Cubic then 1 else 0);

         --  The weight and the 1-based sample indices of one neighbour; Corner
         --  holds a base-Base digit per dimension, offset D - Shift for digit D.
         procedure Neighbour (Corner : Natural; Weight : out Long_Float; Indices : out Size_Array) is
            Rest : Natural := Corner;
         begin
            Weight := 1.0;
            Indices := [others => 1];
            for K in 1 .. Item.M loop
               declare
                  Offset : constant Integer := Rest mod Base - Shift;
               begin
                  Weight := Weight * W (K, Offset);
                  Indices (K) := Integer'Max (0, Integer'Min (Lo (K) + Offset, Item.Size (K) - 1)) + 1;
               end;
               Rest := Rest / Base;
            end loop;
         end Neighbour;

         --  Output J: the weighted sum over the Base^M neighbours (in a linear
         --  dimension of a cubic function two of the four weights are zero), decoded.
         function Channel_Value (J : Positive) return Long_Float is
            Sum     : Long_Float := 0.0;
            Weight  : Long_Float;
            Indices : Size_Array;
         begin
            for Corner in 0 .. Base ** Item.M - 1 loop
               Neighbour (Corner, Weight, Indices);
               if Weight /= 0.0 then
                  Sum := Sum + Weight * Sample_At (Indices, J);
               end if;
            end loop;
            return Interpolate (Sum, 0.0, Item.Max_Sample, Item.Decode_Lo (J), Item.Decode_Hi (J));
         end Channel_Value;

         --  The weights of dimension K at fraction T.
         procedure Set_Weights (K : Positive; T : Long_Float) is
         begin
            if Item.Cubic and then Item.Size (K) >= 4 then
               W (K, -1) := (-T * T * T + 2.0 * T * T - T) / 2.0;
               W (K, 0) := (3.0 * T * T * T - 5.0 * T * T + 2.0) / 2.0;
               W (K, 1) := (-3.0 * T * T * T + 4.0 * T * T + T) / 2.0;
               W (K, 2) := (T * T * T - T * T) / 2.0;
            else
               W (K, 0) := 1.0 - T;
               W (K, 1) := T;
            end if;
         end Set_Weights;
      begin
         for K in 1 .. Item.M loop
            E (K) := Clip (Interpolate (X (K), Item.Domain_Lo (K), Item.Domain_Hi (K), Item.Encode_Lo (K),
                                        Item.Encode_Hi (K)),
                           0.0, Long_Float (Item.Size (K) - 1));
            Lo (K) := Natural (Long_Float'Floor (E (K)));
            if Lo (K) >= Item.Size (K) - 1 then
               Lo (K) := Natural'Max (0, Item.Size (K) - 2);
            end if;
            Frac (K) := E (K) - Long_Float (Lo (K));
            if Item.Size (K) = 1 then
               Lo (K) := 0;
               Frac (K) := 0.0;
            end if;
            Set_Weights (K, Frac (K));
         end loop;
         for J in 1 .. Item.N loop
            Value (J) := Channel_Value (J);
         end loop;
         for J in 1 .. Item.N loop
            Output (Output'First + J - 1) := Value (J);
         end loop;
      end Sampled_Value;
   begin
      Output := [others => 0.0];
      for K in 1 .. Item.M loop
         X (K) := Clip (Input (Input'First + K - 1), Item.Domain_Lo (K), Item.Domain_Hi (K));
      end loop;
      case Item.Kind is
         when Exponential =>
            Exponential_Value;
         when Stitching =>
            Stitched_Value;
         when Sampled =>
            Sampled_Value;
         when Calculator =>
            declare
               Valid : Boolean;
            begin
               Calculators.Run (Source.Steps, Item.First, Item.First + Item.K - 1, X (1 .. Item.M),
                                Output (Output'First .. Output'First + Item.N - 1), Valid);
               if not Valid then
                  Output := [others => 0.0];
               end if;
            end;
      end case;
      if Item.Has_Range then
         for J in 1 .. Item.N loop
            Output (Output'First + J - 1) := Clip (Output (Output'First + J - 1), Item.Range_Lo (J), Item.Range_Hi (J));
         end loop;
      end if;
   end Evaluate;

   function Extra_Cost (Source : Store; Id : Function_Id) return Byte_Count is
     (if Id = No_Function then 0 else Byte_Count (Source.Nodes (Positive (Id)).Extra));

   function Footprint (Source : Store) return Byte_Count is
     (Byte_Count (Source.Nodes.Length) * 512 + Byte_Count (Source.Floats.Length) * 8
      + Byte_Count (Source.Ids.Length) * 8 + Byte_Count (Source.Steps.Length) * 24
      + Byte_Count (Source.Profiles.Length) * 1_024
      + Byte_Count (Source.Profile_Floats) * 8 + Byte_Count (Source.Plates.Length) * 4_096);

   function Find_Profile (Source : Store; Reference : Objects.Reference; Channels : Positive) return Profile_Id is
      Key : constant Parsed_Key := (Reference.Number, Reference.Generation, Channels, 0);
   begin
      if Reference.Number /= 0 and then Source.Read.Contains (Key) then
         return Source.Read.Element (Key);
      end if;
      return No_Profile;
   end Find_Profile;

   procedure Add_Profile
     (Target : in out Store; Item : ICC.Profile; Reference : Objects.Reference; Id : out Profile_Id) is
   begin
      Target.Profiles.Append (Item);
      Target.Profile_Floats := Target.Profile_Floats + ICC.Size (Item);
      Id := Profile_Id (Target.Profiles.Length);
      if Reference.Number /= 0 then
         Target.Read.Include ((Reference.Number, Reference.Generation, ICC.Channels (Item), 0), Id);
      end if;
   end Add_Profile;

   function Profile_XYZ
     (Source : Store; Id : Profile_Id; Values : ICC.Channel_Values;
      Which  : ICC.Intent := ICC.Relative_Colorimetric) return ICC.XYZ is
     (ICC.To_XYZ (Source.Profiles (Positive (Id)), Values, Which));

   function Profile_Cost (Source : Store; Id : Profile_Id) return Positive is
     (ICC.Cost (Source.Profiles (Positive (Id))));

   procedure Set_Device_CMYK (Target : in out Store; Id : Profile_Id) is
   begin
      pragma Assert (Id = No_Profile or else ICC.Channels (Target.Profiles (Positive (Id))) = 4);
      Target.CMYK := Id;
   end Set_Device_CMYK;

   function Device_CMYK (Source : Store) return Profile_Id is (Source.CMYK);

   procedure Find_Spot (Target : in out Store; Name : String; Plate : out Natural) is
      use type Ada.Strings.Unbounded.Unbounded_String;
   begin
      for K in 1 .. Natural (Target.Plates.Length) loop
         if Target.Plates (K).Name = Name then
            Plate := K;
            return;
         end if;
      end loop;
      if Natural (Target.Plates.Length) >= Max_Spots then
         Plate := 0;
         return;
      end if;
      Target.Plates.Append (Spot'(Name => Ada.Strings.Unbounded.To_Unbounded_String (Name), others => <>));
      Plate := Natural (Target.Plates.Length);
   end Find_Spot;

   function Spots (Source : Store) return Natural is (Natural (Source.Plates.Length));

   function Has_Appearance (Source : Store; Plate : Positive) return Boolean is (Source.Plates (Plate).Known);

   function Spot_Name (Source : Store; Plate : Positive) return String is
     (Ada.Strings.Unbounded.To_String (Source.Plates (Plate).Name));

   function Appearance (Source : Store; Plate : Positive) return Spot_Appearance is (Source.Plates (Plate).Samples);

   procedure Set_Appearance (Target : in out Store; Plate : Positive; Table : Spot_Appearance) is
   begin
      if not Target.Plates (Plate).Known then
         Target.Plates.Reference (Plate).Samples := Table;
         Target.Plates.Reference (Plate).Known := True;
      end if;
   end Set_Appearance;

   procedure Spot_Colour (Source : Store; Plate : Positive; Tint : Float; Red, Green, Blue : out Float) is
      Item : Spot renames Source.Plates.Constant_Reference (Plate);
      T    : constant Float := Float'Max (0.0, Float'Min (1.0, Tint)) * Float (Appearance_Steps);
      Low  : constant Natural := Natural'Min (Appearance_Steps - 1, Natural (Float'Floor (T)));
      F    : constant Float := T - Float (Low);

      function Mix (Channel : Positive) return Float is
        ((1.0 - F) * Item.Samples (Low, Channel) + F * Item.Samples (Low + 1, Channel));
   begin
      Red := Mix (1);
      Green := Mix (2);
      Blue := Mix (3);
   end Spot_Colour;

end Pdflib.Internal.Functions;
