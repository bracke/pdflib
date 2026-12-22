with Interfaces;
with Pdflib.Diagnostics;

package body Pdflib.Internal.Parser is

   use type Lexer.Token_Kind;
   use type Objects.Object_Kind;
   use type Interfaces.Unsigned_8;

   package Diag renames Pdflib.Diagnostics;

   overriding procedure Resolve_Length
     (Source : in out No_Indirect_Lengths;
      Ref    : Objects.Reference;
      Value  : out Long_Long_Integer;
      Result : out Status)
   is
      pragma Unreferenced (Source, Ref);
   begin
      Value := 0;
      Result := Invalid_Document;
   end Resolve_Length;

   function To_Text (Data : Byte_Array) return String is
   begin
      return Result : String (1 .. Data'Length) do
         for I in Data'Range loop
            Result (I - Data'First + 1) := Character'Val (Data (I));
         end loop;
      end return;
   end To_Text;

   procedure Fail (Op : in out Budgets.Operation; Id : Diag.Code; Offset : Byte_Count; Result : out Status) is
   begin
      Op.Fail (Id, Invalid_Document, Result, Long_Long_Integer (Offset));
   end Fail;

   procedure Charge_Bytes
     (Op : in out Budgets.Operation; Bytes : Byte_Count; Charged : in out Byte_Count; Result : out Status)
   is
   begin
      Op.Reserve_Work (Bytes, Result);
      if Result = Success then
         Charged := Charged + Bytes;
      end if;
   end Charge_Bytes;

   procedure Parse_Value
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Depth   : Natural;
      Item    : out Objects.Object;
      Charged : in out Byte_Count;
      Result  : out Status);

   --  After an integer token: "N G R" is a reference; otherwise rewind.
   procedure Integer_Or_Reference
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Item    : out Objects.Object;
      Result  : out Status)
   is
      Saved  : constant Byte_Count := Lex.Position;
      Second : Lexer.Token;
      Third  : Lexer.Token;
   begin
      Item := Objects.Make_Integer (First.Integer);
      Lex.Next (Second, Result);
      if Result /= Success then
         return;
      end if;
      if Second.Kind = Lexer.Integer_Token then
         Lex.Next (Third, Result);
         if Result /= Success then
            return;
         end if;
         if Lex.Is_Keyword (Third, "R") then
            if First.Integer < 1 or else First.Integer > Long_Long_Integer (Op.Profile.Max_Object_Number)
              or else Second.Integer < 0 or else Second.Integer > 65_535
            then
               Fail (Op, Diag.Object_Malformed, First.Start, Result);
               return;
            end if;
            Item := Objects.Make_Reference
              ((Number => Objects.Object_Number (First.Integer),
                Generation => Objects.Generation_Number (Second.Integer)));
            return;
         end if;
      end if;
      Lex.Seek (Saved);
      Result := Success;
   end Integer_Or_Reference;

   procedure Parse_Array
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      Start   : Byte_Count;
      Depth   : Natural;
      Item    : out Objects.Object;
      Charged : in out Byte_Count;
      Result  : out Status)
   is
      Builder : Objects.Array_Builder;
      Current : Lexer.Token;
      Element : Objects.Object;
   begin
      Item := Objects.Null_Value;
      loop
         Lex.Next (Current, Result);
         if Result /= Success then
            return;
         end if;
         case Current.Kind is
            when Lexer.Array_Close =>
               Builder.Finish (Item);
               return;
            when Lexer.End_Of_Input =>
               Fail (Op, Diag.Object_Malformed, Start, Result);
               return;
            when others =>
               if Builder.Count >= Natural (Op.Profile.Container_Entries) then
                  Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result, Long_Long_Integer (Start));
                  return;
               end if;
               Parse_Value (Lex, Op, Current, Depth + 1, Element, Charged, Result);
               if Result /= Success then
                  return;
               end if;
               Charge_Bytes (Op, 64, Charged, Result);
               if Result /= Success then
                  return;
               end if;
               Builder.Append (Element);
         end case;
      end loop;
   end Parse_Array;

   procedure Parse_Dictionary
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      Start   : Byte_Count;
      Depth   : Natural;
      Item    : out Objects.Object;
      Charged : in out Byte_Count;
      Result  : out Status)
   is
      Builder  : Objects.Dictionary_Builder;
      Current  : Lexer.Token;
      Value    : Objects.Object;
      Inserted : Boolean;
   begin
      Item := Objects.Null_Value;
      loop
         Lex.Next (Current, Result);
         if Result /= Success then
            return;
         end if;
         case Current.Kind is
            when Lexer.Dictionary_Close =>
               Builder.Finish (Item);
               return;
            when Lexer.Name_Token =>
               declare
                  Key : constant String := To_Text (Lex.Text);
                  Key_Start : constant Byte_Count := Current.Start;
               begin
                  if Builder.Count >= Natural (Op.Profile.Container_Entries) then
                     Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result, Long_Long_Integer (Start));
                     return;
                  end if;
                  Lex.Next (Current, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Current.Kind in Lexer.End_Of_Input | Lexer.Dictionary_Close then
                     Fail (Op, Diag.Object_Malformed, Key_Start, Result);
                     return;
                  end if;
                  Parse_Value (Lex, Op, Current, Depth + 1, Value, Charged, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Charge_Bytes (Op, 112 + Byte_Count (Key'Length), Charged, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Builder.Insert (Key, Value, Inserted);
                  if not Inserted then
                     Fail (Op, Diag.Duplicate_Key, Key_Start, Result);
                     return;
                  end if;
               end;
            when others =>
               --  Keys must be names (§7.3.7).
               Fail (Op, Diag.Object_Malformed, Current.Start, Result);
               return;
         end case;
      end loop;
   end Parse_Dictionary;

   procedure Parse_Value
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Depth   : Natural;
      Item    : out Objects.Object;
      Charged : in out Byte_Count;
      Result  : out Status)
   is
   begin
      Item := Objects.Null_Value;
      if Depth > Natural (Op.Profile.Object_Nesting) then
         Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result, Long_Long_Integer (First.Start));
         return;
      end if;
      case First.Kind is
         when Lexer.Integer_Token =>
            Integer_Or_Reference (Lex, Op, First, Item, Result);
         when Lexer.Real_Token =>
            Item := Objects.Make_Real (First.Real);
            Result := Success;
         when Lexer.Name_Token =>
            Charge_Bytes (Op, 96 + Byte_Count (Lex.Text'Length), Charged, Result);
            if Result = Success then
               Item := Objects.Make_Name (Lex.Text);
            end if;
         when Lexer.String_Token | Lexer.Hex_String_Token =>
            Charge_Bytes (Op, 96 + Byte_Count (Lex.Text'Length), Charged, Result);
            if Result = Success then
               Item := Objects.Make_String (Lex.Text, Hex => First.Kind = Lexer.Hex_String_Token);
            end if;
         when Lexer.Array_Open =>
            Parse_Array (Lex, Op, First.Start, Depth, Item, Charged, Result);
         when Lexer.Dictionary_Open =>
            Parse_Dictionary (Lex, Op, First.Start, Depth, Item, Charged, Result);
         when Lexer.Keyword_Token =>
            if Lex.Is_Keyword (First, "true") then
               Item := Objects.Make_Boolean (True);
               Result := Success;
            elsif Lex.Is_Keyword (First, "false") then
               Item := Objects.Make_Boolean (False);
               Result := Success;
            elsif Lex.Is_Keyword (First, "null") then
               Result := Success;
            else
               Fail (Op, Diag.Object_Malformed, First.Start, Result);
            end if;
         when Lexer.End_Of_Input | Lexer.Array_Close | Lexer.Dictionary_Close
            | Lexer.Brace_Open | Lexer.Brace_Close =>
            Fail (Op, Diag.Object_Malformed, First.Start, Result);
      end case;
   end Parse_Value;

   procedure Parse_Object_From
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Item    : out Objects.Object;
      Charged : out Byte_Count;
      Result  : out Status)
   is
   begin
      Charged := 0;
      Parse_Value (Lex, Op, First, 0, Item, Charged, Result);
      if Result /= Success and then Charged > 0 then
         Op.Release_Work (Charged);
         Charged := 0;
      end if;
   end Parse_Object_From;

   procedure Parse_Object
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      Item    : out Objects.Object;
      Charged : out Byte_Count;
      Result  : out Status)
   is
      First : Lexer.Token;
   begin
      Charged := 0;
      Item := Objects.Null_Value;
      Lex.Next (First, Result);
      if Result /= Success then
         return;
      end if;
      Parse_Object_From (Lex, Op, First, Item, Charged, Result);
   end Parse_Object;

   --  Expects the keyword Word as the next token.
   procedure Expect_Keyword (Lex : in out Lexer.Lexer; Op : in out Budgets.Operation; Word : String;
                             Result : out Status)
   is
      Current : Lexer.Token;
   begin
      Lex.Next (Current, Result);
      if Result = Success and then not Lex.Is_Keyword (Current, Word) then
         Fail (Op, (if Word = "endstream" then Diag.Stream_Terminator_Missing else Diag.Object_Malformed),
               Current.Start, Result);
      end if;
   end Expect_Keyword;

   procedure Parse_Indirect
     (Lex      : in out Lexer.Lexer;
      Op       : in out Budgets.Operation;
      Expected : Objects.Reference;
      Lengths  : in out Length_Source'Class;
      Item     : out Objects.Object;
      Charged  : out Byte_Count;
      Result   : out Status)
   is
      Header_Start : Byte_Count;
      Number_Token : Lexer.Token;
      Gen_Token    : Lexer.Token;
      Obj_Token    : Lexer.Token;
      After        : Lexer.Token;

      procedure Clean_Fail (Id : Diag.Code; Offset : Byte_Count; Value : Status := Invalid_Document) is
      begin
         if Charged > 0 then
            Op.Release_Work (Charged);
            Charged := 0;
         end if;
         Item := Objects.Null_Value;
         Op.Fail (Id, Value, Result, Long_Long_Integer (Offset));
      end Clean_Fail;
   begin
      Charged := 0;
      Item := Objects.Null_Value;
      Lex.Next (Number_Token, Result);
      if Result /= Success then
         return;
      end if;
      Header_Start := Number_Token.Start;
      Lex.Next (Gen_Token, Result);
      if Result /= Success then
         return;
      end if;
      Lex.Next (Obj_Token, Result);
      if Result /= Success then
         return;
      end if;
      if Number_Token.Kind /= Lexer.Integer_Token or else Gen_Token.Kind /= Lexer.Integer_Token
        or else not Lex.Is_Keyword (Obj_Token, "obj")
        or else Number_Token.Integer /= Long_Long_Integer (Expected.Number)
        or else Gen_Token.Integer /= Long_Long_Integer (Expected.Generation)
      then
         Clean_Fail (Diag.Object_Header_Mismatch, Header_Start);
         return;
      end if;

      Parse_Object (Lex, Op, Item, Charged, Result);
      if Result /= Success then
         return;
      end if;

      Lex.Next (After, Result);
      if Result /= Success then
         Clean_Fail (Diag.Object_Malformed, Header_Start, Result);
         return;
      end if;

      if Lex.Is_Keyword (After, "endobj") then
         Result := Success;
         return;
      end if;

      if not Lex.Is_Keyword (After, "stream") or else Objects.Kind (Item) /= Objects.Dictionary_Object then
         Clean_Fail (Diag.Object_Malformed, After.Start);
         return;
      end if;

      --  Stream framing (§7.3.8.1).
      declare
         Dictionary : constant Objects.Object := Item;
         Data_Start : Byte_Count := Lex.Position;
         Value      : Byte;
         Length     : Long_Long_Integer;
         Length_Obj : constant Objects.Object := Objects.Get (Dictionary, "Length");
      begin
         if Objects.Has_Key (Dictionary, "F") or else Objects.Has_Key (Dictionary, "FFilter")
           or else Objects.Has_Key (Dictionary, "FDecodeParms")
         then
            Clean_Fail (Diag.External_Stream_Rejected, Header_Start, Unsupported_Feature);
            return;
         end if;
         --  "stream" must be followed by CR LF or LF, not CR alone.
         Lex.Raw_Byte (Data_Start, Value, Result);
         if Result /= Success then
            Clean_Fail (Diag.Stream_Length_Invalid, Data_Start, Result);
            return;
         end if;
         if Value = 13 then
            Lex.Raw_Byte (Data_Start + 1, Value, Result);
            if Result /= Success or else Value /= 10 then
               Clean_Fail (Diag.Stream_Length_Invalid, Data_Start);
               return;
            end if;
            Data_Start := Data_Start + 2;
         elsif Value = 10 then
            Data_Start := Data_Start + 1;
         else
            Clean_Fail (Diag.Stream_Length_Invalid, Data_Start);
            return;
         end if;

         case Objects.Kind (Length_Obj) is
            when Objects.Integer_Object =>
               Length := Objects.Integer_Value (Length_Obj);
            when Objects.Reference_Object =>
               Lengths.Resolve_Length (Objects.Reference_Value (Length_Obj), Length, Result);
               if Result /= Success then
                  Clean_Fail (Diag.Stream_Length_Invalid, Header_Start, Result);
                  return;
               end if;
            when others =>
               Clean_Fail (Diag.Stream_Length_Invalid, Header_Start);
               return;
         end case;

         if Length < 0 or else Long_Long_Integer (Op.Profile.Encoded_Stream_Bytes) < Length then
            Clean_Fail ((if Length < 0 then Diag.Stream_Length_Invalid else Diag.Limit_Exceeded), Header_Start,
                        (if Length < 0 then Invalid_Document else Resource_Limit_Exceeded));
            return;
         end if;
         if Byte_Count (Length) > Lex.Limit - Data_Start then
            Clean_Fail (Diag.Stream_Length_Invalid, Header_Start);
            return;
         end if;

         --  After the data: optional EOL, then endstream, then endobj.
         declare
            Data_End : constant Byte_Count := Data_Start + Byte_Count (Length);
            Cursor   : Byte_Count := Data_End;
         begin
            if Cursor < Lex.Limit then
               Lex.Raw_Byte (Cursor, Value, Result);
               if Result /= Success then
                  Clean_Fail (Diag.Stream_Terminator_Missing, Cursor, Result);
                  return;
               end if;
               if Value = 13 then
                  Cursor := Cursor + 1;
                  if Cursor < Lex.Limit then
                     Lex.Raw_Byte (Cursor, Value, Result);
                     if Result = Success and then Value = 10 then
                        Cursor := Cursor + 1;
                     end if;
                  end if;
               elsif Value = 10 then
                  Cursor := Cursor + 1;
               end if;
            end if;
            Lex.Seek (Cursor);
            declare
               Keyword : Lexer.Token;
            begin
               Lex.Next (Keyword, Result);
               if Result /= Success or else not Lex.Is_Keyword (Keyword, "endstream")
                 or else Keyword.Start /= Cursor
               then
                  Clean_Fail (Diag.Stream_Terminator_Missing, Cursor);
                  return;
               end if;
            end;
            Expect_Keyword (Lex, Op, "endobj", Result);
            if Result /= Success then
               Clean_Fail (Diag.Object_Malformed, Lex.Position, Result);
               return;
            end if;
            Item := Objects.Make_Stream (Dictionary, Data_Start, Byte_Count (Length), Expected.Number,
                                         Expected.Generation);
            Result := Success;
         end;
      end;
   end Parse_Indirect;

end Pdflib.Internal.Parser;
