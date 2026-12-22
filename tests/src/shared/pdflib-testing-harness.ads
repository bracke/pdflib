with Ada.Strings.Unbounded;
with Interfaces;
with Pdflib.Limits;

--  Drives one untrusted input through every public consumer path and checks
--  the robustness invariants of P15-02: no exception escapes, every result
--  is a status, a Success result carries no error diagnostic and a list
--  reported complete is complete, and once everything is closed the
--  context holds no live bytes and no operations. Used by tools/fuzz_pdf
--  and by the AUnit regression and sample tests. Public packages only.
package Pdflib.Testing.Harness is

   --  @field Passed Whether every invariant held.
   --  @field Message The first violation (with exception information).
   --  @field Digest A hash of every status and count seen, for determinism.
   --  @field Pages Pages exercised.
   --  @field Opened Whether the document opened.
   --  @field Built Display lists built (complete or not).
   --  @field Complete Display lists built complete.
   --  @field Glyphs Characters extracted.
   type Outcome is record
      Passed   : Boolean := True;
      Message  : Ada.Strings.Unbounded.Unbounded_String;
      Digest   : Interfaces.Unsigned_64 := 0;
      Pages    : Natural := 0;
      Opened   : Boolean := False;
      Built    : Natural := 0;
      Complete : Natural := 0;
      Glyphs   : Natural := 0;
   end record;

   --  Small, deterministic limits so hostile inputs stay cheap.
   function Fuzz_Profile return Limits.Limit_Profile;

   --  @param Data The input file bytes.
   --  @param Profile The limits for its context.
   --  @return What happened.
   function Exercise (Data : Byte_Array; Profile : Limits.Limit_Profile := Fuzz_Profile) return Outcome;

   --  As Exercise, but the document is opened from the file Path and, when
   --  Font_Directory is not empty, given that standard-font directory (the
   --  file audit of P15-02 checks which files these opens touch).
   --  @param Path A PDF file.
   --  @param Font_Directory A standard-14 substitute directory, or "".
   --  @param Profile Limits of the context.
   --  @return The outcome.
   function Exercise_File (Path : String; Font_Directory : String; Profile : Limits.Limit_Profile := Fuzz_Profile)
                           return Outcome;

   --  @param Text Octets as characters.
   --  @return The same octets.
   function To_Bytes (Text : String) return Byte_Array;

end Pdflib.Testing.Harness;
