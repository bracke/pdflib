with Ada.Environment_Variables;
with AUnit.Test_Cases;
with Pdflib.Testing.Test_Foundation;
with Pdflib.Testing.Test_Syntax;
with Pdflib.Testing.Test_Filters;
with Pdflib.Testing.Test_Fonts;
with Pdflib.Testing.Test_CJK_Fonts;
with Pdflib.Testing.Test_Boundaries;
with Pdflib.Testing.Test_Corpus;
with Pdflib.Testing.Test_Robustness;
with Pdflib.Testing.Test_Search;
with Pdflib.Testing.Test_Search_Compat;
with Pdflib.Testing.Test_Text;
with Pdflib.Testing.Test_Word_Breaks;
with Pdflib.Testing.Test_Structure;
with Pdflib.Testing.Test_Encryption;
with Pdflib.Testing.Test_Pages;
with Pdflib.Testing.Test_Content;
with Pdflib.Testing.Test_Render;
with Pdflib.Testing.Test_Images;
with Pdflib.Testing.Test_Navigation;
with Pdflib.Testing.Test_Annotation_Text;
with Pdflib.Testing.Test_Tasking;
with Pdflib.Testing.Test_Transparency;
with Pdflib.Testing.Test_Repair;
with Pdflib.Testing.Test_Optional_Content;
with Pdflib.Testing.Test_Output_Intents;
with Pdflib.Testing.Test_Overprint;
with Pdflib.Testing.Test_Signatures;
with Pdflib.Testing.Test_Annotation_Copies;
with Pdflib.Testing.Test_Saving_Repaired;
with Pdflib.Testing.Test_Annotation_Edits;
with Pdflib.Testing.Test_Annotation_Frames;
with Pdflib.Testing.Test_Page_Copies;
with Pdflib.Testing.Test_Protected_Copies;
with Pdflib.Testing.Test_Stamped_Copies;
with Pdflib.Testing.Test_Linearized_Copies;
with Pdflib.Testing.Test_Annotation_Exchange;
with Pdflib.Testing.Test_Redactions;
with Pdflib.Testing.Test_Compactions;
with Pdflib.Testing.Test_Flattenings;
with Pdflib.Testing.Test_Copying_Repaired;
with Pdflib.Testing.Test_Signing_Copies;
with Pdflib.Testing.Test_Form_Copies;
with Pdflib.Testing.Test_Attachments;
with Pdflib.Testing.Test_Media;
with Pdflib.Testing.Test_Drawings;

package body Pdflib.Testing.Suite is

   procedure Add (Suite : AUnit.Test_Suites.Access_Test_Suite; Item : AUnit.Test_Cases.Test_Case_Access) is
   begin
      Suite.Add_Test (Item);
   end Add;

   function All_Tests return AUnit.Test_Suites.Access_Test_Suite is
      Result : constant AUnit.Test_Suites.Access_Test_Suite := AUnit.Test_Suites.New_Suite;
   begin
      Add (Result, new Pdflib.Testing.Test_Foundation.Test);
      Add (Result, new Pdflib.Testing.Test_Syntax.Test);
      Add (Result, new Pdflib.Testing.Test_Filters.Test);
      Add (Result, new Pdflib.Testing.Test_Structure.Test);
      Add (Result, new Pdflib.Testing.Test_Encryption.Test);
      Add (Result, new Pdflib.Testing.Test_Repair.Test);
      Add (Result, new Pdflib.Testing.Test_Pages.Test);
      Add (Result, new Pdflib.Testing.Test_Content.Test);
      Add (Result, new Pdflib.Testing.Test_Render.Test);
      Add (Result, new Pdflib.Testing.Test_Fonts.Test);
      Add (Result, new Pdflib.Testing.Test_CJK_Fonts.Test);
      Add (Result, new Pdflib.Testing.Test_Text.Test);
      Add (Result, new Pdflib.Testing.Test_Search.Test);
      Add (Result, new Pdflib.Testing.Test_Search_Compat.Test);
      Add (Result, new Pdflib.Testing.Test_Word_Breaks.Test);
      Add (Result, new Pdflib.Testing.Test_Robustness.Test);
      Add (Result, new Pdflib.Testing.Test_Boundaries.Test);
      Add (Result, new Pdflib.Testing.Test_Corpus.Test);
      Add (Result, new Pdflib.Testing.Test_Images.Test);
      Add (Result, new Pdflib.Testing.Test_Transparency.Test);
      Add (Result, new Pdflib.Testing.Test_Output_Intents.Test);
      Add (Result, new Pdflib.Testing.Test_Overprint.Test);
      Add (Result, new Pdflib.Testing.Test_Signatures.Test);
      Add (Result, new Pdflib.Testing.Test_Annotation_Copies.Test);
      Add (Result, new Pdflib.Testing.Test_Saving_Repaired.Test);
      Add (Result, new Pdflib.Testing.Test_Annotation_Edits.Test);
      Add (Result, new Pdflib.Testing.Test_Annotation_Frames.Test);
      Add (Result, new Pdflib.Testing.Test_Page_Copies.Test);
      Add (Result, new Pdflib.Testing.Test_Protected_Copies.Test);
      Add (Result, new Pdflib.Testing.Test_Stamped_Copies.Test);
      Add (Result, new Pdflib.Testing.Test_Linearized_Copies.Test);
      Add (Result, new Pdflib.Testing.Test_Annotation_Exchange.Test);
      Add (Result, new Pdflib.Testing.Test_Redactions.Test);
      Add (Result, new Pdflib.Testing.Test_Compactions.Test);
      Add (Result, new Pdflib.Testing.Test_Flattenings.Test);
      Add (Result, new Pdflib.Testing.Test_Copying_Repaired.Test);
      Add (Result, new Pdflib.Testing.Test_Signing_Copies.Test);
      Add (Result, new Pdflib.Testing.Test_Form_Copies.Test);
      Add (Result, new Pdflib.Testing.Test_Attachments.Test);
      Add (Result, new Pdflib.Testing.Test_Media.Test);
      Add (Result, new Pdflib.Testing.Test_Drawings.Test);
      Add (Result, new Pdflib.Testing.Test_Navigation.Test);
      Add (Result, new Pdflib.Testing.Test_Optional_Content.Test);
      Add (Result, new Pdflib.Testing.Test_Annotation_Text.Test);
      Add (Result, new Pdflib.Testing.Test_Tasking.Test);
      if Ada.Environment_Variables.Value (Test_Foundation.Demonstration_Variable, "")
        = Test_Foundation.Demonstration_Value
      then
         Add (Result, new Pdflib.Testing.Test_Foundation.Failure_Demonstration);
      end if;
      return Result;
   end All_Tests;
end Pdflib.Testing.Suite;
