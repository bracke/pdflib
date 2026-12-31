with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Internal.Calculators;
with Pdflib.Internal.ICC;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  PDF functions of types 0 (sampled), 2 (exponential), 3 (stitching) and 4 (calculator).
--
--  @description
--  Functions are parsed once into a Store and evaluated without further
--  document access. Parsing validates every entry: Domain (2 * m numbers,
--  ordered), Range (2 * n, ordered; required for type 0), and per type:
--  type 0 with 1 .. 8 inputs and 1 .. 8 outputs, Size, BitsPerSample
--  (1, 2, 4, 8, 12, 16, 24, 32), Order 1 and 3 (cubic spline, Catmull-Rom, up to Max_Cubic_Inputs inputs),
--  Encode, Decode and a sample table of at most Function_Samples values read
--  through the stream filters; type 2 with C0, C1 and N (a non-integral N
--  needs a non-negative domain, a negative N a domain excluding 0); type 3
--  with one input, ordered Bounds inside the Domain, Encode and subfunctions
--  of one input and equal output counts, nested at most Function_Depth.
--  Type 4 (calculator) functions are compiled by Calculators into steps of a
--  closed table of arithmetic (SPECIFICATION D66); one that faults at the
--  ends or the middle of its Domain is refused. One that faults elsewhere
--  gives zeros, clipped to its Range.
--
--  Evaluation clips inputs to the Domain and outputs to the Range; sampled
--  functions interpolate multilinearly between the neighbouring samples; a
--  stitching function uses subfunction i on [Bounds (i-1), Bounds (i)),
--  the last one on its closed interval, and the first one at Domain (0) when
--  Bounds (0) equals it.
--
--  A function given by an indirect reference is parsed once per store and
--  per input and output count: parsing it again returns the same Id.
--
--  A store also keeps the ICC profiles of the colour spaces whose tints or
--  values it converts (Add_Profile), so a display list holds everything its
--  shadings need at render time.
--
--  It also numbers the spot colorants of the colour spaces it resolves, for
--  the overprint simulation (SPECIFICATION D33): the first Max_Spots distinct
--  colorant names other than Cyan, Magenta, Yellow, Black, All and None get a
--  plate each, with the sRGB appearance of their tints.
package Pdflib.Internal.Functions is

   Max_Inputs  : constant := 8;
   --  /Order 3 is honoured for at most this many inputs (4 ** 4 = 256 samples per
   --  output); a sampled function with more inputs interpolates linearly.
   Max_Cubic_Inputs : constant := 4;
   Max_Outputs : constant := 8;

   type Function_Id is new Natural;
   No_Function : constant Function_Id := 0;

   subtype Value_Array is Calculators.Value_Array;

   type Store is limited private;

   --  Parses a function object.
   --  @param Walk Traversal (accounting, references, stream data).
   --  @param Value The function (dictionary or stream, possibly a reference).
   --  @param Target Store receiving the function and its subfunctions.
   --  @param Inputs Required number of inputs (1 .. Max_Inputs).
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
      Result  : out Status)
   with Pre => Inputs <= Max_Inputs and then Outputs <= Max_Outputs;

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

   --  The work of one evaluation beside a table function's.
   --  @param Source The store.
   --  @param Id A function of Source, or No_Function.
   --  @return 0 for table functions, else the calculator steps in work units.
   function Extra_Cost (Source : Store; Id : Function_Id) return Byte_Count;

   --  Bytes held by the store (for accounting).
   function Footprint (Source : Store) return Byte_Count;

   --  A profile of a store, from 1; 0 for none.
   type Profile_Id is new Natural;

   No_Profile : constant Profile_Id := 0;

   --  The profile already kept for an indirect profile stream, or No_Profile.
   --  @param Source The store.
   --  @param Reference The stream's reference.
   --  @param Channels The components it was read for.
   --  @return The profile, or No_Profile.
   function Find_Profile (Source : Store; Reference : Objects.Reference; Channels : Positive) return Profile_Id;

   --  Keeps a usable profile.
   --  @param Target The store.
   --  @param Item The profile.
   --  @param Reference Its stream's reference, or (0, 0) for a direct stream.
   --  @param Id The kept profile.
   procedure Add_Profile
     (Target : in out Store; Item : ICC.Profile; Reference : Objects.Reference; Id : out Profile_Id);

   --  Converts device values with a kept profile to XYZ relative to D50.
   --  @param Source The store.
   --  @param Id A profile of Source.
   --  @param Values Its channel values.
   --  @param Which The rendering intent.
   --  @return The connection-space colour.
   function Profile_XYZ
     (Source : Store; Id : Profile_Id; Values : ICC.Channel_Values;
      Which  : ICC.Intent := ICC.Relative_Colorimetric) return ICC.XYZ
   with Pre => Id /= No_Profile;

   --  @param Source The store.
   --  @param Id A profile of Source.
   --  @return The cost of one conversion with it, in table reads.
   function Profile_Cost (Source : Store; Id : Profile_Id) return Positive
   with Pre => Id /= No_Profile;

   --  Makes a kept profile the one DeviceCMYK means in this store (the
   --  document's OutputIntent, SPECIFICATION D30).
   --  @param Target The store.
   --  @param Id A four-channel profile of Target, or No_Profile (naive DeviceCMYK).
   procedure Set_Device_CMYK (Target : in out Store; Id : Profile_Id);

   --  @param Source The store.
   --  @return The profile DeviceCMYK is converted with, or No_Profile.
   function Device_CMYK (Source : Store) return Profile_Id;

   --  Most spot colorants with a plate of their own (SPECIFICATION D33):
   --  every three plates cost the renderer a pass over the display list.
   Max_Spots : constant := 32;

   --  Steps of a sampled spot appearance: tint K / Appearance_Steps for K in 0 .. Appearance_Steps.
   Appearance_Steps : constant := 255;

   --  The sRGB appearance (red, green, blue) of a spot colorant at the sampled tints.
   type Spot_Appearance is array (0 .. Appearance_Steps, 1 .. 3) of Float;

   --  The plate of spot colorant Name, registered when new and a plate is free.
   --  @param Target The store.
   --  @param Name The colorant name.
   --  @param Plate Its plate, 1 .. Max_Spots; 0 when every plate holds another name.
   procedure Find_Spot (Target : in out Store; Name : String; Plate : out Natural);

   --  @param Source The store.
   --  @return The number of spot plates registered.
   function Spots (Source : Store) return Natural;

   --  @param Source The store.
   --  @param Plate A registered plate.
   --  @return Whether its appearance was set.
   function Has_Appearance (Source : Store; Plate : Positive) return Boolean
   with Pre => Plate <= Spots (Source);

   --  @param Source The store.
   --  @param Plate A registered plate.
   --  @return Its colorant name.
   function Spot_Name (Source : Store; Plate : Positive) return String
   with Pre => Plate <= Spots (Source);

   --  @param Source The store.
   --  @param Plate A registered plate.
   --  @return Its appearance (white at every tint when not set).
   function Appearance (Source : Store; Plate : Positive) return Spot_Appearance
   with Pre => Plate <= Spots (Source);

   --  Sets the appearance of a plate (its first definition wins).
   --  @param Target The store.
   --  @param Plate A registered plate.
   --  @param Table Its appearance.
   procedure Set_Appearance (Target : in out Store; Plate : Positive; Table : Spot_Appearance)
   with Pre => Plate <= Spots (Target);

   --  The sRGB appearance of a tint of a plate, linear between the samples;
   --  white for a plate without appearance.
   --  @param Source The store.
   --  @param Plate A registered plate.
   --  @param Tint The tint, clamped to [0, 1].
   --  @param Red Receives red.
   --  @param Green Receives green.
   --  @param Blue Receives blue.
   procedure Spot_Colour (Source : Store; Plate : Positive; Tint : Float; Red, Green, Blue : out Float)
   with Pre => Plate <= Spots (Source);

private

   type Function_Kind is (Sampled, Exponential, Stitching, Calculator);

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
      Cubic      : Boolean := False;   --  /Order 3 (cubic spline where a dimension has 4 or more samples)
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
      --  Calculator: its steps are Steps (First .. First + K - 1)
      Extra      : Natural := 0;   --  Extra_Cost
   end record;

   package Node_Vectors is new Ada.Containers.Vectors (Positive, Node);
   package Float_Vectors is new Ada.Containers.Vectors (Positive, Long_Float);
   package Id_Vectors is new Ada.Containers.Vectors (Positive, Function_Id);

   use type Objects.Object_Number;
   use type Objects.Generation_Number;

   --  A function parsed from an indirect object, with the counts it was parsed for.
   type Parsed_Key is record
      Number     : Objects.Object_Number := 0;
      Generation : Objects.Generation_Number := 0;
      Inputs     : Natural := 0;
      Outputs    : Natural := 0;
   end record;

   function "<" (Left, Right : Parsed_Key) return Boolean is
     (Left.Number < Right.Number
      or else (Left.Number = Right.Number
               and then (Left.Generation < Right.Generation
                         or else (Left.Generation = Right.Generation
                                  and then (Left.Inputs < Right.Inputs
                                            or else (Left.Inputs = Right.Inputs
                                                     and then Left.Outputs < Right.Outputs))))));

   package Parsed_Maps is new Ada.Containers.Ordered_Maps (Parsed_Key, Function_Id);

   package Profile_Vectors is new Ada.Containers.Vectors (Positive, ICC.Profile, ICC."=");
   package Profile_Maps is new Ada.Containers.Ordered_Maps (Parsed_Key, Profile_Id);

   --  A spot plate: its colorant name and appearance.
   type Spot is record
      Name    : Ada.Strings.Unbounded.Unbounded_String;
      Known   : Boolean := False;
      Samples : Spot_Appearance := [others => [others => 1.0]];
   end record;

   package Spot_Vectors is new Ada.Containers.Vectors (Positive, Spot);

   type Store is limited record
      Nodes    : Node_Vectors.Vector;
      Floats   : Float_Vectors.Vector;
      Ids      : Id_Vectors.Vector;
      Steps    : Calculators.Step_Vectors.Vector;   --  of the calculator functions
      Parsed   : Parsed_Maps.Map;          --  indirect functions already parsed
      Profiles : Profile_Vectors.Vector;   --  ICC profiles
      Read     : Profile_Maps.Map;         --  indirect profile streams already read
      Profile_Floats : Natural := 0;       --  entries the profiles hold
      CMYK     : Profile_Id := No_Profile; --  the profile DeviceCMYK means (OutputIntent)
      Plates   : Spot_Vectors.Vector;      --  spot colorants, by plate (SPECIFICATION D33)
   end record;

end Pdflib.Internal.Functions;
