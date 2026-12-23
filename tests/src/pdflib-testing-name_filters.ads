with AUnit.Test_Filters;
with AUnit.Tests;

--  @summary
--  Selects test routines whose name contains one of the command-line arguments.
--  @description
--  A test routine's name is its test case's name, " : ", then the routine's name, as the text
--  reporter prints it, for example
--  "P15 robustness and quality gates : P15-02 fuzz seeds pass every robustness invariant".
--  A routine is active when that name contains any of the patterns, ignoring letter case. With no
--  patterns every routine is active, so a plain run executes the whole suite.
package Pdflib.Testing.Name_Filters is

   --  A pattern, as given on the command line.
   type Pattern_Access is access constant String;

   --  The patterns.
   type Pattern_List is array (Positive range <>) of Pattern_Access;

   --  A filter over a list of patterns.
   --  @field Count The number of patterns.
   --  @field Patterns The patterns; none selects every routine.
   type Substring_Filter (Count : Natural) is new AUnit.Test_Filters.Test_Filter with record
      Patterns : Pattern_List (1 .. Count);
   end record;

   --  Whether T, a test routine, is selected by Filter; a selected routine is recorded for
   --  Selected_Any.
   --  @param Filter The filter.
   --  @param T The test.
   --  @return True when Filter has no patterns or T's name contains one of them, ignoring case.
   overriding function Is_Active
     (Filter : Substring_Filter;
      T : AUnit.Tests.Test'Class) return Boolean;

   --  A filter over the program's command-line arguments.
   --  @return The filter; it selects every routine when there are no arguments.
   function From_Command_Line return Substring_Filter;

   --  Whether Is_Active has selected any routine so far.
   --  @return True once a routine was selected.
   function Selected_Any return Boolean;

end Pdflib.Testing.Name_Filters;
