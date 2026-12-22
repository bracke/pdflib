with Ada.Containers.Vectors;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  PDF functions of types 0 (sampled), 2 (exponential) and 3 (stitching).
--
--  @description
--  Functions are parsed once into a Store and evaluated without further
--  document access. Parsing validates every entry: Domain (2 * m numbers,
--  ordered), Range (2 * n, ordered; required for type 0), and per type:
--  type 0 with 1 or 2 inputs and 1 .. 4 outputs, Size, BitsPerSample
--  (1, 2, 4, 8, 12, 16, 24, 32), Order 1 (Order 3 is Unsupported_Feature),
--  Encode, Decode and a sample table of at most Function_Samples values read
--  through the stream filters; type 2 with C0, C1 and N (a non-integral N
--  needs a non-negative domain, a negative N a domain excluding 0); type 3
--  with one input, ordered Bounds inside the Domain, Encode and subfunctions
--  of one input and equal output counts, nested at most Function_Depth.
--  Type 4 (PostScript calculator) functions are never parsed or run (§5):
--  Unsupported_Feature, whatever the options.
--
--  Evaluation clips inputs to the Domain and outputs to the Range; sampled
--  functions interpolate multilinearly between the neighbouring samples; a
--  stitching function uses subfunction i on [Bounds (i-1), Bounds (i)),
--  the last one on its closed interval, and the first one at Domain (0) when
--  Bounds (0) equals it.
package Pdflib.Internal.Functions is

   Max_Inputs  : constant := 2;
   Max_Outputs : constant := 4;

   type Function_Id is new Natural;
   No_Function : constant Function_Id := 0;

   type Value_Array is array (Positive range <>) of Long_Float;

   type Store is limited private;

   --  Parses a function object.
   --  @param Walk Traversal (accounting, references, stream data).
   --  @param Value The function (dictionary or stream, possibly a reference).
   --  @param Target Store receiving the function and its subfunctions.
   --  @param Inputs Required number of inputs.
   --  @param Outputs Required number of outputs, 0 for any (1 .. Max_Outputs).
   --  @param Id The parsed function.
   --  @param Result Success, Invalid_Document, Unsupported_Feature or a limit.
   procedure Parse
     (Walk    : in out Resolver.Traversal;
      Value   : Objects.Object;
      Target  : in out Store;
      Inputs  : Positive;
      Outputs : Natural;
      Id      : out Function_Id;
      Result  : out Status);

   --  Number of outputs of a parsed function.
   function Outputs (Source : Store; Id : Function_Id) return Positive
   with Pre => Id /= No_Function;

   --  Evaluates a function.
   --  @param Source The store.
   --  @param Id A function of Source.
   --  @param Input Input values (Input'Length = the function's inputs).
   --  @param Output Output values (Output'Length >= the function's outputs).
   procedure Evaluate (Source : Store; Id : Function_Id; Input : Value_Array; Output : out Value_Array)
   with Pre => Id /= No_Function;

   --  Bytes held by the store (for accounting).
   function Footprint (Source : Store) return Byte_Count;

private

   type Function_Kind is (Sampled, Exponential, Stitching);

   type Range_Array is array (1 .. Max_Outputs) of Long_Float;
   type Input_Array is array (1 .. Max_Inputs) of Long_Float;
   type Size_Array is array (1 .. Max_Inputs) of Positive;

   type Node is record
      Kind       : Function_Kind := Exponential;
      M          : Positive := 1;   --  inputs
      N          : Positive := 1;   --  outputs
      Domain_Lo  : Input_Array := [others => 0.0];
      Domain_Hi  : Input_Array := [others => 1.0];
      Has_Range  : Boolean := False;
      Range_Lo   : Range_Array := [others => 0.0];
      Range_Hi   : Range_Array := [others => 1.0];
      --  Sampled
      Size       : Size_Array := [others => 1];
      Max_Sample : Long_Float := 1.0;
      Encode_Lo  : Input_Array := [others => 0.0];
      Encode_Hi  : Input_Array := [others => 0.0];
      Decode_Lo  : Range_Array := [others => 0.0];
      Decode_Hi  : Range_Array := [others => 1.0];
      First      : Positive := 1;   --  first sample (Sampled) or bound/encode value (Stitching) in Floats
      --  Exponential
      C0         : Range_Array := [others => 0.0];
      C1         : Range_Array := [others => 1.0];
      Exponent   : Long_Float := 1.0;
      --  Stitching: K subfunctions at Ids (First_Id ..), K - 1 bounds then 2 * K
      --  encode values at Floats (First ..)
      K          : Natural := 0;
      First_Id   : Positive := 1;
   end record;

   package Node_Vectors is new Ada.Containers.Vectors (Positive, Node);
   package Float_Vectors is new Ada.Containers.Vectors (Positive, Long_Float);
   package Id_Vectors is new Ada.Containers.Vectors (Positive, Function_Id);

   type Store is limited record
      Nodes  : Node_Vectors.Vector;
      Floats : Float_Vectors.Vector;
      Ids    : Id_Vectors.Vector;
   end record;

end Pdflib.Internal.Functions;
