with Ada.Containers.Ordered_Maps;
with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Parser;
with Pdflib.Internal.Sources;

separate (Pdflib.Annotation_Exchange)
procedure Read_FDF
  (Doc : Documents.Document; Data : Byte_Array; Raw : in out AC.Markup_Vectors.Vector; Skipped : in out Natural;
   Result : out Status)
is
   package Objects renames Internal.Objects;
   package Lexer renames Internal.Lexer;
   use type Objects.Object_Kind;
   use type Lexer.Token_Kind;
   use type Internal.Document_State.State_Access;

   package Object_Maps is new Ada.Containers.Ordered_Maps
     (Objects.Object_Number, Objects.Object, Objects."<", Objects."=");
   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Internal.Byte_Array_Access);

   State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
   Table : Object_Maps.Map;
   Trailer : Objects.Object := Objects.Null_Value;

   --  Value, or the object it refers to; null for a reference to an object the file does not have.
   function Direct (Value : Objects.Object) return Objects.Object is
   begin
      if Objects.Kind (Value) = Objects.Reference_Object then
         declare
            Number : constant Objects.Object_Number := Objects.Reference_Value (Value).Number;
         begin
            return (if Table.Contains (Number) then Table.Element (Number) else Objects.Null_Value);
         end;
      end if;
      return Value;
   end Direct;

   function Entry_Of (Dict : Objects.Object; Key : String) return Objects.Object is
     (if Objects.Kind (Dict) = Objects.Dictionary_Object then Direct (Objects.Get (Dict, Key)) else Objects.Null_Value);

   procedure Take (Annotation : Objects.Object) is
      M : Markup;
      Taken : Boolean;
   begin
      Take_Annotation (Annotation, Direct'Access, 0, M, Taken);
      if Taken then
         Raw.Append (M);
      else
         Skipped := Skipped + 1;
      end if;
   end Take;

   Copy : Internal.Byte_Array_Access;
   Input : aliased Internal.Sources.Source;
   Op : aliased Internal.Budgets.Operation;
begin
   Result := Invalid_State;
   if State = null then
      return;
   end if;
   Internal.Document_State.Begin_Query (State, Op, null, Result);
   if Result /= Success then
      return;
   end if;
   Copy := new Byte_Array'(Data);
   Input.Borrow_Memory (Copy);
   declare
      Lex : Lexer.Lexer;
      Token, Before, Before_That : Lexer.Token;
   begin
      Lex.Initialize (Input'Access, Op'Access, 0, Input.Length);
      --  Every "N G obj" and the trailer, read in the order they come; a cross-reference table is not needed.
      loop
         Lex.Next (Token, Result);
         exit when Result /= Success or else Token.Kind = Lexer.End_Of_Input;
         if Token.Kind = Lexer.Keyword_Token and then Lex.Is_Keyword (Token, "obj")
           and then Before.Kind = Lexer.Integer_Token and then Before_That.Kind = Lexer.Integer_Token
           and then Before_That.Integer in 1 .. Long_Long_Integer (Objects.Max_Object_Number)
         then
            declare
               Item : Objects.Object;
               Charged : Byte_Count;
            begin
               Internal.Parser.Parse_Object (Lex, Op, Item, Charged, Result);
               exit when Result /= Success;
               Table.Include (Objects.Object_Number (Before_That.Integer), Item);
               Lex.Next (Token, Result);
               exit when Result /= Success;
               if Token.Kind = Lexer.Keyword_Token and then Lex.Is_Keyword (Token, "stream") then
                  --  Stream data is not needed: skip it by a direct /Length, else to after "endstream".
                  declare
                     Word : constant String := "endstream";
                     At_Word : Natural := 0;
                     B : Byte;
                     Here : Byte_Count := Lex.Position;
                     Length : constant Objects.Object := Entry_Of (Item, "Length");
                  begin
                     Lex.Raw_Byte (Here, B, Result);
                     if Result = Success and then B = 13 then
                        Here := Here + 1;
                        Lex.Raw_Byte (Here, B, Result);
                     end if;
                     if Result = Success and then B = 10 then
                        Here := Here + 1;
                     end if;
                     Result := Success;
                     if Objects.Kind (Length) = Objects.Integer_Object
                       and then Objects.Integer_Value (Length) in 0 .. Long_Long_Integer (Input.Length - Here)
                     then
                        Here := Here + Byte_Count (Objects.Integer_Value (Length));
                     end if;
                     while Here + Word'Length <= Input.Length and then At_Word = 0 loop
                        Lex.Raw_Byte (Here, B, Result);
                        exit when Result /= Success;
                        if B = Character'Pos ('e') then
                           declare
                              Same : Boolean := True;
                           begin
                              for K in Word'Range loop
                                 Lex.Raw_Byte (Here + Byte_Count (K - Word'First), B, Result);
                                 Same := Same and then Result = Success and then B = Character'Pos (Word (K));
                              end loop;
                              if Same then
                                 At_Word := Natural (Here) + Word'Length;
                              end if;
                           end;
                        end if;
                        Here := Here + 1;
                     end loop;
                     exit when Result /= Success;
                     if At_Word = 0 then
                        Result := Invalid_Document;
                        exit;
                     end if;
                     Lex.Seek (Byte_Count (At_Word));
                  end;
               end if;
               Before := (others => <>);
               Before_That := (others => <>);
            end;
         elsif Token.Kind = Lexer.Keyword_Token and then Lex.Is_Keyword (Token, "trailer") then
            declare
               Charged : Byte_Count;
            begin
               Internal.Parser.Parse_Object (Lex, Op, Trailer, Charged, Result);
               exit when Result /= Success;
            end;
            Before := (others => <>);
            Before_That := (others => <>);
         else
            Before_That := Before;
            Before := Token;
         end if;
      end loop;
   end;
   Input.Close;
   Free (Copy);
   if Result /= Success then
      if Result = Invalid_Argument then
         Result := Invalid_Document;
      end if;
      return;
   end if;
   declare
      Root : Objects.Object := Entry_Of (Trailer, "Root");
   begin
      if Objects.Kind (Root) /= Objects.Dictionary_Object or else not Objects.Has_Key (Root, "FDF") then
         Root := Objects.Null_Value;
         for Item of Table loop
            if Objects.Kind (Item) = Objects.Dictionary_Object and then Objects.Has_Key (Item, "FDF") then
               Root := Item;
               exit;
            end if;
         end loop;
      end if;
      if Objects.Kind (Entry_Of (Root, "FDF")) /= Objects.Dictionary_Object then
         Result := Invalid_Document;
         return;
      end if;
      declare
         Annots : constant Objects.Object := Entry_Of (Entry_Of (Root, "FDF"), "Annots");
      begin
         if Objects.Kind (Annots) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Annots) loop
               declare
                  Annotation : constant Objects.Object := Direct (Objects.Element (Annots, K));
               begin
                  if Objects.Kind (Annotation) = Objects.Dictionary_Object then
                     Take (Annotation);
                  else
                     Skipped := Skipped + 1;
                  end if;
               end;
            end loop;
         end if;
      end;
   end;
   Result := Success;
end Read_FDF;
