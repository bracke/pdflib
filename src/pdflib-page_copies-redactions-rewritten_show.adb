with Pdflib.Internal.Lexer;
with Pdflib.Internal.Parser;
with Pdflib.Internal.Sources;

separate (Pdflib.Page_Copies.Redactions)
function Rewritten_Show
  (Data : Byte_Array; Gone : Log.Hit_Vectors.Vector; Op : in out Internal.Budgets.Operation;
   Result : out Status) return String
is
   package Lexer renames Internal.Lexer;
   use type Lexer.Token_Kind;

   type Operand_List is array (1 .. 3) of Objects.Object;
   Operands : Operand_List := [others => Objects.Null_Value];
   Count    : Natural := 0;
   Word     : Unbounded_String;

   --  The operator and its operands, read from Data.
   procedure Read is
      Copy  : Internal.Byte_Array_Access := new Byte_Array'(Data);
      Local : aliased Internal.Sources.Source;
      Lex   : Lexer.Lexer;
      Token : Lexer.Token;
      Item  : Objects.Object;
      Spent : Byte_Count;
   begin
      Local.Borrow_Memory (Copy);
      Lex.Initialize (Local'Unchecked_Access, Op'Unchecked_Access, 0, Local.Length);
      loop
         Lex.Next (Token, Result);
         exit when Result /= Success or else Token.Kind = Lexer.End_Of_Input;
         if Token.Kind = Lexer.Keyword_Token then
            for B of Lex.Text loop
               Append (Word, Character'Val (B));
            end loop;
            exit;
         elsif Count = Operands'Last then
            Result := Invalid_Document;
            exit;
         end if;
         Internal.Parser.Parse_Object_From (Lex, Op, Token, Item, Spent, Result);
         exit when Result /= Success;
         Count := Count + 1;
         Operands (Count) := Item;
      end loop;
      Local.Close;
      Internal.Deflate_Output.Free (Copy);
   end Read;

   --  The parts of string operand Bytes, at operand position Element, as TJ array elements.
   function Parts (Bytes : Byte_Array; Element : Positive) return String is
      Text : Unbounded_String;
      From : Positive := 1;
   begin
      for Position in 1 .. Bytes'Length loop
         for H of Gone loop
            if H.Element = Element and then H.Code_First = Position then
               if Position > From then
                  Append (Text, Hex (Bytes (Bytes'First + From - 1 .. Bytes'First + Position - 2)));
               end if;
               if H.Size /= 0.0 then
                  Append (Text, " " & Real_Image (-H.Displacement / H.Size * 1000.0) & " ");
               end if;
               From := Position + H.Code_Length;
               exit;
            end if;
         end loop;
      end loop;
      if From <= Bytes'Length then
         Append (Text, Hex (Bytes (Bytes'First + From - 1 .. Bytes'Last)));
      end if;
      return To_String (Text);
   end Parts;

   function String_At (K : Positive) return Byte_Array is
     (if Count >= K and then Objects.Kind (Operands (K)) = Objects.String_Object then Objects.Bytes (Operands (K))
      else Byte_Array'(1 .. 0 => 0));
begin
   Read;
   if Result /= Success then
      return "";
   end if;
   if Word = "Tj" and then Count = 1 then
      return " [" & Parts (String_At (1), 1) & "]TJ ";
   elsif Word = "'" and then Count = 1 then
      return " T* [" & Parts (String_At (1), 1) & "]TJ ";
   elsif Word = """" and then Count = 3 and then Objects.Is_Number (Operands (1))
     and then Objects.Is_Number (Operands (2))
   then
      return " " & Real_Image (Objects.Number_Value (Operands (1))) & " Tw "
        & Real_Image (Objects.Number_Value (Operands (2))) & " Tc T* [" & Parts (String_At (3), 1) & "]TJ ";
   elsif Word = "TJ" and then Count = 1 and then Objects.Kind (Operands (1)) = Objects.Array_Object then
      declare
         Text : Unbounded_String := To_Unbounded_String (" [");
      begin
         for K in 1 .. Objects.Length (Operands (1)) loop
            declare
               E : constant Objects.Object := Objects.Element (Operands (1), K);
            begin
               if Objects.Is_Number (E) then
                  Append (Text, " " & Real_Image (Objects.Number_Value (E)) & " ");
               elsif Objects.Kind (E) = Objects.String_Object then
                  Append (Text, Parts (Objects.Bytes (E), K));
               end if;
            end;
         end loop;
         return To_String (Text) & "]TJ ";
      end;
   end if;
   Result := Invalid_Document;
   return "";
end Rewritten_Show;
