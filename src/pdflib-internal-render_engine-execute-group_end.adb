separate (Pdflib.Internal.Render_Engine.Execute)
function Group_End (From_Main : Boolean; Index : Natural) return Natural is
   Last  : constant Natural := Natural (if From_Main then Data.Commands.Length else Data.Programs.Length);
   Depth : Natural := 0;
   K     : Natural := Index + 1;
begin
   while K <= Last loop
      if (K - Index) mod 64 = 0 then
         Op.Charge (64, Result);
         exit when Result /= Success;
      end if;
      declare
         Kind : constant DC.Command_Kind := (if From_Main then Data.Commands (K).Kind else Data.Programs (K).Kind);
      begin
         if Kind = DC.Begin_Group then
            Depth := Depth + 1;
         elsif Kind = DC.End_Group then
            exit when Depth = 0;
            Depth := Depth - 1;
         end if;
      end;
      K := K + 1;
   end loop;
   return K;
end Group_End;
