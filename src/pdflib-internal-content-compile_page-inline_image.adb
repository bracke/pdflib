separate (Pdflib.Internal.Content.Compile_Page)
procedure Inline_Image (Lex : in out Lexer.Lexer) is
   Max_Candidates : constant := 32;
   Token   : Lexer.Token;
   Builder : Objects.Dictionary_Builder;
   Dict    : Objects.Object;
   Inserted : Boolean;
   Start   : Byte_Count;
   Limit   : constant Byte_Count := Lex.Limit;

   function At_Byte (Offset : Byte_Count) return Byte is
      Value : Byte;
      Status_Value : Status;
   begin
      Lex.Raw_Byte (Offset, Value, Status_Value);
      return (if Status_Value = Success then Value else 0);
   end At_Byte;

   --  Whether an EI operator starts at Offset (white space before it
   --  is the caller's business).
   function EI_At (Offset : Byte_Count) return Boolean is
     (Offset + 1 < Limit and then At_Byte (Offset) = Character'Pos ('E')
      and then At_Byte (Offset + 1) = Character'Pos ('I')
      and then (Offset + 2 = Limit or else Lexer.Is_Whitespace (At_Byte (Offset + 2))
                or else Lexer.Is_Delimiter (At_Byte (Offset + 2))));

   procedure Copy (First, Last_Excluded : Byte_Count; Output : in out Byte_Buffers.Owned) is
      B : Byte_Buffers.Builder;
   begin
      B.Start (Op.all'Unchecked_Access, Op.Profile.Encoded_Stream_Bytes);
      for K in First .. Last_Excluded - 1 loop
         B.Append (At_Byte (K), Result);
         exit when Result /= Success;
      end loop;
      if Result = Success then
         B.Finish (Output, Result);
      end if;
      if Result /= Success then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
      end if;
   end Copy;

   procedure Finish_With (Image : in out Images.Image_Access; After : Byte_Count) is
      Id     : Natural;
      None   : Diagnostics.Diagnostic_List;
      Shared : constant Image_Cache.Handle := Image_Cache.Create (Image, None);
   begin
      Store_Image (Shared, Id);
      if Result /= Success then
         return;
      end if;
      Paint_Image (Id);
      Lex.Seek (After);
   end Finish_With;

   --  Reads the value of the inline image dictionary entry Key and adds the entry.
   procedure Read_Entry (Key : Byte_Array) is
      Key_Text : String (1 .. Key'Length);
      Value   : Objects.Object;
      Charged : Byte_Count;
   begin
      for K in Key'Range loop
         Key_Text (K - Key'First + 1) := Character'Val (Key (K));
      end loop;
      Lex.Next (Token, Result);
      if Result /= Success then
         return;
      end if;
      if Token.Kind = Lexer.End_Of_Input
        or else (Token.Kind = Lexer.Keyword_Token and then not Lex.Is_Keyword (Token, "true")
                 and then not Lex.Is_Keyword (Token, "false") and then not Lex.Is_Keyword (Token, "null"))
      then
         Fail (Diag.Image_Invalid);
         return;
      end if;
      Parser.Parse_Object_From (Lex, Op.all, Token, Value, Charged, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Value) = Objects.Reference_Object or else Objects.Kind (Value) = Objects.Stream_Object
      then
         Fail (Diag.Image_Invalid);
         return;
      end if;
      if Builder.Count >= 64 then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return;
      end if;
      Builder.Insert (Key_Text, Value, Inserted);
      if not Inserted then
         Fail (Diag.Image_Invalid);
         return;
      end if;
   end Read_Entry;

   --  Reads the inline image dictionary up to ID into Builder.
   procedure Read_Dictionary is
   begin
      if Count /= 0 then
         Bad_Operands;
         return;
      end if;
      --  Dictionary.
      loop
         Lex.Next (Token, Result);
         if Result /= Success then
            return;
         end if;
         exit when Token.Kind = Lexer.Keyword_Token and then Lex.Is_Keyword (Token, "ID");
         if Token.Kind /= Lexer.Name_Token then
            Fail (Diag.Image_Invalid);
            return;
         end if;
         Read_Entry (Lex.Text);
         if Result /= Success then
            return;
         end if;
      end loop;
   end Read_Dictionary;

   --  Unfiltered data of Length bytes at Start: the extent is exact.
   procedure Known_Extent (Length : Natural) is
      Stop  : constant Byte_Count := Start + Byte_Count (Length);
      After : Byte_Count := Stop;
      Data  : Byte_Buffers.Owned;
      Image : Images.Image_Access;
      Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
   begin
      if Stop > Limit then
         Fail (Diag.Image_Invalid);
         return;
      end if;
      while After < Limit and then Lexer.Is_Whitespace (At_Byte (After)) loop
         After := After + 1;
      end loop;
      --  EI must follow the data, separated by white space.
      if not EI_At (After) or else (After = Stop and then Length > 0) then
         Fail (Diag.Image_Invalid);
         return;
      end if;
      Copy (Start, Stop, Data);
      if Result /= Success then
         return;
      end if;
      Images.Load (Walk, Dict, Data, C.Resources, True, Image, Result, C.GS.Intent,
                   Output_Intent => (if OI.Found then OI.Profile'Access else null), Keep_Tints => Keep_Tints);
      if Result /= Success then
         Image_Failed (Before);
         if Result = Success then
            Lex.Seek (After + 2);
         end if;
         return;
      end if;
      Finish_With (Image, After + 2);
   end Known_Extent;

   --  Filtered data: try EI candidates in order.
   procedure Try_Candidates is
      Candidates : Natural := 0;
      Pos        : Byte_Count := Start;
   begin
      while Pos + 2 < Limit loop
         if Lexer.Is_Whitespace (At_Byte (Pos)) and then EI_At (Pos + 1) then
            Candidates := Candidates + 1;
            if Candidates > Max_Candidates then
               exit;
            end if;
            declare
               Data   : Byte_Buffers.Owned;
               Image  : Images.Image_Access;
               Saved  : constant Diagnostics.Diagnostic_List := Op.Messages.all;
            begin
               Copy (Start, Pos, Data);
               if Result /= Success then
                  return;
               end if;
               Images.Load (Walk, Dict, Data, C.Resources, True, Image, Result, C.GS.Intent,
                            Output_Intent => (if OI.Found then OI.Profile'Access else null),
                            Keep_Tints => Keep_Tints);
               if Result = Success then
                  Op.Messages.all := Saved;   --  failed candidates are not errors
                  Finish_With (Image, Pos + 3);
                  return;
               elsif Result in Resource_Limit_Exceeded | Cancelled | Unsupported_Feature then
                  --  Not a candidate mismatch: the extent stays unproven.
                  return;
               end if;
               Op.Messages.all := Saved;
            end;
         end if;
         Pos := Pos + 1;
         Op.Charge (1, Result);
         if Result /= Success then
            return;
         end if;
      end loop;
      Fail (Diag.Image_Invalid);   --  no candidate decodes: ambiguous or truncated
   end Try_Candidates;

   Length : Natural;
   Known  : Boolean;
begin
   Read_Dictionary;
   if Result /= Success then
      return;
   end if;
   Builder.Finish (Dict);
   --  Exactly one white-space byte follows ID.
   Start := Lex.Position;
   if Start >= Limit or else not Lexer.Is_Whitespace (At_Byte (Start)) then
      Fail (Diag.Image_Invalid);
      return;
   end if;
   Start := Start + 1;
   --  A header that cannot be decoded leaves the data extent unknown:
   --  always an error, so the data is never read as operators.
   Images.Inline_Data_Length (Walk, Dict, C.Resources, Length, Known, Result);
   if Result /= Success then
      return;
   end if;
   if Known then
      Known_Extent (Length);
      return;
   end if;
   Try_Candidates;
end Inline_Image;
