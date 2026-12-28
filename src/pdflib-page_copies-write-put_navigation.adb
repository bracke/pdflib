separate (Pdflib.Page_Copies.Write)
procedure Put_Navigation (Output : in out Writer.Output) is

   function Same_Run (Before, After : Label_Info) return Boolean is
     (Before.Has = After.Has and then After.Number = Before.Number + 1
      and then Objects.Kind (Before.Style) = Objects.Kind (After.Style)
      and then (Objects.Is_Null (Before.Style)
                or else Objects.Name_Text (Before.Style) = Objects.Name_Text (After.Style))
      and then Objects.Kind (Before.Prefix) = Objects.Kind (After.Prefix)
      and then (Objects.Is_Null (Before.Prefix) or else Objects.Bytes (Before.Prefix) = Objects.Bytes (After.Prefix)));

   --  The label of choice I: its source's, or its page number there when its source has none; a blank page's
   --  is its own page number in decimal.
   function Label_Of (I : Positive) return Label_Info is
     (if Labels (I).Has then Labels (I)
      else (Has => False, Style => Objects.Null_Value, Prefix => Objects.Null_Value,
            Number => Long_Long_Integer (if Choices (I).Blank then I else Choices (I).Page)));

   procedure Put_Labels is
      Before : Label_Info;
   begin
      Output.Put ("/PageLabels<</Nums[");
      for I in 1 .. Choices.Last_Index loop
         declare
            This_Label : constant Label_Info := Label_Of (I);
         begin
            if I = 1 or else not Same_Run (Before, This_Label) then
               Output.Put (" ");
               Output.Put_Integer (Long_Long_Integer (I - 1));
               Output.Put ("<<");
               if not This_Label.Has then
                  Output.Put ("/S/D");
               elsif not Objects.Is_Null (This_Label.Style) then
                  Output.Put ("/S");
                  Output.Put_Name (Objects.Name_Text (This_Label.Style));
               end if;
               if not Objects.Is_Null (This_Label.Prefix) then
                  Output.Put ("/P");
                  Output.Put_Hex (Objects.Bytes (This_Label.Prefix));
               end if;
               if This_Label.Number /= 1 then
                  Output.Put ("/St ");
                  Output.Put_Integer (This_Label.Number);
               end if;
               Output.Put (">>");
            end if;
            Before := This_Label;
         end;
      end loop;
      Output.Put ("]>>");
   end Put_Labels;

   Named : Boolean := False;
begin
   if Outline_Root > 0 then
      Output.Put ("/Outlines ");
      Output.Put_Integer (Long_Long_Integer (Outline_Root));
      Output.Put (" 0 R");
   end if;
   if Labelled then
      Put_Labels;
   end if;
   for S in Source_Number loop
      if not Named and then not Objects.Is_Null (Name_Dests (S)) then
         Output.Put ("/Names<</Dests ");
         Put_Value (Output, Name_Dests (S), S);
         Output.Put (">>");
         Named := True;
      end if;
   end loop;
   for S in Source_Number loop
      if not Objects.Is_Null (Old_Dests (S)) then
         Output.Put ("/Dests ");
         Put_Value (Output, Old_Dests (S), S);
         exit;
      end if;
   end loop;
end Put_Navigation;
