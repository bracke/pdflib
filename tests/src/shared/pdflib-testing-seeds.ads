with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Interfaces;

--  Seed documents and a deterministic mutator for P15-02 fuzzing.
--
--  A seed is a structural model (numbered objects, streams with their
--  decoded-or-encoded data, trailer additions) covering the parser, filters,
--  content operators, colour, shadings, patterns, transparency, images,
--  fonts, text, navigation, annotations, forms and optional content.
--  Mutations act on the model (tokens of dictionaries and content, bytes of
--  binary streams, whole objects), so the file stays indexable and the
--  mutation reaches deep code, and then optionally on the emitted bytes,
--  which also reach the cross-reference and repair paths. The structural
--  fixtures of Pdflib.Testing.Fixtures are byte-level seeds. Everything is
--  a pure function of the generator's 64-bit state.
package Pdflib.Testing.Seeds is

   use Ada.Strings.Unbounded;

   type Object_Item is record
      Number    : Positive := 1;
      Dict      : Unbounded_String;   --  without << >> for streams
      Data      : Unbounded_String;
      Is_Stream : Boolean := False;
      Binary    : Boolean := False;   --  stream data is not token text
   end record;

   package Object_Vectors is new Ada.Containers.Vectors (Positive, Object_Item);

   type Model is record
      Objects       : Object_Vectors.Vector;
      Trailer_Extra : Unbounded_String;
   end record;

   --  A one-page model: catalog 1, pages 2, page 3 with Resources and
   --  content stream 4.
   function Page (Resources : String; Content : String; Page_Extra : String := ""; Catalog_Extra : String := "")
                  return Model;

   procedure Add (Item : in out Model; Number : Positive; Text : String);

   procedure Add_Stream (Item : in out Model; Number : Positive; Dict : String; Data : String;
                         Binary : Boolean := False);

   --  Encoders for seed streams (octets as characters).
   function Flate (Data : String) return String;
   function JPEG (Size : Positive) return String;

   --  The structural seeds.
   Model_Count : constant := 9;

   function Seed (Index : Positive) return Model
   with Pre => Index <= Model_Count;

   --  The file of a model, with a classic cross-reference table.
   function Emit (Item : Model) return String;

   --  The byte-level seeds (structural fixtures).
   function Raw_Count return Positive;

   function Raw_Seed (Index : Positive) return String
   with Pre => Index <= Raw_Count;

   type Generator is private;

   --  @param G The generator.
   --  @param Seed Its starting state (any value; zero is remapped).
   procedure Reset (G : in out Generator; Seed : Interfaces.Unsigned_64);

   --  @param G The generator.
   --  @param Limit A positive bound.
   --  @return A value in 0 .. Limit - 1.
   function Below (G : in out Generator; Limit : Positive) return Natural;

   --  The next fuzz input: a mutated seed.
   --  @param G The generator.
   --  @return The file's octets.
   function Mutant (G : in out Generator) return String;

private

   type Generator is record
      State : Interfaces.Unsigned_64 := 16#9E37_79B9_7F4A_7C15#;
   end record;

end Pdflib.Testing.Seeds;
