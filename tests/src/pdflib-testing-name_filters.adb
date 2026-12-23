with Ada.Characters.Handling;
with Ada.Command_Line;
with Ada.Strings.Fixed;
with AUnit.Simple_Test_Cases;

package body Pdflib.Testing.Name_Filters is

   Any_Selected : Boolean := False;

   overriding function Is_Active
     (Filter : Substring_Filter;
      T : AUnit.Tests.Test'Class) return Boolean
   is
      use type AUnit.Message_String;
      use Ada.Characters.Handling;
   begin
      if Filter.Count = 0 then
         Any_Selected := True;
         return True;
      elsif T not in AUnit.Simple_Test_Cases.Test_Case'Class then
         return False;
      end if;

      declare
         Item : AUnit.Simple_Test_Cases.Test_Case'Class renames AUnit.Simple_Test_Cases.Test_Case'Class (T);
         Case_Name : constant AUnit.Message_String := AUnit.Simple_Test_Cases.Name (Item);
         Routine : constant AUnit.Message_String := AUnit.Simple_Test_Cases.Routine_Name (Item);
         Full : constant String :=
           To_Lower
             ((if Case_Name = null then "" else Case_Name.all)
              & (if Routine = null then "" else " : " & Routine.all));
      begin
         for Pattern of Filter.Patterns loop
            if Pattern.all = "" or else Ada.Strings.Fixed.Index (Full, To_Lower (Pattern.all)) > 0 then
               Any_Selected := True;
               return True;
            end if;
         end loop;
         return False;
      end;
   end Is_Active;

   function From_Command_Line return Substring_Filter is
   begin
      return Result : Substring_Filter (Ada.Command_Line.Argument_Count) do
         for Index in Result.Patterns'Range loop
            Result.Patterns (Index) := new String'(Ada.Command_Line.Argument (Index));
         end loop;
      end return;
   end From_Command_Line;

   function Selected_Any return Boolean is (Any_Selected);

end Pdflib.Testing.Name_Filters;
