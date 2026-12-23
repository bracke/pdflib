with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Text_IO;
with Pdflib;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Pages;
with Pdflib.Search;
with Pdflib.Text;

--  Development example: pdf_text FILE prints the text of every page in
--  reading order; pdf_text FILE QUERY instead lists the case-insensitive,
--  white-space-normalized matches of QUERY (UTF-8) with the canonical
--  bounds of each. Document text is untrusted: control characters other
--  than line feeds are replaced before printing.
procedure Pdf_Text is
   use type Pdflib.Status;

   function Safe (Value : Wide_Wide_String) return String is
      Copy : Wide_Wide_String := Value;
   begin
      for C of Copy loop
         if (Wide_Wide_Character'Pos (C) < 32 and then Wide_Wide_Character'Pos (C) /= 10)
           or else Wide_Wide_Character'Pos (C) in 16#7F# .. 16#9F#
         then
            C := '?';
         end if;
      end loop;
      return Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Copy);
   end Safe;

   function Image (Value : Long_Float) return String is
      Whole : constant String := Integer'Image (Integer (Value));
   begin
      return Whole (Whole'First + 1 .. Whole'Last);
   end Image;

   Doc      : Pdflib.Documents.Document;
   Result   : Pdflib.Status;
   Messages : Pdflib.Diagnostics.Diagnostic_List;
begin
   if Ada.Command_Line.Argument_Count not in 1 .. 2 then
      Ada.Text_IO.Put_Line ("usage: pdf_text FILE [QUERY]");
      return;
   end if;
   Pdflib.Documents.Open_File (Doc, Ada.Command_Line.Argument (1), Pdflib.Limits.Default_Profile, Result,
      Password => (if Ada.Environment_Variables.Exists ("PDF_PASSWORD")
                   then Ada.Environment_Variables.Value ("PDF_PASSWORD") else ""));
   if Result /= Pdflib.Success then
      Ada.Text_IO.Put_Line ("open failed: " & Result'Image);
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   if Ada.Command_Line.Argument_Count = 1 then
      for Page in 1 .. Pdflib.Pages.Count (Doc) loop
         declare
            List    : Pdflib.Display_Lists.Display_List;
            Content : Pdflib.Text.Extracted_Text;
         begin
            Pdflib.Display_Lists.Build (List, Doc, Page, Messages, Result, Pdflib.Display_Lists.Best_Effort);
            if Result in Pdflib.Success | Pdflib.Incomplete_Rendering then
               Pdflib.Text.Extract (List, Content, Messages, Result);
            end if;
            Ada.Text_IO.Put_Line ("--- page" & Page'Image & " (" & Result'Image & ")");
            if Result in Pdflib.Success | Pdflib.Incomplete_Text then
               Ada.Text_IO.Put_Line (Safe (Pdflib.Text.Text (Content)));
            end if;
         end;
      end loop;
   else
      declare
         Query  : constant Wide_Wide_String :=
           Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Ada.Command_Line.Argument (2));
         Found  : Pdflib.Search.Search_Result;
         Cursor : Pdflib.Search.Search_Cursor := Pdflib.Search.From_Start;
         Total  : Natural := 0;
      begin
         if Pdflib.Pages.Count (Doc) = 0 then
            return;
         end if;
         loop
            Pdflib.Search.Find (Doc, Query, 1, Pdflib.Pages.Count (Doc), Found, Messages, Result,
                                (Case_Fold => True, Normalize_NFC => True, Normalize_Whitespace => True,
                                 others => <>), Cursor);
            exit when Result not in Pdflib.Success | Pdflib.Incomplete_Text;
            for K in 1 .. Found.Match_Count loop
               declare
                  M    : constant Pdflib.Search.Match := Found.Get (K);
                  Quad : constant Pdflib.Text.Quad := Found.Quad (K, 1);
               begin
                  Ada.Text_IO.Put_Line ("page" & M.Page'Image & " at " & Image (Quad (1).X) & "," & Image (Quad (1).Y)
                                        & ": " & Safe (Found.Matched_Text (K)));
               end;
            end loop;
            Total := Total + Found.Match_Count;
            exit when not Found.Truncated;
            Cursor := Found.Next;
         end loop;
         Ada.Text_IO.Put_Line (Total'Image & " matches (" & Result'Image & ")");
      end;
   end if;
   if Result not in Pdflib.Success | Pdflib.Incomplete_Text then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Pdf_Text;
