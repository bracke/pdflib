with Ada.Unchecked_Deallocation;
with Pdflib.Diagnostics;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Lexer;

package body Pdflib.Internal.Resolver is

   use type Objects.Object_Kind;
   use type Objects.Object_Number;
   use type Objects.Generation_Number;
   use type Lexer.Token_Kind;
   use type Cross_References.Entry_Kind;

   package Diag renames Pdflib.Diagnostics;

   procedure Free_Data is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);
   procedure Free_Index is new Ada.Unchecked_Deallocation (Stream_Index, Stream_Index_Access);

   procedure Free (Item : in out Stream_Index_Access) is
   begin
      if Item /= null then
         Free_Data (Item.Data);
         Free_Index (Item);
      end if;
   end Free;

   function Index_Bytes (Item : Stream_Index) return Byte_Count is
     (Byte_Count (Item.Data'Length) + Byte_Count (Item.Count) * 16 + 64);


   overriding procedure Finalize (Item : in out Store) is
   begin
      Item.Cache.Clear;
   end Finalize;

   protected body Object_Cache is
      procedure Lookup (Number : Objects.Object_Number; Item : out Objects.Object; Found : out Boolean) is
         Position : constant Object_Maps.Cursor := Map.Find (Number);
      begin
         Found := Object_Maps.Has_Element (Position);
         Item := (if Found then Object_Maps.Element (Position) else Objects.Null_Value);
      end Lookup;

      procedure Insert
        (Number : Objects.Object_Number; Item : Objects.Object; Bytes : Byte_Count; Pool : in out Budgets.Pool;
         Limit  : Byte_Count)
      is
         Granted : Status;
      begin
         if Map.Contains (Number) or else Bytes > Limit or else Pool.Reserved > Limit - Bytes then
            return;   --  not cached; the caller still has its validated copy
         end if;
         Pool.Reserve (Bytes, Granted);
         if Granted = Success then
            Map.Insert (Number, Item);
            Size := Size + Bytes;
         end if;
      end Insert;

      procedure Lookup_Stream (Number : Objects.Object_Number; Item : out Stream_Index_Access; Found : out Boolean) is
         Position : constant Index_Maps.Cursor := Indexes.Find (Number);
      begin
         Found := Index_Maps.Has_Element (Position);
         Item := (if Found then Index_Maps.Element (Position) else null);
      end Lookup_Stream;

      procedure Insert_Stream
        (Number : Objects.Object_Number; Item : Stream_Index_Access; Pool : in out Budgets.Pool;
         Limit  : Byte_Count; Inserted : out Boolean)
      is
         Bytes   : constant Byte_Count := Index_Bytes (Item.all);
         Granted : Status;
      begin
         Inserted := False;
         if Indexes.Contains (Number) or else Bytes > Limit or else Pool.Reserved > Limit - Bytes then
            return;
         end if;
         Pool.Reserve (Bytes, Granted);
         if Granted = Success then
            Indexes.Insert (Number, Item);
            Inserted := True;
            Size := Size + Bytes;
         end if;
      end Insert_Stream;

      procedure Clear is
      begin
         for Item of Indexes loop
            declare
               Copy : Stream_Index_Access := Item;
            begin
               Free (Copy);
            end;
         end loop;
         Indexes.Clear;
         Map.Clear;
         Size := 0;
      end Clear;
      function Bytes return Byte_Count is (Size);
      function Count return Natural is (Natural (Map.Length));
   end Object_Cache;

   procedure Initialize
     (Item : in out Store; Session : Session_Handle; Document_Bytes : Byte_Count; Cache_Bytes : Byte_Count)
   is
   begin
      Item.Doc_Pool.Bind (Session, Document_Bytes);
      Item.Cache_Pool.Bind (Session, Cache_Bytes);
      Item.Cache_Limit := Cache_Bytes;
   end Initialize;

   function Source (Item : not null access Store) return not null access Sources.Source is
     (Item.Doc_Source'Access);

   function Index (Item : not null access Store) return not null access Cross_References.Index is
     (Item.Doc_Index'Access);

   function Account (Item : not null access Store) return not null access Budgets.Pool is (Item.Doc_Pool'Access);

   function Cached_Bytes (Item : Store) return Byte_Count is (Item.Cache.Bytes);
   function Cached_Objects (Item : Store) return Natural is (Item.Cache.Count);

   procedure Set_Repair (Item : in out Store; Value : Boolean) is
   begin
      Item.Repairing := Value;
   end Set_Repair;

   function Repair (Item : Store) return Boolean is (Item.Repairing);

   procedure Reset_Cache (Item : in out Store) is
   begin
      Item.Cache.Clear;
      Item.Cache_Pool.Release (Item.Cache_Pool.Reserved);
   end Reset_Cache;

   procedure Publish (Walk : in out Traversal; Number : Objects.Object_Number; Item : Objects.Object;
                      Charged : Byte_Count)
   is
   begin
      Walk.Owner.Cache.Insert (Number, Item, Objects.Footprint (Item), Walk.Owner.Cache_Pool, Walk.Owner.Cache_Limit);
      --  The operation's temporary charge for the parsed nodes ends here:
      --  either the cache now accounts for them, or the caller's copy is
      --  bounded by the operation that requested it and released with it.
      pragma Unreferenced (Charged);
   end Publish;

   procedure Missing (Walk : in out Traversal; Ref : Objects.Reference; Item : out Objects.Object;
                      Result : out Status)
   is
   begin
      Walk.Op.Note (Diag.Object_Missing, Diag.Warning, Object => Long_Long_Integer (Ref.Number),
                    Generation => Long_Long_Integer (Ref.Generation));
      Item := Objects.Null_Value;
      Result := Success;
   end Missing;

   --  Resolves the object with the cycle guard already taken for Ref.Number.
   procedure Load_Compressed
     (Walk   : in out Traversal;
      Ref    : Objects.Reference;
      Value  : Cross_References.Xref_Entry;
      Item   : out Objects.Object;
      Result : out Status);

   procedure Resolve
     (Walk   : in out Traversal;
      Ref    : Objects.Reference;
      Item   : out Objects.Object;
      Result : out Status)
   is
      Value   : Cross_References.Xref_Entry;
      Found   : Boolean;
      Cached  : Boolean;
      Saved   : Budgets.Location;

      --  Whether the entry's generation does not match Ref.
      function Stale return Boolean is
        ((Value.Kind = Cross_References.Offset_Entry and then Value.Generation /= Ref.Generation)
         or else (Value.Kind = Cross_References.Compressed_Entry and then Ref.Generation /= 0));

      --  Parses the object at its offset in the file, decrypts and publishes it.
      procedure Load_Direct is
         Lex     : Lexer.Lexer;
         Charged : Byte_Count;
      begin
         Lex.Initialize (Walk.Owner.Doc_Source'Access, Walk.Op, Value.Offset, Walk.Owner.Doc_Source.Length);
         Parser.Parse_Indirect (Lex, Walk.Op.all, Ref, Walk, Item, Charged, Result, Repair => Walk.Owner.Repairing);
         --  Strings of objects in the file are encrypted with the object's key
         --  (§7.6.2); members of object streams come decrypted with their container.
         if Result = Success and then Sources.Security (Walk.Owner.Doc_Source'Access).Active then
            Sources.Security (Walk.Owner.Doc_Source'Access).Decrypt_Strings
              (Walk.Op.all, Item, Ref.Number, Ref.Generation, Result);
         end if;
         if Result = Success then
            Publish (Walk, Ref.Number, Item, Charged);
         end if;
      end Load_Direct;
   begin
      Item := Objects.Null_Value;
      if Ref.Number = 0 then
         Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
         return;
      end if;
      Walk.Owner.Cache.Lookup (Ref.Number, Item, Cached);
      Walk.Owner.Doc_Index.Find (Ref.Number, Value, Found);
      if not Found or else Value.Kind = Cross_References.Free_Entry then
         Missing (Walk, Ref, Item, Result);
         return;
      end if;
      if Stale then
         Missing (Walk, Ref, Item, Result);
         return;
      end if;
      if Cached then
         Result := Success;
         return;
      end if;
      Walk.Op.Charge (1, Result);
      if Result /= Success then
         return;
      end if;
      if Walk.Active.Contains (Ref.Number) then
         Walk.Op.Fail (Diag.Object_Cycle, Invalid_Document, Result, Object => Long_Long_Integer (Ref.Number),
                       Generation => Long_Long_Integer (Ref.Generation));
         return;
      end if;
      if Natural (Walk.Active.Length) >= Natural (Walk.Op.Profile.Reference_Depth) then
         Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result,
                       Object => Long_Long_Integer (Ref.Number), Generation => Long_Long_Integer (Ref.Generation));
         return;
      end if;
      Walk.Active.Insert (Ref.Number);
      --  Diagnostics raised while this object is parsed name it.
      Saved := Walk.Op.Here;
      Walk.Op.Set_Object (Long_Long_Integer (Ref.Number), Long_Long_Integer (Ref.Generation));
      if Value.Kind = Cross_References.Offset_Entry then
         Load_Direct;
      else
         Load_Compressed (Walk, Ref, Value, Item, Result);
      end if;
      Walk.Op.Set_Location (Saved);
      Walk.Active.Delete (Ref.Number);
      if Result /= Success then
         Item := Objects.Null_Value;
      end if;
   end Resolve;

   --  Validated header of one object stream: decoded bytes plus N strictly
   --  increasing member offsets (relative to the data, First included).
   procedure Build_Index_At
     (Walk   : in out Traversal;
      Number : Objects.Object_Number;
      Index  : out Stream_Index_Access;
      Result : out Status)
   is
      Container_Entry : Cross_References.Xref_Entry;
      Found           : Boolean;
      Container       : Objects.Object;
      Data            : Byte_Buffers.Owned;

      procedure Bad (Offset : Long_Long_Integer := Diag.No_Value) is
      begin
         Walk.Op.Fail (Diag.Object_Stream_Malformed, Invalid_Document, Result, Offset);
      end Bad;

      --  Whether /N or /First is out of range.
      function Bad_Header (N_Obj, First_Obj : Objects.Object) return Boolean is
        (Objects.Kind (N_Obj) /= Objects.Integer_Object or else Objects.Kind (First_Obj) /= Objects.Integer_Object
         or else Objects.Integer_Value (N_Obj) < 1
         or else Objects.Integer_Value (N_Obj) > Long_Long_Integer (Walk.Op.Profile.Object_Count)
         or else Objects.Integer_Value (First_Obj) < 0);

      --  Whether header pair K (0-based) of Built, with First and Length of
      --  the decoded data and the object numbers Seen so far, is invalid.
      function Bad_Pair
        (K                          : Natural;
         Number_Token, Offset_Token : Lexer.Token;
         First, Length              : Long_Long_Integer;
         Built                      : Stream_Index_Access;
         Seen                       : Number_Sets.Set) return Boolean
      is
        (Number_Token.Kind /= Lexer.Integer_Token or else Offset_Token.Kind /= Lexer.Integer_Token
         or else Number_Token.Integer < 1
         or else Number_Token.Integer > Long_Long_Integer (Walk.Op.Profile.Max_Object_Number)
         or else Offset_Token.Integer < 0
         or else Offset_Token.Integer >= Length - First
         or else (K > 0 and then First + Offset_Token.Integer <= Long_Long_Integer (Built.Offsets (K)))
         or else Seen.Contains (Objects.Object_Number (Number_Token.Integer)));

      --  Reads the N header pairs into Built; frees Built when one is invalid.
      procedure Read_Pairs
        (Lex           : in out Lexer.Lexer;
         Built         : in out Stream_Index_Access;
         N             : Natural;
         First, Length : Long_Long_Integer)
      is
         Seen : Number_Sets.Set;
      begin
         for K in 0 .. N - 1 loop
            declare
               Number_Token, Offset_Token : Lexer.Token;
            begin
               Lex.Next (Number_Token, Result);
               if Result = Success then
                  Lex.Next (Offset_Token, Result);
               end if;
               if Result /= Success then
                  Free (Built);
                  return;
               end if;
               if Bad_Pair (K, Number_Token, Offset_Token, First, Length, Built, Seen) then
                  Free (Built);
                  Bad (Long_Long_Integer (Number_Token.Start));
                  return;
               end if;
               Seen.Insert (Objects.Object_Number (Number_Token.Integer));
               Built.Numbers (K + 1) := Objects.Object_Number (Number_Token.Integer);
               Built.Offsets (K + 1) := Byte_Count (First + Offset_Token.Integer);
            end;
         end loop;
      end Read_Pairs;

      --  Builds the index of the decoded Data from /N and /First.
      procedure Index_Stream (N_Obj, First_Obj : Objects.Object) is
         N      : constant Natural := Natural (Objects.Integer_Value (N_Obj));
         First  : constant Long_Long_Integer := Objects.Integer_Value (First_Obj);
         Length : constant Long_Long_Integer := Long_Long_Integer (Data.Length);
         Local  : aliased Sources.Source;
         Lex    : Lexer.Lexer;
         Token  : Lexer.Token;
         Built  : Stream_Index_Access;
      begin
         --  Each header pair takes at least four bytes ("1 0 "), so N is
         --  bounded by the decoded header before any table is allocated.
         if First > Length or else Long_Long_Integer (N) > (First + 1) / 4 then
            Bad (First);
            return;
         end if;
         Built := new Stream_Index'(Count => N, Data => new Byte_Array'(Data.Data.all), First => Byte_Count (First),
                                     Numbers => [others => 0], Offsets => [others => 0]);
         Data.Free;
         Local.Borrow_Memory (Built.Data);
         Lex.Initialize (Local'Unchecked_Access, Walk.Op, 0, Byte_Count (First));
         Read_Pairs (Lex, Built, N, First, Length);
         if Result /= Success then
            return;
         end if;
         Lex.Next (Token, Result);
         if Result /= Success then
            Free (Built);
            return;
         end if;
         if Token.Kind /= Lexer.End_Of_Input then
            Free (Built);
            Bad (Long_Long_Integer (Token.Start));
            return;
         end if;
         Index := Built;
      end Index_Stream;
   begin
      Index := null;
      --  The container must be an ordinary (offset) entry: object streams are
      --  never stored inside object streams.
      Walk.Owner.Doc_Index.Find (Number, Container_Entry, Found);
      if not Found or else Container_Entry.Kind /= Cross_References.Offset_Entry
        or else Container_Entry.Generation /= 0
      then
         Bad;
         return;
      end if;
      Resolve (Walk, (Number, 0), Container, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Container) /= Objects.Stream_Object
        or else not Objects.Is_Name (Objects.Get (Objects.Stream_Dictionary (Container), "Type"), "ObjStm")
      then
         Bad;
         return;
      end if;
      declare
         Dict      : constant Objects.Object := Objects.Stream_Dictionary (Container);
         N_Obj     : constant Objects.Object := Objects.Get (Dict, "N");
         First_Obj : constant Objects.Object := Objects.Get (Dict, "First");
      begin
         if Bad_Header (N_Obj, First_Obj) then
            Bad;
            return;
         end if;
         Filters.Decode_Stream (Walk.Op.all, Walk.Owner.Doc_Source, Container, Data, Result);
         if Result /= Success then
            return;
         end if;
         Index_Stream (N_Obj, First_Obj);
         if Result /= Success then
            return;
         end if;
      end;
      Result := Success;
   end Build_Index_At;

   --  As Build_Index_At, with the object stream as the location of its diagnostics (offsets are then
   --  positions in its decoded data).
   procedure Build_Index
     (Walk   : in out Traversal;
      Number : Objects.Object_Number;
      Index  : out Stream_Index_Access;
      Result : out Status)
   is
      Saved : constant Budgets.Location := Walk.Op.Here;
   begin
      Walk.Op.Set_Object (Long_Long_Integer (Number), 0);
      Build_Index_At (Walk, Number, Index, Result);
      Walk.Op.Set_Location (Saved);
   end Build_Index;

   procedure Load_Compressed
     (Walk   : in out Traversal;
      Ref    : Objects.Reference;
      Value  : Cross_References.Xref_Entry;
      Item   : out Objects.Object;
      Result : out Status)
   is
      Index     : Stream_Index_Access;
      Cached    : Boolean;
      Temporary : Boolean := False;
      Token     : Lexer.Token;
   begin
      Item := Objects.Null_Value;
      if Value.Stream = Ref.Number then
         Walk.Op.Fail (Diag.Object_Stream_Malformed, Invalid_Document, Result);
         return;
      end if;
      Walk.Owner.Cache.Lookup_Stream (Value.Stream, Index, Cached);
      if not Cached then
         if Walk.Active.Contains (Value.Stream) then
            Walk.Op.Fail (Diag.Object_Cycle, Invalid_Document, Result, Object => Long_Long_Integer (Value.Stream),
                          Generation => 0);
            return;
         end if;
         Build_Index (Walk, Value.Stream, Index, Result);
         if Result /= Success then
            return;
         end if;
         Walk.Owner.Cache.Insert_Stream (Value.Stream, Index, Walk.Owner.Cache_Pool, Walk.Owner.Cache_Limit, Cached);
         Temporary := not Cached;
      end if;
      declare
         Local : aliased Sources.Source;
         procedure Done is
         begin
            if Temporary then
               Free (Index);
            end if;
         end Done;
      begin
         if Value.Index >= Index.Count or else Index.Numbers (Value.Index + 1) /= Ref.Number then
            Done;
            Walk.Op.Fail (Diag.Object_Stream_Malformed, Invalid_Document, Result);
            return;
         end if;
         Local.Borrow_Memory (Index.Data);
         declare
            Slice_Start : constant Byte_Count := Index.Offsets (Value.Index + 1);
            Slice_End   : constant Byte_Count :=
              (if Value.Index = Index.Count - 1 then Byte_Count (Index.Data'Length)
               else Index.Offsets (Value.Index + 2));
            Member      : Lexer.Lexer;
            Charged     : Byte_Count;
         begin
            Member.Initialize (Local'Unchecked_Access, Walk.Op, Slice_Start, Slice_End);
            Parser.Parse_Object (Member, Walk.Op.all, Item, Charged, Result, Repair => Walk.Owner.Repairing);
            if Result = Success then
               --  Exactly one object, and no stream/obj/endobj syntax.
               Member.Next (Token, Result);
               if Result = Success
                 and then (Token.Kind /= Lexer.End_Of_Input or else Objects.Kind (Item) = Objects.Stream_Object)
               then
                  Walk.Op.Fail (Diag.Object_Stream_Malformed, Invalid_Document, Result);
               end if;
            end if;
            if Result /= Success then
               Item := Objects.Null_Value;
               Local.Close;
               Done;
               return;
            end if;
            Publish (Walk, Ref.Number, Item, Charged);
         end;
         Local.Close;
         Done;
      end;
      Result := Success;
   end Load_Compressed;


   overriding procedure Resolve_Length
     (Source : in out Traversal;
      Ref    : Objects.Reference;
      Value  : out Long_Long_Integer;
      Result : out Status)
   is
      Item : Objects.Object;
   begin
      Value := 0;
      Resolve (Source, Ref, Item, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Item) /= Objects.Integer_Object then
         Source.Op.Fail (Diag.Stream_Length_Invalid, Invalid_Document, Result,
                         Object => Long_Long_Integer (Ref.Number), Generation => Long_Long_Integer (Ref.Generation));
         return;
      end if;
      Value := Objects.Integer_Value (Item);
   end Resolve_Length;

   procedure Object_Stream_Members
     (Walk    : in out Traversal;
      Number  : Objects.Object_Number;
      Members : out Cross_References.Number_Vectors.Vector;
      Result  : out Status)
   is
      Index    : Stream_Index_Access;
      Cached   : Boolean;
   begin
      Members.Clear;
      Walk.Owner.Cache.Lookup_Stream (Number, Index, Cached);
      if not Cached then
         Build_Index (Walk, Number, Index, Result);
         if Result /= Success then
            return;
         end if;
         Walk.Owner.Cache.Insert_Stream (Number, Index, Walk.Owner.Cache_Pool, Walk.Owner.Cache_Limit, Cached);
      end if;
      for K in 1 .. Index.Count loop
         Members.Append (Index.Numbers (K));
      end loop;
      if not Cached then
         Free (Index);
      end if;
      Result := Success;
   end Object_Stream_Members;

   procedure Direct
     (Walk   : in out Traversal;
      Item   : Objects.Object;
      Value  : out Objects.Object;
      Result : out Status)
   is
   begin
      if Objects.Kind (Item) = Objects.Reference_Object then
         Resolve (Walk, Objects.Reference_Value (Item), Value, Result);
      else
         Value := Item;
         Result := Success;
      end if;
   end Direct;

end Pdflib.Internal.Resolver;
