separate (Pdflib.Internal.Cross_References)
--  Reads the header, startxref and every revision of the cross-reference data into Item.
procedure Load
  (Item      : in out Index;
   Op        : in out Budgets.Operation;
   Source    : in out Sources.Source;
   Result    : out Status;
   Header_At : Byte_Count := 0;
   Shift     : Byte_Count := 0)
is
   Visited : Offset_Sets.Set;
   Next    : Byte_Count;
   Has_Next : Boolean := True;
   Is_Newest : Boolean := True;

   procedure Merge (Part : Revision) is
      Position : Entry_Maps.Cursor;
      Inserted : Boolean;
   begin
      for C in Part.Entries.Iterate loop
         Item.Entries.Insert (Entry_Maps.Key (C), Entry_Maps.Element (C), Position, Inserted);
      end loop;
   end Merge;

   function Visit (Offset : Byte_Count) return Boolean is
   begin
      if Visited.Contains (Offset) then
         return False;
      end if;
      Visited.Insert (Offset);
      return True;
   end Visit;

   --  Decision D4 (ISO 32000-1 §7.5.8.4): the stream entries Extra supply entries the table Part
   --  omits or lists as free; an in-use table entry that the stream contradicts is a conflict.
   --  Halt is True on a conflict.
   procedure Supplement (Part : in out Revision; Extra : Revision; Halt : out Boolean) is
      Position : Entry_Maps.Cursor;
      Inserted : Boolean;
   begin
      Halt := True;
      for C in Extra.Entries.Iterate loop
         Part.Entries.Insert (Entry_Maps.Key (C), Entry_Maps.Element (C), Position, Inserted);
         if not Inserted then
            if Entry_Maps.Element (Position).Kind = Free_Entry then
               Part.Entries.Replace_Element (Position, Entry_Maps.Element (C));
            elsif Entry_Maps.Element (Position) /= Entry_Maps.Element (C) then
               Fail (Op, Diag.Xref_Malformed, Next, Result);
               return;
            end if;
         end if;
      end loop;
      Halt := False;
   end Supplement;

   --  Hybrid file: the XRefStm of the table trailer Section supplements this same revision Part.
   --  Halt is True when Load must return.
   procedure Read_Hybrid (Section : Objects.Object; Part : in out Revision; Halt : out Boolean) is
      Stm   : constant Objects.Object := Objects.Get (Section, "XRefStm");
      Extra : Revision;
      Ignored : Objects.Object;
   begin
      Halt := True;
      if Objects.Kind (Stm) /= Objects.Integer_Object or else Objects.Integer_Value (Stm) <= 0
        or else Objects.Integer_Value (Stm) >= Long_Long_Integer (Source.Length - Shift)
      then
         Fail (Op, Diag.Xref_Bad_Offset, Next, Result);
         return;
      end if;
      if not Visit (Byte_Count (Objects.Integer_Value (Stm)) + Shift) then
         Fail (Op, Diag.Xref_Cycle, Next, Result);
         return;
      end if;
      Parse_Stream (Op, Source, Byte_Count (Objects.Integer_Value (Stm)) + Shift, Extra, Ignored, Result,
                    Shift);
      if Result /= Success then
         return;
      end if;
      Supplement (Part, Extra, Halt);
   end Read_Hybrid;

   --  Parses the revision at Next (table or stream) into Part and its trailer Section. Halt is
   --  True when Load must return.
   procedure Read_Revision (Part : in out Revision; Section : out Objects.Object; Halt : out Boolean) is
      Is_Table : Boolean;
   begin
      Halt := True;
      Section := Objects.Null_Value;
      Starts_With_Xref (Op, Source, Next, Is_Table, Result);
      if Result /= Success then
         return;
      end if;
      if Is_Table then
         Parse_Table (Op, Source, Next, Part, Section, Result, Shift);
         if Result /= Success then
            return;
         end if;
         if Objects.Has_Key (Section, "XRefStm") then
            Read_Hybrid (Section, Part, Halt);
            if Halt then
               return;
            end if;
         end if;
      else
         Parse_Stream (Op, Source, Next, Part, Section, Result, Shift);
         if Result /= Success then
            return;
         end if;
         if Is_Newest then
            Item.Streams := True;
         end if;
      end if;
      Halt := False;
   end Read_Revision;

   --  Follows /Prev of Section to the previous revision. Halt is True on a bad offset.
   procedure Follow_Prev (Section : Objects.Object; Halt : out Boolean) is
      Prev : constant Objects.Object := Objects.Get (Section, "Prev");
   begin
      Halt := False;
      if Objects.Is_Null (Prev) then
         Has_Next := False;
      elsif Objects.Kind (Prev) /= Objects.Integer_Object or else Objects.Integer_Value (Prev) < 0
        or else Objects.Integer_Value (Prev) >= Long_Long_Integer (Source.Length - Shift)
      then
         Fail (Op, Diag.Xref_Bad_Offset, Next, Result);
         Halt := True;
      else
         Next := Byte_Count (Objects.Integer_Value (Prev)) + Shift;
      end if;
   end Follow_Prev;

   --  Checks the /Encrypt and /Root entries of the newest trailer.
   procedure Check_Trailer is
   begin
      --  An /Encrypt entry is authenticated by Pdflib.Documents before any
      --  ordinary object is parsed (Internal.Security).
      if Objects.Has_Key (Item.Trailer, "Encrypt")
        and then Objects.Kind (Objects.Get (Item.Trailer, "Encrypt"))
                   not in Objects.Reference_Object | Objects.Dictionary_Object
      then
         Fail (Op, Diag.Encryption_Malformed, 0, Result);
         return;
      end if;
      if Objects.Kind (Objects.Get (Item.Trailer, "Root")) /= Objects.Reference_Object then
         Fail (Op, Diag.Trailer_Malformed, 0, Result);
         return;
      end if;
      Result := Success;
   end Check_Trailer;
begin
   Read_Header (Item, Op, Source, Header_At, Result);
   if Result /= Success then
      return;
   end if;
   Read_Tail (Op, Source, Next, Result);
   if Result /= Success then
      return;
   end if;
   if Shift > 0 then
      if Next >= Source.Length - Shift then
         Fail (Op, Diag.Startxref_Missing, Next, Result);
         return;
      end if;
      Next := Next + Shift;
   end if;
   while Has_Next loop
      if not Visit (Next) then
         Fail (Op, Diag.Xref_Cycle, Next, Result);
         return;
      end if;
      Item.Revisions := Item.Revisions + 1;
      if Item.Revisions > Natural (Op.Profile.Revision_Count) then
         Fail (Op, Diag.Limit_Exceeded, Next, Result, Resource_Limit_Exceeded);
         return;
      end if;
      declare
         Part     : Revision;
         Section  : Objects.Object;
         Halt     : Boolean;
      begin
         Read_Revision (Part, Section, Halt);
         if Halt then
            return;
         end if;
         Merge (Part);
         if Item.Entries.Length > Ada.Containers.Count_Type (Op.Profile.Object_Count) then
            Fail (Op, Diag.Limit_Exceeded, Next, Result, Resource_Limit_Exceeded);
            return;
         end if;
         if Is_Newest then
            Item.Trailer := Section;
            Is_Newest := False;
         end if;
         Follow_Prev (Section, Halt);
         if Halt then
            return;
         end if;
      end;
   end loop;
   Check_Trailer;
end Load;
