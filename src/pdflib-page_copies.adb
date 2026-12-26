with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Object_Writer;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Sources;

package body Pdflib.Page_Copies is

   use type Internal.Objects.Object_Kind;
   use type Internal.Objects.Object_Number;
   use type Internal.Document_State.State_Access;

   package Objects renames Internal.Objects;
   package Writer renames Internal.Object_Writer;
   package Page_Tree renames Internal.Page_Tree;

   Chunk_Bytes : constant := 65_536;
   --  The most text one written object other than stream data may take.
   Object_Ceiling : constant := 64 * 1_048_576;
   --  The first number given to a copied object: 1 is the catalog and 2 the page tree.
   First_Copied : constant := 3;

   package Number_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Objects.Object_Number, Objects."<");
   package Position_Sets is new Ada.Containers.Ordered_Sets (Positive);
   package Offset_Vectors is new Ada.Containers.Vectors (Positive, Byte_Count);

   --  One object of the new document, by its old reference in its source.
   --  @field Ref Its reference in the source.
   --  @field Value Its value there.
   --  @field Page Its position in the source's page tree when it is a chosen page, else 0.
   type Copied is record
      Ref   : Objects.Reference;
      Value : Objects.Object;
      Page  : Natural := 0;
   end record;
   package Copied_Vectors is new Ada.Containers.Vectors (Positive, Copied);

   type Number_Table is array (Source_Number) of Number_Maps.Map;
   type Chosen_Table is array (Source_Number) of Position_Sets.Set;
   type Object_Table is array (Source_Number) of Objects.Object;

   function Is_Type (Value : Objects.Object; Name : String) return Boolean is
     (Objects.Kind (Value) = Objects.Dictionary_Object and then Objects.Is_Name (Objects.Get (Value, "Type"), Name));

   procedure Write
     (First  : Documents.Document;
      Second : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null)
   is
      States : array (Source_Number) of Internal.Document_State.State_Access := [others => null];
      Choices : Choice_Vectors.Vector := Pages;
      Chosen : Chosen_Table;
      Numbers : Number_Table;
      Forms : Object_Table := [others => Objects.Null_Value];
      --  The new number of each choice's page, in the order of Choices.
      Kids : Offset_Vectors.Vector;
      Offsets : Offset_Vectors.Vector;
      Written : Byte_Count := 0;
      Next : Objects.Object_Number := First_Copied;
      Spare : aliased Internal.Budgets.Operation;

      procedure Send (Data : Byte_Array) is
      begin
         Emit (Data);
         Written := Written + Data'Length;
      end Send;

      procedure Send (Text : String) is
      begin
         Send (Byte_Array'[for C of Text => Byte (Character'Pos (C))]);
      end Send;

      --  Writes Value, its references renumbered for Source and those not copied written as null.
      procedure Put_Value
        (Output : in out Writer.Output; Value : Objects.Object; Source : Source_Number; Depth : Natural := 0)
      is
      begin
         if Depth > 64 then
            Output.Result := Invalid_Document;
            return;
         end if;
         case Objects.Kind (Value) is
            when Objects.Reference_Object =>
               declare
                  Old : constant Objects.Object_Number := Objects.Reference_Value (Value).Number;
               begin
                  if Numbers (Source).Contains (Old) then
                     Output.Put_Integer (Long_Long_Integer (Numbers (Source).Element (Old)));
                     Output.Put (" 0 R");
                  else
                     Output.Put ("null");
                  end if;
               end;
            when Objects.Array_Object =>
               Output.Put ("[");
               for I in 1 .. Objects.Length (Value) loop
                  Output.Put (if I > 1 then " " else "");
                  Put_Value (Output, Objects.Element (Value, I), Source, Depth + 1);
               end loop;
               Output.Put ("]");
            when Objects.Dictionary_Object =>
               Output.Put ("<<");
               for I in 1 .. Objects.Length (Value) loop
                  Output.Put_Name (Objects.Key_At (Value, I));
                  Output.Put (" ");
                  Put_Value (Output, Objects.Value_At (Value, I), Source, Depth + 1);
               end loop;
               Output.Put (">>");
            when others =>
               Output.Put_Object (Value);
         end case;
      end Put_Value;

      --  Writes one object whose text Fill puts into an output, then emits it.
      procedure Put_Object
        (Op : not null access Internal.Budgets.Operation;
         Fill : not null access procedure (Output : in out Writer.Output))
      is
         Text : aliased Internal.Byte_Buffers.Builder;
         Output : Writer.Output (Text'Access);
         Done : Internal.Byte_Buffers.Owned;
      begin
         Text.Start (Op, Object_Ceiling);
         Fill (Output);
         Result := Output.Result;
         if Result = Success then
            Text.Finish (Done, Result);
         end if;
         if Result = Success and then not Done.Is_Empty then
            Send (Done.Data (1 .. Done.Length));
         end if;
      end Put_Object;

      --  Copies the objects of one source.
      procedure Copy_Source (Source : Source_Number) is
         State : constant not null Internal.Document_State.State_Access := States (Source);
         Op : aliased Internal.Budgets.Operation;
         Found : Copied_Vectors.Vector;

         --  Takes the object Ref names into the copy unless it is a left-out page or a page tree node.
         procedure Follow (Walk : in out Internal.Resolver.Traversal; Ref : Objects.Reference; Page : Natural := 0)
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
            Walk.Resolve (Ref, Item, Result);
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
            Found.Append (Copied'(Ref => Ref, Value => Item, Page => Page));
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

         --  The chosen pages first, in order, then everything they and the form reach.
         procedure Discover (Walk : in out Internal.Resolver.Traversal) is
            Done : Natural := 0;
         begin
            for C of Choices loop
               if C.Source = Source then
                  Follow (Walk, Page_Tree.Element (State.Pages, C.Page).Ref, C.Page);
                  exit when Result /= Success;
               end if;
            end loop;
            if Result = Success then
               Walk.Direct (Objects.Get (State.Catalog, "AcroForm"), Forms (Source), Result);
            end if;
            if Result = Success and then Objects.Kind (Forms (Source)) = Objects.Dictionary_Object then
               Scan (Walk, Forms (Source));
            else
               Forms (Source) := Objects.Null_Value;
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
                        Scan (Walk, E.Resources);
                        Scan (Walk, E.Media_Box);
                        Scan (Walk, E.Crop_Box);
                        Scan (Walk, E.Rotate);
                     end;
                  end if;
                  if Result = Success then
                     Scan (Walk, Item.Value, Is_Page => Item.Page > 0);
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
               if Objects.Key_At (Item.Value, I) /= "Parent" then
                  Output.Put_Name (Objects.Key_At (Item.Value, I));
                  Output.Put (" ");
                  Put_Value (Output, Objects.Value_At (Item.Value, I), Source);
               end if;
            end loop;
            Output.Put ("/Parent 2 0 R");
            Inherit ("Resources", E.Resources);
            Inherit ("MediaBox", E.Media_Box);
            Inherit ("CropBox", E.Crop_Box);
            Inherit ("Rotate", E.Rotate);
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

         procedure Put_Found (Item : Copied) is
            procedure Fill (Output : in out Writer.Output) is
            begin
               Output.Put_Integer (Long_Long_Integer (Numbers (Source).Element (Item.Ref.Number)));
               Output.Put (" 0 obj" & ASCII.LF);
               if Item.Page > 0 then
                  Put_Page (Output, Item);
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
                     Output.Put_Integer (Long_Long_Integer (Objects.Stream_Length (Item.Value)));
                     Output.Put (">>" & ASCII.LF & "stream" & ASCII.LF);
                  end;
               else
                  Put_Value (Output, Item.Value, Source);
               end if;
            end Fill;
         begin
            Offsets.Append (Written);
            Put_Object (Op'Unchecked_Access, Fill'Access);
            if Result = Success and then Item.Page = 0 and then Objects.Kind (Item.Value) = Objects.Stream_Object then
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
         for Item of Found loop
            exit when Result /= Success;
            Put_Found (Item);
         end loop;
         if Result = Success and then not Source_Data.Current then
            Result := IO_Error;
         end if;
      end Copy_Source;

      --  The catalog, with the sources' forms combined.
      procedure Put_Catalog (Output : in out Writer.Output) is
         Form : Source_Number := 1;
         Any : Boolean := False;
      begin
         for S in reverse Source_Number loop
            if Objects.Kind (Forms (S)) = Objects.Dictionary_Object then
               Form := S;
               Any := True;
            end if;
         end loop;
         Output.Put ("1 0 obj" & ASCII.LF & "<</Type/Catalog/Pages 2 0 R");
         if Any then
            Output.Put ("/AcroForm<<");
            for I in 1 .. Objects.Length (Forms (Form)) loop
               if Objects.Key_At (Forms (Form), I) not in "Fields" | "XFA" | "SigFlags" then
                  Output.Put_Name (Objects.Key_At (Forms (Form), I));
                  Output.Put (" ");
                  Put_Value (Output, Objects.Value_At (Forms (Form), I), Form);
               end if;
            end loop;
            Output.Put ("/Fields[");
            for S in Source_Number loop
               declare
                  Fields : constant Objects.Object :=
                    (if Objects.Kind (Forms (S)) = Objects.Dictionary_Object then Objects.Get (Forms (S), "Fields")
                     else Objects.Null_Value);
               begin
                  if Objects.Kind (Fields) = Objects.Array_Object then
                     for I in 1 .. Objects.Length (Fields) loop
                        Output.Put (" ");
                        Put_Value (Output, Objects.Element (Fields, I), S);
                     end loop;
                  end if;
               end;
            end loop;
            Output.Put ("]>>");
         end if;
         Output.Put (">>" & ASCII.LF & "endobj" & ASCII.LF);
      end Put_Catalog;

      procedure Put_Root (Output : in out Writer.Output) is
      begin
         Output.Put ("2 0 obj" & ASCII.LF & "<</Type/Pages/Count ");
         Output.Put_Integer (Long_Long_Integer (Kids.Length));
         Output.Put ("/Kids[");
         for K of Kids loop
            Output.Put (" ");
            Output.Put_Integer (Long_Long_Integer (K));
            Output.Put (" 0 R");
         end loop;
         Output.Put ("]>>" & ASCII.LF & "endobj" & ASCII.LF);
      end Put_Root;

      function Padded (Value : Byte_Count) return String is
         Image : constant String := Byte_Count'Image (Value);
         Digits_Only : constant String := Image (Image'First + 1 .. Image'Last);
      begin
         return [1 .. 10 - Digits_Only'Length => '0'] & Digits_Only;
      end Padded;

      procedure Put_Table is
         At_Table : constant Byte_Count := Written;
         Count : constant Positive := Natural (Next);
      begin
         Send ("xref" & ASCII.LF & "0" & Count'Image & ASCII.LF & "0000000000 65535 f" & ASCII.CR & ASCII.LF);
         for Offset of Offsets loop
            Send (Padded (Offset) & " 00000 n" & ASCII.CR & ASCII.LF);
         end loop;
         Send ("trailer" & ASCII.LF & "<</Size" & Count'Image & "/Root 1 0 R>>" & ASCII.LF & "startxref" & ASCII.LF
               & Padded (At_Table) & ASCII.LF & "%%EOF" & ASCII.LF);
      end Put_Table;

      function Refused (State : Internal.Document_State.State_Access) return Status is
         Index : constant not null access Internal.Cross_References.Index := State.Store.Index;
      begin
         if not State.Store.Source.Tracked then
            return Invalid_State;
         elsif State.Repaired or else Index.Reconstructed or else Objects.Has_Key (Index.Trailer, "Encrypt") then
            return Unsupported_Feature;
         elsif not State.Store.Source.Current then
            return IO_Error;
         end if;
         return Success;
      end Refused;

      --  Takes the sources' states, and refuses choices or sources that cannot be copied.
      procedure Validate is
      begin
         Result := Invalid_State;
         States (1) := Internal.Document_State.Get (First);
         States (2) := Internal.Document_State.Get (Second);
         if States (2) = States (1) then
            for C of Choices loop
               C.Source := 1;
            end loop;
         end if;
         if (for some C of Choices => States (C.Source) = null) then
            return;
         end if;
         Result := Invalid_Argument;
         if Choices.Is_Empty or else Natural (Choices.Length) > Max_Pages then
            return;
         end if;
         for C of Choices loop
            if C.Page > Page_Tree.Count (States (C.Source).Pages) or else Chosen (C.Source).Contains (C.Page) then
               return;
            end if;
            Chosen (C.Source).Insert (C.Page);
         end loop;
         Result := Success;
         for S in Source_Number loop
            if Result = Success and then not Chosen (S).Is_Empty then
               Result := Refused (States (S));
            end if;
         end loop;
      end Validate;

      --  The page tree, the catalog and the cross-reference table after the copied objects.
      procedure Finish is
         Catalog_Offset, Root_Offset : Byte_Count := 0;
      begin
         for C of Choices loop
            Kids.Append (Byte_Count (Numbers (C.Source).Element (Page_Tree.Element (States (C.Source).Pages, C.Page)
              .Ref.Number)));
         end loop;
         Internal.Document_State.Begin_Query (States (Choices.First_Element.Source), Spare, Cancel, Result);
         if Result = Success then
            Catalog_Offset := Written;
            Put_Object (Spare'Unchecked_Access, Put_Catalog'Access);
         end if;
         if Result = Success then
            Root_Offset := Written;
            Put_Object (Spare'Unchecked_Access, Put_Root'Access);
         end if;
         if Result = Success then
            Offsets.Prepend (Root_Offset);
            Offsets.Prepend (Catalog_Offset);
            Put_Table;
         end if;
      end Finish;

   begin
      Validate;
      if Result /= Success then
         return;
      end if;
      Send ("%PDF-1.7" & ASCII.LF & "%" & Character'Val (16#E2#) & Character'Val (16#E3#) & Character'Val (16#CF#)
            & Character'Val (16#D3#) & ASCII.LF);
      for S in Source_Number loop
         if Result = Success and then not Chosen (S).Is_Empty then
            Copy_Source (S);
         end if;
      end loop;
      if Result = Success then
         Finish;
      end if;
   end Write;

   procedure Write
     (Doc    : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null)
   is
   begin
      if (for some C of Pages => C.Source /= 1) then
         Result := Invalid_Argument;
         return;
      end if;
      Write (Doc, Doc, Pages, Emit, Result, Cancel);
   end Write;

end Pdflib.Page_Copies;
