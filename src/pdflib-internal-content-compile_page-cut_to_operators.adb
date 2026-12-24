separate (Pdflib.Internal.Content.Compile_Page)
procedure Cut_To_Operators (Data : in out Byte_Buffers.Owned) is
   Local     : aliased Sources.Source;
   Lex       : Lexer.Lexer;
   Token     : Lexer.Token;
   Probe     : Status := Success;
   Keep_To   : Natural := 0;
   Was_Quiet : constant Boolean := Op.Is_Quiet;
begin
   if Byte_Buffers.Is_Empty (Data) or else Byte_Buffers.Length (Data) = 0 then
      return;
   end if;
   Local.Borrow_Memory (Byte_Buffers.Data (Data));
   Lex.Initialize (Local'Unchecked_Access, Op, 0, Local.Length);
   Op.Set_Quiet (True);
   loop
      Lex.Next (Token, Probe);
      exit when Probe /= Success or else Token.Kind = Lexer.End_Of_Input;
      if Token.Kind = Lexer.Keyword_Token and then not Lex.Is_Keyword (Token, "true")
        and then not Lex.Is_Keyword (Token, "false") and then not Lex.Is_Keyword (Token, "null")
      then
         exit when Lex.Is_Keyword (Token, "BI");
         Keep_To := Natural (Lex.Position);
      end if;
   end loop;
   Op.Set_Quiet (Was_Quiet);
   Local.Close;
   if Probe in Resource_Limit_Exceeded | Cancelled | IO_Error then
      Result := Probe;
      return;
   end if;
   Data.Shorten (Keep_To, Result);
end Cut_To_Operators;
