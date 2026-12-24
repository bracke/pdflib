with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Parser;

package body Pdflib.Internal.Cross_References is

   use type Interfaces.Unsigned_8;
   use type Lexer.Token_Kind;
   use type Objects.Object_Kind;
   use type Objects.Object_Number;
   use type Objects.Generation_Number;
   use type Ada.Containers.Count_Type;

   package Diag renames Pdflib.Diagnostics;

   package Offset_Sets is new Ada.Containers.Ordered_Sets (Byte_Count);

   Region : constant := 1_024;

   function Version (Item : Index) return Pdf_Version is (Item.Version);
   function Trailer (Item : Index) return Objects.Object is (Item.Trailer);
   function Revisions (Item : Index) return Natural is (Item.Revisions);
   function Count (Item : Index) return Natural is (Natural (Item.Entries.Length));
   function Uses_Streams (Item : Index) return Boolean is (Item.Streams);

   procedure Find (Item : Index; Number : Objects.Object_Number; Value : out Xref_Entry; Found : out Boolean) is
      Position : constant Entry_Maps.Cursor := Item.Entries.Find (Number);
   begin
      Found := Entry_Maps.Has_Element (Position);
      Value := (if Found then Entry_Maps.Element (Position) else (others => <>));
   end Find;

   procedure Fail (Op : in out Budgets.Operation; Id : Diag.Code; Offset : Byte_Count; Result : out Status;
                   Value : Status := Invalid_Document)
   is
   begin
      Op.Fail (Id, Value, Result, Long_Long_Integer (Offset));
   end Fail;

   function Is_Digit (Value : Byte) return Boolean is (Value in Character'Pos ('0') .. Character'Pos ('9'));

   --  Searches Data backwards for Pattern; returns its first index or 0.
   function Last_Index (Data : Byte_Array; Pattern : String) return Natural is
   begin
      for Start in reverse Data'First .. Data'Last - Pattern'Length + 1 loop
         declare
            Match : Boolean := True;
         begin
            for K in Pattern'Range loop
               if Data (Start + K - Pattern'First) /= Character'Pos (Pattern (K)) then
                  Match := False;
                  exit;
               end if;
            end loop;
            if Match then
               return Start;
            end if;
         end;
      end loop;
      return 0;
   end Last_Index;

   procedure Read_Header
     (Item : in out Index; Op : in out Budgets.Operation; Source : in out Sources.Source; At_Offset : Byte_Count;
      Result : out Status)
   is
      Count : constant Natural :=
        (if At_Offset >= Source.Length then 0 else Natural (Byte_Count'Min (Region, Source.Length - At_Offset)));
      Data  : Byte_Array (1 .. Count);
   begin
      Source.Read_At (At_Offset, Data, Result);
      if Result /= Success then
         Fail (Op, Diag.Source_Read_Failed, At_Offset, Result, IO_Error);
         return;
      end if;
      if Count < 8 or else Data (1 .. 5) /= [16#25#, 16#50#, 16#44#, 16#46#, 16#2D#] --  "%PDF-"
        or else not Is_Digit (Data (6)) or else Data (7) /= Character'Pos ('.') or else not Is_Digit (Data (8))
        or else (Count > 8 and then Is_Digit (Data (9)))
      then
         Fail (Op, Diag.Header_Missing, At_Offset, Result);
         return;
      end if;
      Item.Version := (Major => Natural (Data (6)) - Character'Pos ('0'),
                       Minor => Natural (Data (8)) - Character'Pos ('0'));
      if not ((Item.Version.Major = 1 and then Item.Version.Minor <= 7)
              or else (Item.Version.Major = 2 and then Item.Version.Minor = 0))
      then
         Fail (Op, Diag.Header_Version_Unsupported, At_Offset + 5, Result, Unsupported_Version);
         return;
      end if;
      Result := Success;
   end Read_Header;

   --  Finds the startxref offset in the last 1 KiB.
   procedure Read_Tail
     (Op : in out Budgets.Operation; Source : in out Sources.Source; Start_Offset : out Byte_Count;
      Result : out Status)
   is
      Length : constant Byte_Count := Source.Length;
      Count  : constant Natural := Natural (Byte_Count'Min (Region, Length));
      Base   : constant Byte_Count := Length - Byte_Count (Count);
      Data   : Byte_Array (1 .. Count);
      Eof    : Natural;
      Mark   : Natural;
   begin
      Start_Offset := 0;
      Source.Read_At (Base, Data, Result);
      if Result /= Success then
         Fail (Op, Diag.Source_Read_Failed, Base, Result, IO_Error);
         return;
      end if;
      Eof := Last_Index (Data, "%%EOF");
      if Eof = 0 then
         Fail (Op, Diag.Eof_Marker_Missing, Length, Result);
         return;
      end if;
      --  Documented tolerance: only PDF whitespace may follow the final %%EOF.
      for K in Eof + 5 .. Data'Last loop
         if not Lexer.Is_Whitespace (Data (K)) then
            Fail (Op, Diag.Eof_Marker_Missing, Base + Byte_Count (K - 1), Result);
            return;
         end if;
      end loop;
      Mark := Last_Index (Data (1 .. Eof - 1), "startxref");
      if Mark = 0 then
         Fail (Op, Diag.Startxref_Missing, Base, Result);
         return;
      end if;
      declare
         Lex   : Lexer.Lexer;
         Token : Lexer.Token;
         Value : Lexer.Token;
         After : Lexer.Token;
      begin
         Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Base + Byte_Count (Mark - 1),
                         Base + Byte_Count (Eof - 1));
         Lex.Next (Token, Result);
         if Result = Success and then not Lex.Is_Keyword (Token, "startxref") then
            Fail (Op, Diag.Startxref_Missing, Base + Byte_Count (Mark - 1), Result);
            return;
         end if;
         if Result = Success then
            Lex.Next (Value, Result);
         end if;
         if Result = Success then
            Lex.Next (After, Result);
         end if;
         if Result /= Success
           or else Value.Kind /= Lexer.Integer_Token or else After.Kind /= Lexer.End_Of_Input
           or else Value.Integer < 0 or else Value.Integer >= Long_Long_Integer (Length)
         then
            Fail (Op, Diag.Startxref_Missing, Base + Byte_Count (Mark - 1), Result);
            return;
         end if;
         Start_Offset := Byte_Count (Value.Integer);
      end;
      Result := Success;
   end Read_Tail;

   --  Entries of one revision before merging (table, then XRefStm).
   type Revision is limited record
      Entries : Entry_Maps.Map;
   end record;

   procedure Add_Entry
     (Op     : in out Budgets.Operation;
      Target : in out Revision;
      Number : Long_Long_Integer;
      Value  : Xref_Entry;
      Offset : Byte_Count;
      Allow_Duplicate : Boolean;
      Result : out Status)
   is
      Inserted : Boolean;
      Position : Entry_Maps.Cursor;
   begin
      Op.Charge (1, Result);
      if Result /= Success then
         return;
      end if;
      if Number = 0 then
         --  Object 0 heads the free list; it is never a real object.
         return;
      end if;
      if Number < 0 or else Number > Long_Long_Integer (Op.Profile.Max_Object_Number) then
         Fail (Op, Diag.Xref_Malformed, Offset, Result);
         return;
      end if;
      Target.Entries.Insert (Objects.Object_Number (Number), Value, Position, Inserted);
      if not Inserted and then not Allow_Duplicate then
         Fail (Op, Diag.Xref_Malformed, Offset, Result);
         return;
      end if;
      if Target.Entries.Length > Ada.Containers.Count_Type (Op.Profile.Object_Count) then
         Fail (Op, Diag.Limit_Exceeded, Offset, Result, Resource_Limit_Exceeded);
      end if;
   end Add_Entry;

   procedure Parse_Table
     (Op      : in out Budgets.Operation;
      Source  : in out Sources.Source;
      Start   : Byte_Count;
      Target  : in out Revision;
      Trailer : out Objects.Object;
      Result  : out Status;
      Shift   : Byte_Count := 0)
   is separate;

   procedure Integer_Value (Item : Objects.Object; Value : out Long_Long_Integer; Valid : out Boolean) is
   begin
      Valid := Objects.Kind (Item) = Objects.Integer_Object;
      Value := (if Valid then Objects.Integer_Value (Item) else 0);
   end Integer_Value;

   procedure Parse_Stream
     (Op      : in out Budgets.Operation;
      Source  : in out Sources.Source;
      Start   : Byte_Count;
      Target  : in out Revision;
      Trailer : out Objects.Object;
      Result  : out Status;
      Shift   : Byte_Count := 0)
   is separate;

   --  Whether the bytes at Offset begin the keyword "xref".
   procedure Starts_With_Xref
     (Op : in out Budgets.Operation; Source : in out Sources.Source; Offset : Byte_Count; Is_Table : out Boolean;
      Result : out Status)
   is
      Lex   : Lexer.Lexer;
      Token : Lexer.Token;
   begin
      Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Offset, Source.Length);
      Lex.Next (Token, Result);
      Is_Table := Result = Success and then Lex.Is_Keyword (Token, "xref") and then Token.Start = Offset;
      if Result = Success and then not Is_Table
        and then (Token.Kind /= Lexer.Integer_Token or else Token.Start /= Offset)
      then
         Fail (Op, Diag.Xref_Bad_Offset, Offset, Result);
      end if;
   end Starts_With_Xref;

   procedure Load
     (Item      : in out Index;
      Op        : in out Budgets.Operation;
      Source    : in out Sources.Source;
      Result    : out Status;
      Header_At : Byte_Count := 0;
      Shift     : Byte_Count := 0)
   is separate;


   ---------------------------------------------------------------------------
   --  Repair (SPECIFICATION D28)
   ---------------------------------------------------------------------------

   procedure Clear (Item : in out Index) is
   begin
      Item.Entries.Clear;
      Item.Trailer := Objects.Null_Value;
      Item.Version := (others => <>);
      Item.Revisions := 0;
      Item.Streams := False;
      Item.Suspects.Clear;
      Item.Rebuilt := False;
      Item.Stream_List.Clear;
      Item.Members.Clear;
      Item.Catalog := (others => <>);
      Item.Has_Catalog := False;
   end Clear;

   function Reconstructed (Item : Index) return Boolean is (Item.Rebuilt);

   function Object_Streams (Item : Index) return Number_Vectors.Vector is (Item.Stream_List);

   procedure Catalog_Candidate (Item : Index; Ref : out Objects.Reference; Found : out Boolean) is
   begin
      Found := Item.Has_Catalog;
      Ref := Item.Catalog;
   end Catalog_Candidate;

   --  Whether Data begins "%PDF-d.d" not followed by another digit.
   function Is_Header (Data : Byte_Array; From : Positive) return Boolean is
     (From + 7 <= Data'Last
      and then Data (From .. From + 4) = [16#25#, 16#50#, 16#44#, 16#46#, 16#2D#]
      and then Is_Digit (Data (From + 5)) and then Data (From + 6) = Character'Pos ('.')
      and then Is_Digit (Data (From + 7))
      and then (From + 8 > Data'Last or else not Is_Digit (Data (From + 8))));

   procedure Find_Header
     (Op       : in out Budgets.Operation;
      Source   : in out Sources.Source;
      Position : out Byte_Count;
      Found    : out Boolean;
      Result   : out Status)
   is
      Count : constant Natural := Natural (Byte_Count'Min (Region, Source.Length));
      Data  : Byte_Array (1 .. Count);
   begin
      Position := 0;
      Found := False;
      Source.Read_At (0, Data, Result);
      if Result /= Success then
         Fail (Op, Diag.Source_Read_Failed, 0, Result, IO_Error);
         return;
      end if;
      for K in Data'Range loop
         if Is_Header (Data, K) then
            Position := Byte_Count (K - 1);
            Found := True;
            return;
         end if;
      end loop;
   end Find_Header;

   --  Whether Data (from its first byte, after optional whitespace) reads
   --  "Number Generation obj" followed by a token boundary or the end.
   function Header_Matches
     (Data : Byte_Array; Number : Objects.Object_Number; Generation : Objects.Generation_Number) return Boolean
   is
      K : Natural := Data'First;

      procedure Skip_White is
      begin
         while K <= Data'Last and then Lexer.Is_Whitespace (Data (K)) loop
            K := K + 1;
         end loop;
      end Skip_White;

      --  Reads at most Width digits; Valid is False when there are none.
      procedure Read_Digits (Width : Positive; Value : out Long_Long_Integer; Valid : out Boolean) is
         Start : constant Natural := K;
      begin
         Value := 0;
         while K <= Data'Last and then Is_Digit (Data (K)) and then K - Start < Width loop
            Value := Value * 10 + Long_Long_Integer (Data (K)) - Character'Pos ('0');
            K := K + 1;
         end loop;
         Valid := K > Start and then (K > Data'Last or else not Is_Digit (Data (K)));
      end Read_Digits;

      N, G     : Long_Long_Integer;
      V1, V2   : Boolean;
      Before   : Natural;
   begin
      Skip_White;
      Read_Digits (10, N, V1);
      if not V1 or else N /= Long_Long_Integer (Number) then
         return False;
      end if;
      Before := K;
      Skip_White;
      if K = Before then
         return False;
      end if;
      Read_Digits (5, G, V2);
      if not V2 or else G /= Long_Long_Integer (Generation) then
         return False;
      end if;
      Before := K;
      Skip_White;
      if K = Before or else K + 2 > Data'Last
        or else Data (K .. K + 2) /= [Character'Pos ('o'), Character'Pos ('b'), Character'Pos ('j')]
      then
         return False;
      end if;
      K := K + 3;
      return K > Data'Last or else not Lexer.Is_Regular (Data (K));
   end Header_Matches;

   procedure Verify
     (Item       : in out Index;
      Op         : in out Budgets.Operation;
      Source     : in out Sources.Source;
      Consistent : out Boolean;
      Result     : out Status)
   is
      type Pending is record
         Offset     : Byte_Count;
         Number     : Objects.Object_Number;
         Generation : Objects.Generation_Number;
      end record;
      package Pending_Vectors is new Ada.Containers.Vectors (Positive, Pending);
      function Before (Left, Right : Pending) return Boolean is (Left.Offset < Right.Offset);
      package Sorting is new Pending_Vectors.Generic_Sorting (Before);

      Window : constant := 64;   --  enough for "nnnnnnnnnn ggggg obj" and some leading whitespace
      Length : constant Byte_Count := Source.Length;
      List   : Pending_Vectors.Vector;
      Buffer : Byte_Array (1 .. Sources.Max_Read);
      Base   : Byte_Count := 0;
      Filled : Natural := 0;
   begin
      Consistent := True;
      Item.Suspects.Clear;
      for C in Item.Entries.Iterate loop
         if Entry_Maps.Element (C).Kind = Offset_Entry then
            List.Append
              (Pending'(Entry_Maps.Element (C).Offset, Entry_Maps.Key (C), Entry_Maps.Element (C).Generation));
         end if;
      end loop;
      Sorting.Sort (List);
      for P of List loop
         Op.Charge (1, Result);
         if Result /= Success then
            return;
         end if;
         if P.Offset >= Length then
            Consistent := False;
            Item.Suspects.Insert (P.Number);
         else
            if P.Offset - Base + Window > Byte_Count (Filled) then   --  offsets ascend, so P.Offset >= Base
               if P.Offset - Base + 1 > Byte_Count (Filled) or else Base + Byte_Count (Filled) < Length then
                  Base := P.Offset;
                  Filled := Natural (Byte_Count'Min (Sources.Max_Read, Length - Base));
                  Source.Read_At (Base, Buffer (1 .. Filled), Result);
                  if Result /= Success then
                     Fail (Op, Diag.Source_Read_Failed, Base, Result, IO_Error);
                     return;
                  end if;
                  Op.Charge (Byte_Count (Filled) / 256 + 1, Result);
                  if Result /= Success then
                     return;
                  end if;
               end if;
            end if;
            declare
               First : constant Positive := Natural (P.Offset - Base) + 1;
               Last  : constant Natural := Natural'Min (Filled, First + Window - 1);
            begin
               if not Header_Matches (Buffer (First .. Last), P.Number, P.Generation) then
                  Consistent := False;
                  Item.Suspects.Insert (P.Number);
               end if;
            end;
         end if;
      end loop;
      Result := Success;
   end Verify;

   procedure Reconstruct
     (Item          : in out Index;
      Op            : in out Budgets.Operation;
      Source        : in out Sources.Source;
      Mode          : Rebuild_Mode;
      Header_At     : Byte_Count;
      Has_Header    : Boolean;
      Found_Objects : out Natural;
      Result        : out Status)
   is separate;

   procedure Add_Member
     (Item     : in out Index;
      Op       : in out Budgets.Operation;
      Number   : Objects.Object_Number;
      Stream   : Objects.Object_Number;
      Position : Natural;
      Result   : out Status)
   is
      Value : constant Xref_Entry := (Kind => Compressed_Entry, Stream => Stream, Index => Position, others => <>);
   begin
      Result := Success;
      if Number = 0 or else Number = Stream then
         return;
      end if;
      if Item.Entries.Contains (Number) then
         if Item.Members.Contains (Number) then
            Item.Entries.Replace (Number, Value);
         end if;
         return;
      end if;
      Op.Charge (1, Result);
      if Result /= Success then
         return;
      end if;
      if Item.Entries.Length >= Ada.Containers.Count_Type (Op.Profile.Object_Count) then
         Fail (Op, Diag.Limit_Exceeded, 0, Result, Resource_Limit_Exceeded);
         return;
      end if;
      Item.Entries.Insert (Number, Value);
      Item.Members.Insert (Number);
   end Add_Member;

   function In_File_Order (Item : Index) return Reference_Vectors.Vector is
      type Placed is record
         Offset   : Byte_Count;
         Position : Natural;   --  0 for a direct object, member index + 1 for a compressed one
         Ref      : Objects.Reference;
      end record;
      package Placed_Vectors is new Ada.Containers.Vectors (Positive, Placed);
      function Before (Left, Right : Placed) return Boolean is
        (Left.Offset < Right.Offset or else (Left.Offset = Right.Offset and then Left.Position < Right.Position));
      package Sorting is new Placed_Vectors.Generic_Sorting (Before);
      List   : Placed_Vectors.Vector;
      Answer : Reference_Vectors.Vector;
   begin
      for C in Item.Entries.Iterate loop
         declare
            Value : constant Xref_Entry := Entry_Maps.Element (C);
         begin
            case Value.Kind is
               when Free_Entry =>
                  null;
               when Offset_Entry =>
                  List.Append (Placed'(Value.Offset, 0, (Entry_Maps.Key (C), Value.Generation)));
               when Compressed_Entry =>
                  declare
                     Container : constant Entry_Maps.Cursor := Item.Entries.Find (Value.Stream);
                  begin
                     if Entry_Maps.Has_Element (Container) and then Entry_Maps.Element (Container).Kind = Offset_Entry
                     then
                        List.Append
                          (Placed'(Entry_Maps.Element (Container).Offset, Value.Index + 1, (Entry_Maps.Key (C), 0)));
                     end if;
                  end;
            end case;
         end;
      end loop;
      Sorting.Sort (List);
      for P of List loop
         Answer.Append (P.Ref);
      end loop;
      return Answer;
   end In_File_Order;

end Pdflib.Internal.Cross_References;
