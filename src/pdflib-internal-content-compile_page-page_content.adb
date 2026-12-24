separate (Pdflib.Internal.Content.Compile_Page)
procedure Page_Content (Data : in out Byte_Buffers.Owned) is
   Contents : Objects.Object;
   Builder  : Byte_Buffers.Builder;
   Streams  : Objects.Object;
begin
   Walk.Direct (Objects.Get (Page_Dictionary, "Contents"), Contents, Result);
   if Result /= Success then
      return;
   end if;
   Builder.Start (Op.all'Unchecked_Access, Op.Profile.Total_Decoded_Bytes);
   if Objects.Kind (Contents) = Objects.Stream_Object then
      declare
         B : Objects.Array_Builder;
      begin
         B.Append (Objects.Get (Page_Dictionary, "Contents"));
         B.Finish (Streams);
      end;
   elsif Objects.Kind (Contents) = Objects.Array_Object or else Objects.Is_Null (Contents) then
      Streams := Contents;
   else
      Fail (Diag.Page_Tree_Invalid);
      return;
   end if;
   for K in 1 .. (if Objects.Is_Null (Streams) then 0 else Objects.Length (Streams)) loop
      declare
         Item    : Objects.Object;
         Decoded : Byte_Buffers.Owned;
      begin
         Walk.Direct (Objects.Element (Streams, K), Item, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Item) /= Objects.Stream_Object then
            Fail (Diag.Page_Tree_Invalid);
            return;
         end if;
         C.Parts.Append
           (Stream_Part'(Start      => Byte_Count (Builder.Length),
             Number     => Long_Long_Integer (Objects.Stream_Number (Item)),
             Generation => Long_Long_Integer (Objects.Stream_Generation (Item))));
         if C.Mode = Best_Effort then
            declare
               Truncated : Boolean;
            begin
               Filters.Decode_Stream_Partial (Op.all, Walk.Owner.Source.all, Item, Decoded, Truncated, Result);
               if Result = Success and then Truncated then
                  Cut_To_Operators (Decoded);
                  C.Truncated := True;
                  C.Complete := False;
               end if;
            end;
         else
            Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Item, Decoded, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         Builder.Append (Decoded.Data.all, Result);
         if Result = Success then
            Builder.Append (16#0A#, Result);   --  token separation between streams
         end if;
         if Result /= Success then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
      end;
   end loop;
   Builder.Finish (Data, Result);
end Page_Content;
