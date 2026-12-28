with Pdflib.Pages;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Deflate_Output;
with Pdflib.Internal.Resolver;

separate (Pdflib.Page_Copies.Compactions)
procedure Write
  (Doc      : Documents.Document;
   Settings : Options;
   Emit     : not null access procedure (Data : Byte_Array);
   Result   : out Status;
   Done     : out Report;
   Cancel   : Cancellation.Token_Access := null)
is
   State     : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
   Replacing : Replacement_Maps.Map;
   Images    : Drawn_Maps.Map;
   Whole     : Boolean := True;
   Choices   : Choice_Vectors.Vector;

   --  Records how finely Page draws each image, or clears Whole when it cannot be read in full.
   procedure Scan_Page (Page : Positive) is separate;

   --  Scales the image Item down when it is drawn finer than needed.
   procedure Reduce_Image (Item : Drawn) is separate;

   --  Compresses object Number again when it is a stream that becomes smaller.
   procedure Recompress (Number : Objects.Object_Number) is separate;
begin
   Done := (others => <>);
   if not Documents.Is_Open (Doc) or else State = null then
      Result := Invalid_State;
      return;
   elsif State.Repaired or else Internal.Resolver.Index (State.Store'Access).Reconstructed
     or else Objects.Has_Key (Internal.Resolver.Index (State.Store'Access).Trailer, "Encrypt")
   then
      Result := Unsupported_Feature;
      return;
   end if;
   Result := Success;
   if Settings.Images = Reduce_Images then
      for P in 1 .. Pages.Count (Doc) loop
         Scan_Page (P);
         exit when Result /= Success or else not Whole;
      end loop;
      if Whole then
         for Item of Images loop
            exit when Result /= Success;
            Reduce_Image (Item);
         end loop;
      end if;
   end if;
   for N in 1 .. Internal.Resolver.Index (State.Store'Access).Count loop
      exit when Result /= Success;
      if not Replacing.Contains (Objects.Object_Number (N)) then
         Recompress (Objects.Object_Number (N));
      end if;
   end loop;
   if Result /= Success then
      return;
   end if;
   for P in 1 .. Pages.Count (Doc) loop
      Choices.Append (Page_Choice'(Source => 1, Page => P, others => <>));
   end loop;
   Write_Replacing (Doc, Choices, Replacing, Emit, Result, Cancel);
end Write;
