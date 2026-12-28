with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;

separate (Pdflib.Page_Copies.Compactions.Write)
procedure Recompress (Number : Objects.Object_Number) is
   use type Internal.Cross_References.Entry_Kind;

   Op    : aliased Internal.Budgets.Operation;
   Place : Internal.Cross_References.Xref_Entry;
   Found : Boolean;
   Item  : Objects.Object;
begin
   Internal.Cross_References.Find (Internal.Resolver.Index (State.Store'Access).all, Number, Place, Found);
   if not Found or else Place.Kind = Internal.Cross_References.Free_Entry then
      return;
   end if;
   Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
   if Result /= Success then
      return;
   end if;
   declare
      Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
   begin
      Walk.Resolve
        ((Number, (if Place.Kind = Internal.Cross_References.Offset_Entry then Place.Generation else 0)), Item,
         Result);
   end;
   if Result /= Success or else Objects.Kind (Item) /= Objects.Stream_Object then
      Result := (if Result = Cancelled then Result else Success);
      return;
   end if;
   declare
      Dict : constant Objects.Object := Objects.Stream_Dictionary (Item);
      Data : Internal.Byte_Buffers.Owned;
      Packed : Internal.Byte_Array_Access;
   begin
      if Objects.Is_Name (Objects.Get (Dict, "Type"), "XRef")
        or else Objects.Is_Name (Objects.Get (Dict, "Type"), "ObjStm")
        or else Objects.Is_Name (Objects.Get (Dict, "Type"), "Metadata") or else Objects.Has_Key (Dict, "F")
        or else not Filters_Among (Dict, " FlateDecode ") or else Objects.Stream_Length (Item) < 64
      then
         return;
      end if;
      Internal.Filters.Decode_Stream (Op, State.Store.Source.all, Item, Data, Result);
      if Result /= Success then
         Internal.Byte_Buffers.Free (Data);
         Result := (if Result = Cancelled then Result else Success);
         return;
      end if;
      Internal.Deflate_Output.Compress
        (Internal.Byte_Buffers.Data (Data) (1 .. Internal.Byte_Buffers.Length (Data)), Packed, Result, Best => True);
      Internal.Byte_Buffers.Free (Data);
      if Result /= Success then
         return;
      end if;
      if Packed'Length + 16 < Natural (Objects.Stream_Length (Item)) then
         declare
            Builder : Objects.Dictionary_Builder;
            Added   : Objects.Object;
            Fresh   : Boolean;
         begin
            Builder.Insert ("Filter", Objects.Make_Name (To_Bytes ("FlateDecode")), Fresh);
            Builder.Finish (Added);
            Replacing.Include
              (Number,
               (Value => Rebuilt (Dict, " Filter DecodeParms Length DL ", Added), Is_Stream => True,
                Data  => Byte_Holders.To_Holder (Packed.all)));
            Done.Streams := Done.Streams + 1;
         end;
      end if;
      Internal.Deflate_Output.Free (Packed);
   end;
end Recompress;
