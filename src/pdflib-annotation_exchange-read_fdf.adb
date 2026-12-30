with Ada.Containers.Ordered_Maps;
with Ada.Strings.Wide_Wide_Unbounded;
with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Parser;
with Pdflib.Internal.Sources;
with Pdflib.Internal.Text_Strings;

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

   --  The numbers of an array as points of consecutive pairs; Valid is False for anything else.
   function Points_Of (Value : Objects.Object; Valid : out Boolean) return AC.Point_Vectors.Vector is
      Found : AC.Point_Vectors.Vector;
   begin
      Valid := Objects.Kind (Value) = Objects.Array_Object and then Objects.Length (Value) mod 2 = 0
        and then Objects.Length (Value) <= 8 * AC.Max_Points;
      if Valid then
         for K in 1 .. Objects.Length (Value) / 2 loop
            declare
               X : constant Objects.Object := Direct (Objects.Element (Value, 2 * K - 1));
               Y : constant Objects.Object := Direct (Objects.Element (Value, 2 * K));
            begin
               if not (Objects.Is_Number (X) and then Objects.Is_Number (Y)) then
                  Valid := False;
                  Found.Clear;
                  return Found;
               end if;
               Found.Append (Geometry.Point'(Objects.Number_Value (X), Objects.Number_Value (Y)));
            end;
         end loop;
      end if;
      return Found;
   end Points_Of;

   --  A text string as UTF-8.
   function Text_Of (Value : Objects.Object) return String is
      Decoded : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String;
      Encoding : Internal.Text_Strings.Text_Encoding;
      Valid : Boolean;
      Out_Text : Unbounded_String;
   begin
      if Objects.Kind (Value) /= Objects.String_Object then
         return "";
      end if;
      Internal.Text_Strings.Decode (Objects.Bytes (Value), Decoded, Encoding, Valid);
      for W of Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Decoded) loop
         Append (Out_Text, UTF_8 (Wide_Wide_Character'Pos (W)));
      end loop;
      return To_String (Out_Text);
   end Text_Of;

   function Latin_1 (Value : Objects.Object) return String is
     (if Objects.Kind (Value) = Objects.String_Object then [for B of Objects.Bytes (Value) => Character'Val (B)]
      else "");

   function Name_Of (Value : Objects.Object) return String is
     (if Objects.Kind (Value) = Objects.Name_Object then Objects.Name_Text (Value) else "");

   function Number_Of (Value : Objects.Object; Default : Long_Float) return Long_Float is
     (if Objects.Is_Number (Value) then Objects.Number_Value (Value) else Default);

   --  One annotation dictionary as a markup in default user space.
   procedure Take (Annotation : Objects.Object) is
      Kind : AC.Markup_Kind;
      Found, Valid : Boolean;
      M : Markup;
      Page : constant Objects.Object := Entry_Of (Annotation, "Page");
      Rect : constant AC.Point_Vectors.Vector := Points_Of (Entry_Of (Annotation, "Rect"), Valid);
      Colour : constant Objects.Object := Entry_Of (Annotation, "C");
      Border : constant Objects.Object := Entry_Of (Annotation, "BS");
   begin
      Kind_Of (Name_Of (Entry_Of (Annotation, "Subtype")), Kind, Found);
      if not Found or else Objects.Kind (Page) /= Objects.Integer_Object or else Objects.Integer_Value (Page) < 0
        or else Objects.Integer_Value (Page) >= 1_000_000
      then
         Skipped := Skipped + 1;
         return;
      end if;
      M := (Kind => Kind, Page => Positive (Objects.Integer_Value (Page) + 1), others => <>);
      if Natural (Rect.Length) = 2 then
         M.Box := ((Long_Float'Min (Rect (1).X, Rect (2).X), Long_Float'Min (Rect (1).Y, Rect (2).Y)),
                   (Long_Float'Max (Rect (1).X, Rect (2).X), Long_Float'Max (Rect (1).Y, Rect (2).Y)));
         M.Anchor := ((Rect (1).X + Rect (2).X) / 2.0, (Rect (1).Y + Rect (2).Y) / 2.0);
      end if;
      if Objects.Kind (Colour) = Objects.Array_Object then
         declare
            function Part (K : Positive) return Long_Float is
              (Long_Float'Max (0.0, Long_Float'Min (1.0, Number_Of (Direct (Objects.Element (Colour, K)), 0.0))));
         begin
            case Objects.Length (Colour) is
               when 1 => M.Colour := (Part (1), Part (1), Part (1));
               when 3 => M.Colour := (Part (1), Part (2), Part (3));
               when 4 =>
                  M.Colour := ((1.0 - Part (1)) * (1.0 - Part (4)), (1.0 - Part (2)) * (1.0 - Part (4)),
                               (1.0 - Part (3)) * (1.0 - Part (4)));
               when others => null;
            end case;
         end;
      end if;
      M.Line_Width := Width_Of (Number_Of (Entry_Of (Border, "W"), 1.0));
      M.Contents := To_Unbounded_String (Text_Of (Entry_Of (Annotation, "Contents")));
      M.Name := To_Unbounded_String (Text_Of (Entry_Of (Annotation, "NM")));
      M.Modified := Modified_Of (Latin_1 (Entry_Of (Annotation, "M")));
      case Kind is
         when AC.Highlight =>
            declare
               Points : constant AC.Point_Vectors.Vector := Points_Of (Entry_Of (Annotation, "QuadPoints"), Valid);
            begin
               if not Valid or else Points.Is_Empty or else Natural (Points.Length) mod 4 /= 0 then
                  Skipped := Skipped + 1;
                  return;
               end if;
               for Q in 0 .. Natural (Points.Length) / 4 - 1 loop
                  declare
                     Quad : AC.Quad;
                  begin
                     for K in Quad_Order'Range loop
                        Quad (Quad_Order (K)) := Points (4 * Q + K);
                     end loop;
                     M.Quads.Append (Quad);
                  end;
               end loop;
            end;
         when AC.Ink =>
            declare
               List : constant Objects.Object := Entry_Of (Annotation, "InkList");
            begin
               if Objects.Kind (List) /= Objects.Array_Object or else Objects.Length (List) > AC.Max_Strokes then
                  Skipped := Skipped + 1;
                  return;
               end if;
               for K in 1 .. Objects.Length (List) loop
                  declare
                     Stroke : constant AC.Point_Vectors.Vector := Points_Of (Direct (Objects.Element (List, K)), Valid);
                  begin
                     if not Valid then
                        Skipped := Skipped + 1;
                        return;
                     end if;
                     M.Strokes.Append (Stroke);
                  end;
               end loop;
               M.Marker := Number_Of (Entry_Of (Annotation, "CA"), 1.0) < 0.99;
            end;
         when AC.Polygon =>
            declare
               Corners : constant AC.Point_Vectors.Vector := Points_Of (Entry_Of (Annotation, "Vertices"), Valid);
            begin
               if not Valid then
                  Skipped := Skipped + 1;
                  return;
               end if;
               M.Strokes.Append (Corners);
            end;
         when AC.Line =>
            declare
               Ends : constant AC.Point_Vectors.Vector := Points_Of (Entry_Of (Annotation, "L"), Valid);
               Endings : constant Objects.Object := Entry_Of (Annotation, "LE");
               function Ending (K : Positive) return String is
                 (if Objects.Kind (Endings) = Objects.Array_Object and then Objects.Length (Endings) = 2
                  then Name_Of (Direct (Objects.Element (Endings, K))) else "");
            begin
               if not Valid or else Natural (Ends.Length) /= 2 then
                  Skipped := Skipped + 1;
                  return;
               end if;
               M.Anchor := Ends (1);
               M.Line_End := Ends (2);
               Finish_Line (M, Ending (1), Ending (2));
            end;
         when AC.Free_Text =>
            M.Font_Size := DA_Size (Latin_1 (Entry_Of (Annotation, "DA")));
         when AC.Stamp =>
            Finish_Stamp (M, Name_Of (Entry_Of (Annotation, "Name")));
         when others => null;
      end case;
      Raw.Append (M);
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
