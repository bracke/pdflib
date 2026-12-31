separate (Pdflib.Internal.Content.Compile_Page)
procedure Load_Entry (K : Positive; Index : out Natural) is
   E : Font_Entry renames C.Font_Set.Items.Reference (K);
begin
   Index := 0;
   Result := Success;
   if not E.Tried then
      E.Tried := True;
      E.Language := Current_Language;
      declare
         Saved    : constant Diag.Diagnostic_List := Op.Messages.all;
         Outcome  : Status;
         Settings : Font_Substitutes.Settings := Substitutes;
      begin
         Settings.Language := E.Language;
         E.Font := new Fonts.Font;
         Fonts.Load (Walk, E.Dictionary, Settings, E.Font.all, Outcome);
         if Outcome /= Success then
            Free (E.Font);
            E.Outcome := Outcome;
            for J in reverse 1 .. Op.Messages.Length loop
               if Op.Messages.Element (J).Level = Diag.Error then
                  E.Reason := Op.Messages.Element (J).Id;
                  exit;
               end if;
            end loop;
            if C.Mode = Strict or else Outcome not in Unsupported_Feature | Invalid_Document then
               Result := Outcome;
               return;
            end if;
            Op.Messages.all := Saved;   --  reported below as a warning
         else
            E.Style := Style_Of (E.Dictionary);
         end if;
      end;
   end if;
   if E.Outcome /= Success then
      if C.Mode = Strict then
         Fail (E.Reason, E.Outcome);
         return;
      end if;
      if not E.Reported then
         E.Reported := True;
         Op.Note (E.Reason, Diag.Warning, Local_Offset);
         Op.Messages.Flag (Diag.Unsupported_Visible_Content);
      end if;
      C.Complete := False;
      return;
   end if;
   Index := K;
end Load_Entry;
