with Ada.Characters.Latin_1;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;
with Ada.Directories;
with GNAT.OS_Lib;
with Project_Tools.Processes;

package body Platform_Lanes is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;

   LF : constant Character := Ada.Characters.Latin_1.LF;

   function Host return Host_Platform is
   begin
      if GNAT.OS_Lib.Directory_Separator = '\' then
         return Windows;
      elsif Ada.Directories.Exists ("/System/Library/CoreServices/SystemVersion.plist") then
         return MacOS;
      elsif Ada.Directories.Exists ("/proc/version") then
         return Linux;
      else
         return None;
      end if;
   end Host;

   function Name (Lane : Platform) return String is
     (case Lane is
         when Linux => "Linux",
         when Windows => "Windows",
         when MacOS => "macOS");

   function Make (Verified : Boolean; Detail : String) return Evidence is
     (Length => Detail'Length, Verified => Verified, Detail => Detail);

   --  Text up to the first line break, without trailing carriage return or blanks.
   function First_Line (Text : String) return String is
      Last : Natural := Ada.Strings.Fixed.Index (Text, [LF]);
   begin
      Last := (if Last = 0 then Text'Last else Last - 1);
      return Ada.Strings.Fixed.Trim
        (Ada.Strings.Fixed.Trim (Text (Text'First .. Last), Ada.Strings.Both),
         Ada.Strings.Maps.Null_Set, Ada.Strings.Maps.To_Set (Ada.Characters.Latin_1.CR));
   end First_Line;

   function CI_Result (Root : String; Lane : Platform) return Evidence is
      Git : constant String := Processes.Locate_Command ("git");
      Gh  : constant String := Processes.Locate_Command ("gh");

      function Run (Program : String; Items : Processes.Argument_Items) return Processes.Captured_Process is
        (Processes.Capture ("platform lanes", Root, Program, Processes.Arguments (Items), Quiet => True));

      function A (Value : String) return Unbounded_String renames Processes.Argument;
   begin
      if Ada.Environment_Variables.Exists ("GITHUB_ACTIONS") then
         return Make (False, "this is a CI job; the lanes are checked from a checkout of the pushed commit");
      elsif Git = "" or else Gh = "" then
         return Make (False, "the GitHub CLI (gh) and git are needed to look up the CI result");
      end if;

      declare
         Changes : constant Processes.Captured_Process :=
           Run (Git, [A ("status"), A ("--porcelain"), A ("--untracked-files=no")]);
         Head : constant Processes.Captured_Process := Run (Git, [A ("rev-parse"), A ("HEAD")]);
         Commit : constant String := First_Line (To_String (Head.Output));
      begin
         if Changes.Status /= 0 or else Head.Status /= 0 or else Commit'Length /= 40 then
            return Make (False, "git could not name the checked-out commit");
         elsif Length (Changes.Output) > 0 then
            return Make (False, "tracked files differ from commit " & Commit (1 .. 7) & ", which CI did not test");
         end if;

         declare
            --  The id of the newest completed run of ci.yml for this commit.
            Runs : constant Processes.Captured_Process :=
              Run
                (Gh,
                 [A ("api"), A ("repos/{owner}/{repo}/actions/runs?head_sha=" & Commit), A ("--jq"),
                  A ("[.workflow_runs[] | select(.path == "".github/workflows/ci.yml"" and .status == ""completed"")]"
                     & " | sort_by(.created_at) | reverse | .[0] | select(. != null) | ""\(.id)""")]);
            Run_Id : constant String := First_Line (To_String (Runs.Output));
         begin
            if Runs.Status /= 0 then
               return Make (False, "gh could not query the CI runs (not logged in or offline?)");
            elsif Run_Id = "" then
               return Make (False, "no completed CI run for commit " & Commit (1 .. 7) & " (pushed?)");
            end if;

            declare
               Job_Name : constant String := "lane (" & Name (Lane) & ")";
               Jobs : constant Processes.Captured_Process :=
                 Run
                   (Gh,
                    [A ("api"), A ("repos/{owner}/{repo}/actions/runs/" & Run_Id & "/jobs"), A ("--jq"),
                     A (".jobs[] | select(.name == """ & Job_Name & """) | ""\(.conclusion)""")]);
               Conclusion : constant String := First_Line (To_String (Jobs.Output));
               Where : constant String := "CI run " & Run_Id & ", commit " & Commit (1 .. 7);
            begin
               if Jobs.Status /= 0 then
                  return Make (False, "gh could not read the jobs of " & Where);
               elsif Conclusion = "" then
                  return Make (False, Where & " has no job " & Job_Name);
               elsif Conclusion /= "success" then
                  return Make (False, Where & ": job " & Job_Name & " concluded " & Conclusion);
               else
                  return Make (True, Where & ": job " & Job_Name & " passed");
               end if;
            end;
         end;
      end;
   end CI_Result;

end Platform_Lanes;
