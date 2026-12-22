with Ada.Strings.Unbounded;
with Pdflib.Diagnostics;

--  P15-02 directed adversarial cases: each input with the status and the
--  diagnostic it must produce, so unsupported, malformed, limit and
--  cancelled outcomes stay distinguishable.
package Pdflib.Testing.Directed is

   --  Where the expected outcome is observed.
   --  @value At_Open Opening the document.
   --  @value At_Build Building page 1 in Strict mode.
   type Stage is (At_Open, At_Build);

   type Case_Item is record
      Name     : Ada.Strings.Unbounded.Unbounded_String;
      Data     : Ada.Strings.Unbounded.Unbounded_String;   --  file octets
      Where    : Stage := At_Build;
      Expected : Status := Success;
      Id       : Diagnostics.Code := Diagnostics.No_Code;   --  must be reported (No_Code: any)
   end record;

   type Case_List is array (Positive range <>) of Case_Item;

   function Cases return Case_List;

end Pdflib.Testing.Directed;
