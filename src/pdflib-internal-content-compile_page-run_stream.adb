separate (Pdflib.Internal.Content.Compile_Page)
procedure Run_Stream (Source : in out Sources.Source; Content_Resources : Objects.Object; Form_Number : Natural)
is
   Lex           : Lexer.Lexer;
   Token         : Lexer.Token;
   Saved_Res     : constant Objects.Object := C.Resources;
   Saved_Form    : constant Natural := C.Form;
   Saved_Depth   : constant Natural := Natural (C.Stack.Length);
   Saved_Marked  : constant Natural := C.Marked;
   Saved_Compat  : constant Natural := C.Compat;
   Saved_Base    : constant Natural := C.Base;
begin
   C.Base := Saved_Depth;
   C.Resources := Content_Resources;
   C.Form := Form_Number;
   if Objects.Kind (C.Resources) /= Objects.Dictionary_Object then
      C.Resources := Objects.Null_Value;
   end if;
   Lex.Initialize (Source'Unchecked_Access, Op, 0, Source.Length);
   loop
      Lex.Next (Token, Result);
      if Result /= Success then
         return;
      end if;
      exit when Token.Kind = Lexer.End_Of_Input;
      if Token.Kind = Lexer.Keyword_Token and then not Lex.Is_Keyword (Token, "true")
        and then not Lex.Is_Keyword (Token, "false") and then not Lex.Is_Keyword (Token, "null")
      then
         C.Offset := Token.Start;
         Locate;
         C.Operations := C.Operations + 1;
         if C.Operations > Natural (Op.Profile.Content_Operations) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         Op.Charge (1 + Byte_Count (C.Operands.Length), Result);
         if Result /= Success then
            return;
         end if;
         declare
            Word  : constant Byte_Array := Lex.Text;
            Text  : String (1 .. Word'Length);
            Code  : Operator;
            Found : Boolean;
         begin
            for K in Word'Range loop
               Text (K - Word'First + 1) := Character'Val (Word (K));
            end loop;
            Lookup (Text, Code, Found);
            if Found then
               Op.Set_Operator (Spelling (Code));
            elsif Text'Length <= Diagnostics.Operator_Name'Length then
               Op.Set_Operator (Text);
            end if;
            if not Found then
               if C.Compat = 0 then
                  Fail (Diag.Operator_Unknown, Unsupported_Feature);
                  return;
               end if;
               --  Inside BX/EX: discard the operator and its operands.
               Op.Note (Diag.Operator_Unknown, Diag.Information, Local_Offset);
            elsif C.Expect_Setter and then Code not in Op_d0 | Op_d1 then
               Fail (Diag.Font_Invalid);   --  a glyph procedure begins with d0 or d1
               return;
            else
               Execute (Code);
               if Result /= Success then
                  return;
               end if;
               if Code = Op_BI then
                  Inline_Image (Lex);
                  if Result /= Success then
                     return;
                  end if;
               end if;
            end if;
         end;
         C.Operands.Clear;
         Op.Set_Operator ("");
      else
         declare
            Item    : Objects.Object;
            Charged : Byte_Count;
         begin
            if Natural (C.Operands.Length) >= Natural (Op.Profile.Content_Operands) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            Parser.Parse_Object_From (Lex, Op.all, Token, Item, Charged, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Item) = Objects.Reference_Object then
               C.Offset := Token.Start;
               Locate;
               Fail (Diag.Operator_Operands_Invalid);   --  no indirect references in content
               return;
            end if;
            C.Operands.Append (Item);
         end;
      end if;
   end loop;
   --  Page content cut after truncated data (Best_Effort, SPECIFICATION D28):
   --  what the kept part left open is closed here, as if it ended there.
   if C.Truncated and then Form_Number = 0 then
      C.Operands.Clear;
      if C.Context = Text_Object then
         Execute (Op_ET);
         if Result /= Success then
            return;
         end if;
      elsif C.Context = Path_Object then
         C.Path.Clear;
         C.Pending := No_Clip;
         C.Has_Current := False;
         C.Context := Page_Level;
      end if;
      while C.Marked > Saved_Marked loop
         Execute (Op_EMC);
         if Result /= Success then
            return;
         end if;
      end loop;
      C.Compat := Saved_Compat;
      while Natural (C.Stack.Length) > Saved_Depth loop
         Pop_State;
         if Result /= Success then
            return;
         end if;
      end loop;
   end if;
   --  End of this content: everything opened in it must be closed.
   if not C.Operands.Is_Empty or else C.Context /= Page_Level
     or else Natural (C.Stack.Length) /= Saved_Depth or else C.Marked /= Saved_Marked
     or else C.Compat /= Saved_Compat
   then
      C.Offset := Source.Length;
      Locate;
      Fail (Diag.Graphics_State_Unbalanced);
      return;
   end if;
   C.Resources := Saved_Res;
   C.Form := Saved_Form;
   C.Base := Saved_Base;
   Result := Success;
end Run_Stream;
