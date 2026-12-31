separate (Pdflib.Internal.Cross_References)
--  Rebuilds the index by scanning the whole file for objects and trailers (repair).
procedure Reconstruct
  (Item          : in out Index;
   Op            : in out Budgets.Operation;
   Source        : in out Sources.Source;
   Mode          : Rebuild_Mode;
   Header_At     : Byte_Count;
   Has_Header    : Boolean;
   Found_Objects : out Natural;
   Result        : out Status)
is
   type Located is record
      Number     : Objects.Object_Number;
      Generation : Objects.Generation_Number;
      Offset     : Byte_Count;
   end record;
   package Located_Vectors is new Ada.Containers.Vectors (Positive, Located);

   Length    : constant Byte_Count := Source.Length;
   Back      : constant := 64;   --  bytes kept before a chunk for "N G" ahead of "obj"
   Margin    : constant := 8;    --  bytes a keyword and its following byte need
   Was_Quiet : constant Boolean := Op.Is_Quiet;
   Scanned   : Entry_Maps.Map;
   Streams_Found : Located_Vectors.Vector;
   Catalogs  : Located_Vectors.Vector;
   Root, Info, ID, Encrypt : Objects.Object;
   Has_Root, Has_Info, Has_ID, Has_Encrypt : Boolean := False;
   Trailers  : Natural := 0;
   Buffer    : Byte_Array (1 .. Sources.Max_Read);

   --  Failures that end the operation; every other failure of a probe
   --  only means the candidate is not an object.
   function Fatal (Value : Status) return Boolean is
     (Value in Resource_Limit_Exceeded | Cancelled | IO_Error | Internal_Error);

   procedure Merge_Trailer (Dict : Objects.Object) is
   begin
      Trailers := Trailers + 1;
      if Objects.Kind (Objects.Get (Dict, "Root")) = Objects.Reference_Object then
         Root := Objects.Get (Dict, "Root");
         Has_Root := True;
      end if;
      if Objects.Has_Key (Dict, "Info") then
         Info := Objects.Get (Dict, "Info");
         Has_Info := True;
      end if;
      if Objects.Has_Key (Dict, "ID") then
         ID := Objects.Get (Dict, "ID");
         Has_ID := True;
      end if;
      if Objects.Has_Key (Dict, "Encrypt") then
         Encrypt := Objects.Get (Dict, "Encrypt");
         Has_Encrypt := True;
      end if;
   end Merge_Trailer;

   --  Parses the dictionary after "trailer" at Offset (quietly).
   procedure Probe_Trailer (Offset : Byte_Count; Result : out Status) is
      Lex     : Lexer.Lexer;
      Dict    : Objects.Object;
      Charged : Byte_Count := 0;
      Probe   : Status;
   begin
      Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Offset, Length);
      Op.Set_Quiet (True);
      Parser.Parse_Object (Lex, Op, Dict, Charged, Probe, Repair => True);
      Op.Set_Quiet (Was_Quiet);
      Result := (if Fatal (Probe) then Probe else Success);
      if Probe = Success then
         if Charged > 0 then
            Op.Release_Work (Charged);
         end if;
         if Objects.Kind (Dict) = Objects.Dictionary_Object then
            Merge_Trailer (Dict);
         end if;
      end if;
   end Probe_Trailer;

   --  Records the object Number Generation parsed at Offset as Value: the last occurrence wins;
   --  catalogs, object streams and cross-reference streams are noted.
   procedure Record_Object
     (Offset : Byte_Count; Number, Generation : Long_Long_Integer; Value : Objects.Object; Is_Stream : Boolean;
      Result : out Status)
   is
      Found : constant Xref_Entry :=
        (Kind => Offset_Entry, Offset => Offset, Generation => Objects.Generation_Number (Generation),
         others => <>);
      Key   : constant Objects.Object_Number := Objects.Object_Number (Number);
      Here  : constant Located := (Key, Objects.Generation_Number (Generation), Offset);
      Position  : Entry_Maps.Cursor;
      Inserted  : Boolean;
   begin
      Result := Success;
      Scanned.Insert (Key, Found, Position, Inserted);
      if not Inserted then
         Scanned.Replace_Element (Position, Found);   --  the last occurrence wins
      end if;
      if Scanned.Length > Ada.Containers.Count_Type (Op.Profile.Object_Count) then
         Fail (Op, Diag.Limit_Exceeded, Offset, Result, Resource_Limit_Exceeded);
         return;
      end if;
      if Objects.Kind (Value) = Objects.Dictionary_Object then
         declare
            Kind_Name : constant Objects.Object := Objects.Get (Value, "Type");
         begin
            if Objects.Is_Name (Kind_Name, "Catalog") then
               Catalogs.Append (Here);
            elsif Is_Stream and then Objects.Is_Name (Kind_Name, "ObjStm") then
               Streams_Found.Append (Here);
            elsif Is_Stream and then Objects.Is_Name (Kind_Name, "XRef") then
               Merge_Trailer (Value);
            end if;
         end;
      end if;
   end Record_Object;

   --  Parses, quietly, the object whose header starts at Offset: Value is the object and Is_Stream
   --  tells whether "stream" follows it. Probe is a failure when it does not parse; a failure
   --  after the object that is not fatal is forgiven.
   procedure Parse_Probe
     (Offset : Byte_Count; Value : out Objects.Object; Charged : in out Byte_Count; Is_Stream : out Boolean;
      Probe : out Status)
   is
      Lex       : Lexer.Lexer;
      Token     : Lexer.Token;
   begin
      Value := Objects.Null_Value;
      Is_Stream := False;
      Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Offset, Length);
      Op.Set_Quiet (True);
      for K in 1 .. 3 loop
         Lex.Next (Token, Probe);
         exit when Probe /= Success;
      end loop;
      if Probe = Success then
         Parser.Parse_Object (Lex, Op, Value, Charged, Probe, Repair => True);
      end if;
      if Probe = Success then
         Lex.Next (Token, Probe);
         Is_Stream := Probe = Success and then Lex.Is_Keyword (Token, "stream");
         Probe := (if Fatal (Probe) then Probe else Success);
      end if;
      Op.Set_Quiet (Was_Quiet);
   end Parse_Probe;

   --  Parses the object whose header "Number Generation obj" starts at
   --  Offset (quietly) and records it when it parses.
   procedure Probe_Object (Offset : Byte_Count; Number, Generation : Long_Long_Integer; Result : out Status) is
      Value     : Objects.Object;
      Charged   : Byte_Count := 0;
      Probe     : Status;
      Is_Stream : Boolean := False;
   begin
      Result := Success;
      if Number < 1 or else Number > Long_Long_Integer (Op.Profile.Max_Object_Number)
        or else Generation > 65_535
      then
         return;
      end if;
      Op.Charge (1, Result);
      if Result /= Success then
         return;
      end if;
      Parse_Probe (Offset, Value, Charged, Is_Stream, Probe);
      if Probe /= Success then
         Result := (if Fatal (Probe) then Probe else Success);
         return;
      end if;
      if Charged > 0 then
         Op.Release_Work (Charged);
      end if;
      Record_Object (Offset, Number, Generation, Value, Is_Stream, Result);
   end Probe_Object;

   --  Whether Word starts at Buffer (At_Index).
   function Matches (At_Index : Positive; Last : Natural; Word : String) return Boolean is
   begin
      if At_Index + Word'Length - 1 > Last then
         return False;
      end if;
      for K in Word'Range loop
         if Buffer (At_Index + K - Word'First) /= Character'Pos (Word (K)) then
            return False;
         end if;
      end loop;
      return True;
   end Matches;

   --  Looks back from "obj" at Buffer (At_Index) for "N G " at a token
   --  boundary; Start is the index of N's first digit.
   procedure Header_Before
     (At_Index : Positive; Base : Byte_Count; Valid : out Boolean; Start : out Natural;
      Number, Generation : out Long_Long_Integer)
   is
      K : Integer := At_Index - 1;

      function Space_Run return Boolean is
         Before : constant Integer := K;
      begin
         while K >= Buffer'First and then Lexer.Is_Whitespace (Buffer (K)) loop
            K := K - 1;
         end loop;
         return K < Before and then K >= Buffer'First;
      end Space_Run;

      procedure Digit_Run (Width : Positive; Value : out Long_Long_Integer; Ok : out Boolean) is
         Last_Digit : constant Integer := K;
         Scale      : Long_Long_Integer := 1;
      begin
         Value := 0;
         while K >= Buffer'First and then Is_Digit (Buffer (K)) and then Last_Digit - K < Width loop
            Value := Value + Scale * (Long_Long_Integer (Buffer (K)) - Character'Pos ('0'));
            Scale := Scale * 10;
            K := K - 1;
         end loop;
         Ok := K < Last_Digit and then (K < Buffer'First or else not Is_Digit (Buffer (K)));
      end Digit_Run;

      Ok : Boolean;
   begin
      Valid := False;
      Start := 0;
      Number := 0;
      Generation := 0;
      if not Space_Run then
         return;
      end if;
      Digit_Run (5, Generation, Ok);
      if not Ok or else not Space_Run then
         return;
      end if;
      Digit_Run (10, Number, Ok);
      if not Ok then
         return;
      end if;
      --  Before N: a token boundary, or the start of the file.
      if K < Buffer'First then
         Valid := Base = 0;
      else
         Valid := not Lexer.Is_Regular (Buffer (K));
      end if;
      Start := K + 1;
   end Header_Before;

   Next_Check : Byte_Count := 0;   --  absolute offset of the next byte that may start a keyword

   --  Whether "obj", ending at a token boundary, starts at Buffer (I).
   function Object_Keyword (I : Positive; Count : Natural) return Boolean is
     (Buffer (I) = Character'Pos ('o') and then Matches (I, Count, "obj")
      and then (I + 3 > Count or else not Lexer.Is_Regular (Buffer (I + 3))));

   --  Whether "trailer", delimited on both sides, starts at Buffer (I) of the chunk read at Base.
   function Trailer_Keyword (I : Positive; Base : Byte_Count; Count : Natural) return Boolean is
     (Buffer (I) = Character'Pos ('t') and then Matches (I, Count, "trailer")
      and then (I + 7 > Count or else not Lexer.Is_Regular (Buffer (I + 7)))
      and then ((I = 1 and then Base = 0) or else (I > 1 and then not Lexer.Is_Regular (Buffer (I - 1)))));

   --  Probes an object or trailer keyword at Buffer (I) of the chunk read at Base. Result is a
   --  fatal failure only.
   procedure Scan_Byte (I : Positive; Base : Byte_Count; Count : Natural) is
   begin
      if Object_Keyword (I, Count) then
         declare
            Valid              : Boolean;
            Start              : Natural;
            Number, Generation : Long_Long_Integer;
         begin
            Header_Before (I, Base, Valid, Start, Number, Generation);
            if Valid then
               Probe_Object (Base + Byte_Count (Start - 1), Number, Generation, Result);
            end if;
         end;
      elsif Trailer_Keyword (I, Base, Count) then
         Probe_Trailer (Base + Byte_Count (I - 1 + 7), Result);
      end if;
   end Scan_Byte;

   --  Scans the whole file chunk by chunk for objects and trailers. Halt is True on a failure.
   procedure Scan_File (Halt : out Boolean) is
   begin
      Halt := True;
      while Next_Check < Length loop
         declare
            Base   : constant Byte_Count := (if Next_Check > Back then Next_Check - Back else 0);
            Count  : constant Natural := Natural (Byte_Count'Min (Sources.Max_Read, Length - Base));
            At_End : constant Boolean := Base + Byte_Count (Count) = Length;
            Stop   : constant Natural := (if At_End then Count else Count - Margin);
         begin
            Source.Read_At (Base, Buffer (1 .. Count), Result);
            if Result /= Success then
               Fail (Op, Diag.Source_Read_Failed, Base, Result, IO_Error);
               return;
            end if;
            Op.Charge (Byte_Count (Count) / 256 + 1, Result);
            if Result /= Success then
               return;
            end if;
            for I in Natural (Next_Check - Base) + 1 .. Stop loop
               Scan_Byte (I, Base, Count);
               if Result /= Success then
                  return;
               end if;
            end loop;
            exit when At_End;
            Next_Check := Base + Byte_Count (Stop);
         end;
      end loop;
      Halt := False;
   end Scan_File;

   --  Replaces the index entries by the scanned ones as Mode says. Halt is True on a failure.
   procedure Apply_Mode (Halt : out Boolean) is
   begin
      Halt := True;
      case Mode is
         when Replace_All =>
            Item.Entries := Scanned;
         when Replace_Inconsistent =>
            for N of Item.Suspects loop
               if Scanned.Contains (N) then
                  Item.Entries.Replace (N, Scanned.Element (N));
               else
                  Item.Entries.Exclude (N);
               end if;
            end loop;
            for C in Scanned.Iterate loop
               if not Item.Entries.Contains (Entry_Maps.Key (C)) then
                  Item.Entries.Insert (Entry_Maps.Key (C), Entry_Maps.Element (C));
               end if;
            end loop;
            if Item.Entries.Length > Ada.Containers.Count_Type (Op.Profile.Object_Count) then
               Fail (Op, Diag.Limit_Exceeded, 0, Result, Resource_Limit_Exceeded);
               return;
            end if;
      end case;
      Halt := False;
   end Apply_Mode;

   --  Whether the scanned object at Place is the indexed one.
   function Current (Place : Located) return Boolean is
      Position : constant Entry_Maps.Cursor := Item.Entries.Find (Place.Number);
   begin
      return Entry_Maps.Has_Element (Position)
        and then Entry_Maps.Element (Position).Kind = Offset_Entry
        and then Entry_Maps.Element (Position).Offset = Place.Offset;
   end Current;

   --  Containers and catalogs count only where their scanned object is the indexed one.
   procedure Find_Containers is
   begin
      for Place of Streams_Found loop
         if Current (Place) and then Place.Generation = 0 and then not Item.Stream_List.Contains (Place.Number)
         then
            Item.Stream_List.Append (Place.Number);
         end if;
      end loop;
      for Place of reverse Catalogs loop
         if Current (Place) then
            Item.Catalog := (Place.Number, Place.Generation);
            Item.Has_Catalog := True;
            exit;
         end if;
      end loop;
   end Find_Containers;

   --  Builds the trailer of a fully rebuilt index from the merged trailer entries; the /Root falls
   --  back to the last catalog found. Halt is True when no usable root exists.
   procedure Rebuild_Trailer (Halt : out Boolean) is
      Builder  : Objects.Dictionary_Builder;
      Inserted : Boolean;
      Root_Ok  : Boolean := Has_Root;
   begin
      Halt := True;
      if Root_Ok then
         declare
            Position : constant Entry_Maps.Cursor :=
              Item.Entries.Find (Objects.Reference_Value (Root).Number);
         begin
            --  A root missing from the scanned objects may be an object stream member.
            Root_Ok :=
              (if Entry_Maps.Has_Element (Position) then Entry_Maps.Element (Position).Kind /= Free_Entry
               else not Item.Stream_List.Is_Empty);
         end;
      end if;
      if not Root_Ok and then Item.Has_Catalog then
         Root := Objects.Make_Reference (Item.Catalog);
         Root_Ok := True;
      end if;
      if not Root_Ok then
         Fail (Op, Diag.Trailer_Malformed, 0, Result);
         return;
      end if;
      Builder.Insert ("Root", Root, Inserted);
      if Has_Info then
         Builder.Insert ("Info", Info, Inserted);
      end if;
      if Has_ID then
         Builder.Insert ("ID", ID, Inserted);
      end if;
      if Has_Encrypt then
         Builder.Insert ("Encrypt", Encrypt, Inserted);
      end if;
      Builder.Finish (Item.Trailer);
      Halt := False;
   end Rebuild_Trailer;

   Halt : Boolean;
begin
   Found_Objects := 0;
   if Has_Header then
      Read_Header (Item, Op, Source, Header_At, Result);
      if Result /= Success then
         return;
      end if;
   else
      Item.Version := (Major => 1, Minor => 7);
   end if;
   Scan_File (Halt);
   if Halt then
      return;
   end if;
   Found_Objects := Natural (Scanned.Length);
   if Scanned.Is_Empty then
      Fail (Op, Diag.Xref_Malformed, 0, Result);
      return;
   end if;
   Item.Stream_List.Clear;
   Item.Members.Clear;
   Item.Has_Catalog := False;
   Apply_Mode (Halt);
   if Halt then
      return;
   end if;
   Item.Suspects.Clear;
   Find_Containers;
   if Mode = Replace_All then
      Rebuild_Trailer (Halt);
      if Halt then
         return;
      end if;
      Item.Revisions := Natural'Max (1, Trailers);
      Item.Streams := False;
      if Has_Encrypt and then Objects.Kind (Encrypt) not in Objects.Reference_Object | Objects.Dictionary_Object
      then
         Fail (Op, Diag.Encryption_Malformed, 0, Result);
         return;
      end if;
   end if;
   Item.Rebuilt := True;
   Result := Success;
end Reconstruct;
