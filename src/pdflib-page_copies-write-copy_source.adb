separate (Pdflib.Page_Copies.Write)
procedure Copy_Source (Source : Source_Number) is
   State : constant not null Internal.Document_State.State_Access := States (Source);
   Op : aliased Internal.Budgets.Operation;
   --  Page's /Rotate, its own or inherited, with Turn clockwise quarter turns added.
   function Turned (Walk : in out Internal.Resolver.Traversal; Page : Positive; Turn : Quarter_Turns) return Integer
   is
      Old : Objects.Object;
   begin
      Walk.Direct (Page_Tree.Element (State.Pages, Page).Rotate, Old, Result);
      return ((if Objects.Kind (Old) = Objects.Integer_Object then Integer (Objects.Integer_Value (Old) mod 360)
               else 0) + 90 * Integer (Turn)) mod 360;
   end Turned;

   Found : Copied_Vectors.Vector;

   --  Takes the object Ref names into the copy unless it is a left-out page or a page tree node.
   procedure Follow
     (Walk : in out Internal.Resolver.Traversal; Ref : Objects.Reference; Page : Natural := 0;
      Turn : Quarter_Turns := 0; Cropped : Boolean := False; Crop : Geometry.Rectangle := (others => <>))
   is
      Item : Objects.Object;
      Position : constant Natural := Page_Tree.Find (State.Pages, Ref);
   begin
      if Numbers (Source).Contains (Ref.Number)
        or else (Position > 0 and then not Chosen (Source).Contains (Position))
      then
         return;
      elsif Natural (Next) - First_Copied >= Max_Objects or else Next = Objects.Max_Object_Number then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      if Source = 1 and then Replacing.Contains (Ref.Number) then
         Item := Replacing.Element (Ref.Number).Value;
         Result := Success;
      else
         Walk.Resolve (Ref, Item, Result);
      end if;
      if Result /= Success then
         return;
      elsif Position = 0 and then (Is_Type (Item, "Pages") or else Is_Type (Item, "Catalog")) then
         return;
      elsif Page > 0 and then Objects.Kind (Item) /= Objects.Dictionary_Object then
         Result := Invalid_Document;
         return;
      end if;
      Numbers (Source).Insert (Ref.Number, Next);
      Next := Next + 1;
      Found.Append (Copied'(Ref => Ref, Value => Item, Page => Page, Rotate => -1,
                            Cropped => Cropped and then Page > 0, Crop => Crop,
                            Replaced => Source = 1 and then Replacing.Contains (Ref.Number), others => <>));
      if Page > 0 and then Turn > 0 then
         Found (Found.Last_Index).Rotate := Turned (Walk, Page, Turn);
      end if;
   end Follow;

   --  Follows every reference in Value; a page's /Parent is left behind.
   procedure Scan
     (Walk : in out Internal.Resolver.Traversal; Value : Objects.Object; Is_Page : Boolean := False;
      Depth : Natural := 0)
   is
   begin
      if Depth > 64 then
         Result := Invalid_Document;
         return;
      end if;
      case Objects.Kind (Value) is
         when Objects.Reference_Object =>
            Follow (Walk, Objects.Reference_Value (Value));
         when Objects.Array_Object =>
            for I in 1 .. Objects.Length (Value) loop
               exit when Result /= Success;
               Scan (Walk, Objects.Element (Value, I), Depth => Depth + 1);
            end loop;
         when Objects.Dictionary_Object =>
            for I in 1 .. Objects.Length (Value) loop
               exit when Result /= Success;
               if not (Is_Page and then Objects.Key_At (Value, I) = "Parent") then
                  Scan (Walk, Objects.Value_At (Value, I), Depth => Depth + 1);
               end if;
            end loop;
         when Objects.Stream_Object =>
            Scan (Walk, Objects.Stream_Dictionary (Value), Depth => Depth + 1);
         when others => null;
      end case;
   end Scan;

   --  The labels of this source's chosen pages, its outline entries whose pages are kept and its named
   --  destinations, with everything they reach.
   procedure Read_Navigation (Walk : in out Internal.Resolver.Traversal) is separate;

   --  The resources, their /XObject and the content of the stamped page Found (At), resolved (D61).
   procedure Take_Stamped (Walk : in out Internal.Resolver.Traversal; At_Index : Positive) is
      Item : Copied renames Found (At_Index);
      E : constant Page_Tree.Page_Entry := Page_Tree.Element (State.Pages, Item.Page);
      Resources, XObjects, Contents : Objects.Object := Objects.Null_Value;
   begin
      Walk.Direct ((if Objects.Has_Key (Item.Value, "Resources") then Objects.Get (Item.Value, "Resources")
                    else E.Resources), Resources, Result);
      if Result = Success and then Objects.Kind (Resources) = Objects.Dictionary_Object then
         Walk.Direct (Objects.Get (Resources, "XObject"), XObjects, Result);
      end if;
      if Result = Success then
         Walk.Direct (Objects.Get (Item.Value, "Contents"), Contents, Result);
      end if;
      if Result = Success then
         Item.Resources := Resources;
         Item.XObjects := (if Objects.Kind (XObjects) = Objects.Dictionary_Object then XObjects
                           else Objects.Null_Value);
         Item.Contents := (if Objects.Kind (Contents) = Objects.Array_Object then Contents
                           else Objects.Get (Item.Value, "Contents"));
         Item.Choice := Places (Source).Element (Item.Page);
      end if;
   end Take_Stamped;

   --  The chosen pages first, in order, then everything they and the form reach.
   procedure Discover (Walk : in out Internal.Resolver.Traversal) is
      Done : Natural := 0;
   begin
      for C of Choices loop
         if C.Source = Source and then not C.Blank then
            Follow (Walk, Page_Tree.Element (State.Pages, C.Page).Ref, C.Page, C.Turn, C.Cropped, C.Crop);
            exit when Result /= Success;
         end if;
      end loop;
      if Result = Success then
         Read_Navigation (Walk);
      end if;
      if Result = Success and then not Drop_Form then
         Walk.Direct (Objects.Get (State.Catalog, "AcroForm"), Forms (Source), Result);
      end if;
      if Result = Success and then Objects.Kind (Forms (Source)) = Objects.Dictionary_Object then
         Scan (Walk, Forms (Source));
      else
         Forms (Source) := Objects.Null_Value;
      end if;
      --  The layers and their settings (ISO 32000-2 8.11.4), resolved to the arrays the catalog combines.
      if Result = Success then
         declare
            Properties, Groups, Default, Item : Objects.Object;
            Outer, Inner : Objects.Dictionary_Builder;
            Fresh : Boolean;
         begin
            Walk.Direct (Objects.Get (State.Catalog, "OCProperties"), Properties, Result);
            if Result = Success and then Objects.Kind (Properties) = Objects.Dictionary_Object then
               Walk.Direct (Objects.Get (Properties, "OCGs"), Groups, Result);
               if Result = Success then
                  Walk.Direct (Objects.Get (Properties, "D"), Default, Result);
               end if;
               if Result = Success and then Objects.Kind (Groups) = Objects.Array_Object then
                  Outer.Insert ("OCGs", Groups, Fresh);
                  if Objects.Kind (Default) = Objects.Dictionary_Object then
                     for I in 1 .. Objects.Length (Default) loop
                        exit when Result /= Success;
                        Walk.Direct (Objects.Value_At (Default, I), Item, Result);
                        Inner.Insert (Objects.Key_At (Default, I), Item, Fresh);
                     end loop;
                  end if;
                  Inner.Finish (Item);
                  Outer.Insert ("D", Item, Fresh);
                  if Objects.Has_Key (Properties, "Configs") then
                     Outer.Insert ("Configs", Objects.Get (Properties, "Configs"), Fresh);
                  end if;
                  Outer.Finish (Layers (Source));
                  if Result = Success then
                     Scan (Walk, Layers (Source));
                  end if;
               end if;
            end if;
            if Result /= Success then
               Layers (Source) := Objects.Null_Value;
            end if;
         end;
      end if;
      while Result = Success and then Done < Natural (Found.Length) loop
         Done := Done + 1;
         Op.Charge (1, Result);
         if Result = Success then
            Result := Op.Poll;
         end if;
         declare
            Item : constant Copied := Found (Done);
         begin
            if Result = Success and then Item.Page > 0 then
               declare
                  E : constant Page_Tree.Page_Entry := Page_Tree.Element (State.Pages, Item.Page);
               begin
                  --  Only what the page inherits: what it has of its own is scanned with it.
                  if not Objects.Has_Key (Item.Value, "Resources") then
                     Scan (Walk, E.Resources);
                  end if;
                  if not Objects.Has_Key (Item.Value, "MediaBox") then
                     Scan (Walk, E.Media_Box);
                  end if;
                  if not Objects.Has_Key (Item.Value, "CropBox") then
                     Scan (Walk, E.Crop_Box);
                  end if;
                  if not Objects.Has_Key (Item.Value, "Rotate") then
                     Scan (Walk, E.Rotate);
                  end if;
               end;
            end if;
            if Result = Success then
               Scan (Walk, Item.Value, Is_Page => Item.Page > 0);
            end if;
            if Result = Success and then Stamping_On and then Item.Page > 0 then
               Take_Stamped (Walk, Done);
            end if;
         end;
      end loop;
   end Discover;

   --  A chosen page with its /Parent the new page tree and its inherited attributes in place.
   procedure Put_Page (Output : in out Writer.Output; Item : Copied) is
      E : constant Page_Tree.Page_Entry := Page_Tree.Element (State.Pages, Item.Page);
      procedure Inherit (Key : String; Value : Objects.Object) is
      begin
         if not Objects.Has_Key (Item.Value, Key) and then Objects.Kind (Value) /= Objects.Null_Object then
            Output.Put_Name (Key);
            Output.Put (" ");
            Put_Value (Output, Value, Source);
         end if;
      end Inherit;
   begin
      Output.Put ("<<");
      for I in 1 .. Objects.Length (Item.Value) loop
         if Objects.Key_At (Item.Value, I) /= "Parent"
           and then not (Item.Rotate >= 0 and then Objects.Key_At (Item.Value, I) = "Rotate")
           and then not (Item.Cropped and then Objects.Key_At (Item.Value, I) = "CropBox")
           and then not (Item.Form > 0 and then Objects.Key_At (Item.Value, I) in "Resources" | "Contents")
         then
            Output.Put_Name (Objects.Key_At (Item.Value, I));
            Output.Put (" ");
            Put_Value (Output, Objects.Value_At (Item.Value, I), Source);
         end if;
      end loop;
      Output.Put ("/Parent 2 0 R");
      if Item.Form > 0 then
         --  The page's content between a saved and a restored graphics state, then its stamp.
         Put_Resources (Output, Item.Resources, Item.XObjects, Item.Form, Source);
         Output.Put ("/Contents[" & Reference (Head_Number));
         if Objects.Kind (Item.Contents) = Objects.Array_Object then
            for I in 1 .. Objects.Length (Item.Contents) loop
               Output.Put (" ");
               Put_Value (Output, Objects.Element (Item.Contents, I), Source);
            end loop;
         elsif Objects.Kind (Item.Contents) /= Objects.Null_Object then
            Output.Put (" ");
            Put_Value (Output, Item.Contents, Source);
         end if;
         Output.Put (" " & Reference (Item.Tail) & "]");
      else
         Inherit ("Resources", E.Resources);
      end if;
      Inherit ("MediaBox", E.Media_Box);
      if Item.Cropped then
         Output.Put ("/CropBox[");
         Output.Put_Real (Item.Crop.Lower_Left.X);
         Output.Put (" ");
         Output.Put_Real (Item.Crop.Lower_Left.Y);
         Output.Put (" ");
         Output.Put_Real (Item.Crop.Upper_Right.X);
         Output.Put (" ");
         Output.Put_Real (Item.Crop.Upper_Right.Y);
         Output.Put ("]");
      else
         Inherit ("CropBox", E.Crop_Box);
      end if;
      if Item.Rotate >= 0 then
         Output.Put ("/Rotate ");
         Output.Put_Integer (Long_Long_Integer (Item.Rotate));
      else
         Inherit ("Rotate", E.Rotate);
      end if;
      Output.Put (">>");
   end Put_Page;

   --  The encoded data of a stream, byte for byte, from the source.
   procedure Put_Data (Value : Objects.Object) is
      Chunk : Byte_Array (1 .. Chunk_Bytes);
      Offset : Byte_Count := Objects.Stream_Offset (Value);
      Left : Byte_Count := Objects.Stream_Length (Value);
   begin
      while Result = Success and then Left > 0 loop
         declare
            Part : Byte_Array renames Chunk (1 .. Natural (Byte_Count'Min (Chunk_Bytes, Left)));
         begin
            Op.Charge ((Part'Length + 63) / 64, Result);
            if Result = Success then
               Result := Op.Poll;
            end if;
            if Result = Success then
               State.Store.Source.Read_At (Offset, Part, Result);
            end if;
            if Result = Success then
               Send (Part);
               Offset := Offset + Part'Length;
               Left := Left - Part'Length;
            end if;
         end;
      end loop;
   end Put_Data;

   Guarded : constant Boolean := Internal.Sources.Security (State.Store.Source).Active;

   --  Whether a stream dictionary names a crypt filter of its own (ISO 32000-2 §7.4.10).
   function Names_Crypt (Dict : Objects.Object) return Boolean is
      Filter : constant Objects.Object := Objects.Get (Dict, "Filter");
   begin
      return Objects.Is_Name (Filter, "Crypt")
        or else (Objects.Kind (Filter) = Objects.Array_Object
                 and then (for some I in 1 .. Objects.Length (Filter) =>
                             Objects.Is_Name (Objects.Element (Filter, I), "Crypt")));
   end Names_Crypt;

   --  A stream's data as the copy holds it when it is not copied byte for byte (D60): decrypted from
   --  an encrypted source, then encrypted for the new document when it is sealed. Clear holds the
   --  data the source gives, or that replaces it; Data what is written.
   Clear, Sealed : Internal.Byte_Buffers.Owned;
   Recoded : Boolean := False;

   procedure Seal_Clear is
   begin
      if not Sealing or else Result /= Success then
         return;
      end if;
      declare
         Size : constant Natural :=
           Internal.Security.Sealed_Length (Internal.Security.AES_256, Clear.Length);
      begin
         Sealed.Allocate (Op'Unchecked_Access, Size, Result);
         if Result = Success then
            Seal.Encrypt (Op, Internal.Security.AES_256, 1, 0,
                          (if Clear.Is_Empty then Byte_Array'(1 .. 0 => 0) else Clear.Data.all),
                          Sealed.Data.all, Result);
         end if;
         Clear.Free;
      end;
   end Seal_Clear;

   --  The bytes Recode prepared.
   function Recoded_Length return Natural is (if Sealing then Sealed.Length else Clear.Length);

   procedure Send_Recoded is
      procedure Send_All (Data : Byte_Array) is
         From : Natural := Data'First;
      begin
         while From <= Data'Last loop
            Send (Data (From .. Natural'Min (Data'Last, From + Chunk_Bytes - 1)));
            From := From + Chunk_Bytes;
         end loop;
      end Send_All;
   begin
      if Sealing and then not Sealed.Is_Empty then
         Send_All (Sealed.Data.all);
      elsif not Sealing and then not Clear.Is_Empty then
         Send_All (Clear.Data.all);
      end if;
      Clear.Free;
      Sealed.Free;
   end Send_Recoded;

   --  Prepares Item's stream data when it cannot be copied byte for byte.
   procedure Recode (Item : Copied) is
   begin
      Recoded := False;
      if Item.Page > 0 then
         return;
      elsif Item.Replaced and then Replacing.Element (Item.Ref.Number).Is_Stream then
         if Sealing then
            declare
               Data : Byte_Array renames Replacing.Element (Item.Ref.Number).Data.Element;
            begin
               Clear.Allocate (Op'Unchecked_Access, Data'Length, Result);
               if Result = Success and then Data'Length > 0 then
                  Clear.Data.all := Data;
               end if;
            end;
            Seal_Clear;
            Recoded := True;
         end if;
      elsif Objects.Kind (Item.Value) = Objects.Stream_Object and then (Guarded or else Sealing) then
         if Guarded and then Names_Crypt (Objects.Stream_Dictionary (Item.Value)) then
            Result := Unsupported_Feature;
            return;
         end if;
         Internal.Filters.Read_Encoded (Op, State.Store.Source.all, Item.Value, Clear, Result);
         Seal_Clear;
         Recoded := True;
      end if;
   end Recode;

   procedure Put_Found (Item : Copied) is
      procedure Fill (Output : in out Writer.Output) is
      begin
         Output.Put_Integer (Long_Long_Integer (Numbers (Source).Element (Item.Ref.Number)));
         Output.Put (" 0 obj" & ASCII.LF);
         if Item.Page > 0 then
            Put_Page (Output, Item);
         elsif Item.Replaced and then Replacing.Element (Item.Ref.Number).Is_Stream then
            Output.Put ("<<");
            for I in 1 .. Objects.Length (Item.Value) loop
               if Objects.Key_At (Item.Value, I) /= "Length" then
                  Output.Put_Name (Objects.Key_At (Item.Value, I));
                  Output.Put (" ");
                  Put_Value (Output, Objects.Value_At (Item.Value, I), Source);
               end if;
            end loop;
            Output.Put ("/Length ");
            Output.Put_Integer
              (Long_Long_Integer
                 (if Recoded then Recoded_Length else Replacing.Element (Item.Ref.Number).Data.Element'Length));
            Output.Put (">>" & ASCII.LF & "stream" & ASCII.LF);
         elsif Objects.Kind (Item.Value) = Objects.Stream_Object then
            declare
               Dict : constant Objects.Object := Objects.Stream_Dictionary (Item.Value);
            begin
               Output.Put ("<<");
               for I in 1 .. Objects.Length (Dict) loop
                  if Objects.Key_At (Dict, I) /= "Length" then
                     Output.Put_Name (Objects.Key_At (Dict, I));
                     Output.Put (" ");
                     Put_Value (Output, Objects.Value_At (Dict, I), Source);
                  end if;
               end loop;
               Output.Put ("/Length ");
               Output.Put_Integer
                 (Long_Long_Integer
                    (if Recoded then Byte_Count (Recoded_Length) else Objects.Stream_Length (Item.Value)));
               Output.Put (">>" & ASCII.LF & "stream" & ASCII.LF);
            end;
         else
            Put_Value (Output, Item.Value, Source);
         end if;
      end Fill;
   begin
      Recode (Item);
      if Result /= Success then
         return;
      end if;
      Offsets.Append (Written);
      Put_Object (Op'Unchecked_Access, Fill'Access);
      if Result = Success and then Recoded then
         Send_Recoded;
         if Result = Success then
            Send (ASCII.LF & "endstream");
         end if;
      elsif Result = Success and then Item.Page = 0 and then Item.Replaced
        and then Replacing.Element (Item.Ref.Number).Is_Stream
      then
         declare
            Data : Byte_Array renames Replacing.Element (Item.Ref.Number).Data.Element;
            From : Natural := Data'First;
         begin
            while From <= Data'Last loop
               Send (Data (From .. Natural'Min (Data'Last, From + Chunk_Bytes - 1)));
               From := From + Chunk_Bytes;
            end loop;
         end;
         if Result = Success then
            Send (ASCII.LF & "endstream");
         end if;
      elsif Result = Success and then Item.Page = 0 and then Objects.Kind (Item.Value) = Objects.Stream_Object then
         Put_Data (Item.Value);
         if Result = Success then
            Send (ASCII.LF & "endstream");
         end if;
      end if;
      if Result = Success then
         Send (ASCII.LF & "endobj" & ASCII.LF);
      end if;
   end Put_Found;

   Source_Data : constant not null access Internal.Sources.Source := State.Store.Source;
   Shared : Boolean := False;
begin
   Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
   if Result /= Success then
      return;
   end if;
   Op.Reserve_Work (Chunk_Bytes, Result);
   if Result /= Success then
      return;
   end if;
   declare
      Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
   begin
      Discover (Walk);
   end;
   if Result = Success and then Stamping_On then
      --  The stamps' shared objects and each page's stamp, numbered after the copied objects.
      if Natural (Next) + 2 + Font_Objects + Picture_Objects + 2 * Natural (Found.Length) >= Objects.Max_Object_Number
      then
         Result := Resource_Limit_Exceeded;
      else
         Shared := Number_Shared;
         for Item of Found loop
            if Item.Page > 0 then
               Item.Form := Next;
               Item.Tail := Next + 1;
               Next := Next + 2;
            end if;
         end loop;
      end if;
   end if;
   for Item of Found loop
      exit when Result /= Success;
      Put_Found (Item);
   end loop;
   if Result = Success and then Shared then
      Put_Shared (Op'Unchecked_Access);
   end if;
   for Item of Found loop
      exit when Result /= Success;
      if Item.Form > 0 then
         Put_Stamp (Op'Unchecked_Access, Item.Choice, Item.Form, Item.Tail, Item.XObjects);
      end if;
   end loop;
   if Result = Success and then not Source_Data.Current then
      Result := IO_Error;
   end if;
end Copy_Source;
