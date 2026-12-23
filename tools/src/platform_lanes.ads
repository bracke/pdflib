--  The platform lanes of P15-05: which platform this gate runs on, and whether CI verified the others.
--
--  A lane is verified only by a recorded result, never inferred: for a platform other than this host,
--  the evidence is the pdflib CI workflow's job for that platform, on this exact commit, having
--  concluded with success.
package Platform_Lanes is

   type Platform is (Linux, Windows, MacOS);

   --  The platform this program runs on, or None when it is none of the three.
   type Host_Platform is (None, Linux, Windows, MacOS);

   function Host return Host_Platform;
   --  @return The platform this runs on: Windows by its directory separator, macOS by its system
   --  version file, Linux by /proc.

   function Name (Lane : Platform) return String;
   --  @param Lane A platform.
   --  @return Its name as the CI job names it: Linux, Windows or macOS.

   type Evidence (Length : Natural) is record
      Verified : Boolean := False;
      Detail   : String (1 .. Length);
   end record;
   --  @field Verified True when CI recorded a successful job for Lane on this commit.
   --  @field Detail What was found: the run and commit, or why the lane is not verified.

   function CI_Result (Root : String; Lane : Platform) return Evidence;
   --  Looks up, with the GitHub CLI, the pdflib CI run for the checked-out commit and its job
   --  "lane (<Name (Lane)>)". Not verified when gh or git is missing, inside CI itself, when tracked
   --  files differ from the commit, when no completed run exists for the commit, or when the job did
   --  not conclude with success.
   --  @param Root The repository root.
   --  @param Lane The platform to look up.
   --  @return The evidence.

end Platform_Lanes;
