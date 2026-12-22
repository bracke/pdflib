--  @summary
--  Test-only record of the files the library opens.
--
--  @description
--  Every file pdflib opens goes through Sources.Open_File (a document by
--  Documents.Open_File, a standard-14 substitute from the caller's font
--  directory). While the audit is armed each path given to it is recorded
--  before the open is tried, whether or not the file exists. Tests open
--  hostile documents and check that nothing outside the trusted set was
--  tried. While unarmed a call is one atomic read. Like all of
--  Pdflib.Internal it is outside the public API.
package Pdflib.Internal.File_Audit is

   --  Starts recording; forgets earlier paths.
   procedure Arm;

   --  Stops recording; the paths stay readable.
   procedure Disarm;

   --  Called by Sources.Open_File with the path it is about to open.
   --  @param Path The path.
   procedure Record_Open (Path : String);

   --  @return Paths recorded since Arm.
   function Count return Natural;

   --  @param Index 1 .. Count.
   --  @return The Index-th path, in order of the calls.
   function Path (Index : Positive) return String
   with Pre => Index <= Count;

   --  @return Whether paths were dropped because Max_Paths were recorded.
   function Overflowed return Boolean;

   Max_Paths : constant := 4_096;

end Pdflib.Internal.File_Audit;
