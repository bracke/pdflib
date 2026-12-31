with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Containers.Vectors;
with Interfaces;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Object_Writer;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Security;
with Pdflib.Internal.Sources;
package body Pdflib.Linearized_Copies is
   package Objects renames Internal.Objects;
   package Writer renames Internal.Object_Writer;
   use type Objects.Object_Kind;
   use type Objects.Object_Number;
   use type Internal.Document_State.State_Access;

   Chunk_Bytes : constant := 65_536;
   --  The most bytes one part of the copy, such as the pages after the first, may take.
   Part_Ceiling : constant := 1_073_741_824;
   Max_Depth : constant := 64;
   --  The page attributes a page tree node may give its pages (ISO 32000-2 7.7.3.4).
   type Inherited_Key is (Resources, MediaBox, CropBox, Rotate);

   --  @enum Plain Any other object.
   --  @enum Page A page object.
   --  @enum Tree A page tree node.
   --  @enum Catalog The document catalog.
   type Role is (Plain, Page, Tree, Catalog);
   --  Where an object goes (Annex F.3).
   --  @enum Unplaced Not yet decided.
   --  @enum Catalog_Part The catalog, before the hint stream.
   --  @enum First_Page The first page and what it uses.
   --  @enum Other_Page A later page and what only it uses.
   --  @enum Shared_Part What several later pages use.
   --  @enum Rest_Part What no page uses.
   type Part is (Unplaced, Catalog_Part, First_Page, Other_Page, Shared_Part, Rest_Part);

   --  An object of the copy.
   --  @field Old Its number in the source.
   --  @field Value Its value in the source.
   --  @field Kind What it is.
   --  @field Position For a page, its position.
   --  @field Owner The first later page that uses it.
   --  @field Users How many later pages use it, at most 2.
   --  @field In_First Whether the first page uses it.
   --  @field Place Where it goes.
   --  @field Number Its number in the copy.
   --  @field Offset Where it starts in its part.
   --  @field Length Its length in bytes.
   --  @field Share Its entry in the shared object hint table, for the first page's objects and the shared ones.
   type Item is record
      Old      : Objects.Object_Number := 0;
      Value    : Objects.Object;
      Kind     : Role := Plain;
      Position : Natural := 0;
      Owner    : Natural := 0;
      Users    : Natural := 0;
      In_First : Boolean := False;
      Place    : Part := Unplaced;
      Number   : Objects.Object_Number := 0;
      Offset   : Natural := 0;
      Length   : Natural := 0;
      Share    : Natural := 0;
   end record;
   package Item_Vectors is new Ada.Containers.Vectors (Positive, Item);
   package Index_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Positive);
   package Position_Sets is new Ada.Containers.Ordered_Sets (Positive);
   package Position_Vectors is new Ada.Containers.Vectors (Positive, Positive);
   package Position_Lists is new Ada.Containers.Vectors (Positive, Position_Vectors.Vector, Position_Vectors."=");
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte, Interfaces."=");

   function Decimal (N : Long_Long_Integer) return String is
      Image : constant String := Long_Long_Integer'Image (N);
   begin
      return Image (Image'First + 1 .. Image'Last);
   end Decimal;

   function Decimal (N : Natural) return String is (Decimal (Long_Long_Integer (N)));

   --  N in Width digits with leading zeros, which PDF reads as the same integer.
   function Padded (N : Natural; Width : Positive := 10) return String is
      Text : constant String := Decimal (N);
   begin
      return (if Text'Length >= Width then Text else [1 .. Width - Text'Length => '0'] & Text);
   end Padded;

   function To_Bytes (Text : String) return Byte_Array is
     (Byte_Array'[for C of Text => Byte (Character'Pos (C))]);

   --  Data as a hexadecimal string, two digits a byte.
   function Hex (Data : Byte_Array) return String is
      Digit : constant String := "0123456789ABCDEF";
   begin
      return Text : String (1 .. 2 * Data'Length) do
         for K in Data'Range loop
            Text (2 * (K - Data'First) + 1) := Digit (Natural (Data (K)) / 16 + 1);
            Text (2 * (K - Data'First) + 2) := Digit (Natural (Data (K)) mod 16 + 1);
         end loop;
      end return;
   end Hex;

   --  The new document's encryption dictionary as object Number, in the clear (D60).
   function Encryption (Number : Natural; Entries : Internal.Security.Revision_6_Entries) return String is
      P : constant String := Interfaces.Integer_32'Image (Entries.P);
   begin
      return Decimal (Number) & " 0 obj" & ASCII.LF & "<</Filter/Standard/V 5/R 6/Length 256"
        & "/CF<</StdCF<</AuthEvent/DocOpen/CFM/AESV3/Length 32>>>>/StmF/StdCF/StrF/StdCF/P "
        & P (P'First + (if P (P'First) = ' ' then 1 else 0) .. P'Last) & "/O<" & Hex (Entries.O) & ">/U<"
        & Hex (Entries.U) & ">/OE<" & Hex (Entries.OE) & ">/UE<" & Hex (Entries.UE) & ">/Perms<"
        & Hex (Entries.Perms) & ">/EncryptMetadata true>>" & ASCII.LF & "endobj" & ASCII.LF;
   end Encryption;

   --  The bits needed to write Value; 0 for 0.
   function Bits (Value : Natural) return Natural is
      Left : Natural := Value;
      Count : Natural := 0;
   begin
      while Left > 0 loop
         Left := Left / 2;
         Count := Count + 1;
      end loop;
      return Count;
   end Bits;

   --  Bit-packed fields, most significant bit first, as the hint tables are written (Annex F.4).
   type Bit_Writer is record
      Data    : Byte_Vectors.Vector;
      Current : Natural := 0;
      Filled  : Natural := 0;
   end record;

   procedure Put_Bits (Item : in out Bit_Writer; Value : Natural; Width : Natural) is
   begin
      for B in reverse 0 .. Width - 1 loop
         Item.Current := Item.Current * 2 + (if B >= 31 then 0 else (Value / 2 ** B) mod 2);
         Item.Filled := Item.Filled + 1;
         if Item.Filled = 8 then
            Item.Data.Append (Byte (Item.Current));
            Item.Current := 0;
            Item.Filled := 0;
         end if;
      end loop;
   end Put_Bits;

   --  Pads with zero bits to the next byte.
   procedure Flush (Item : in out Bit_Writer) is
   begin
      if Item.Filled > 0 then
         Put_Bits (Item, 0, 8 - Item.Filled);
      end if;
   end Flush;

   function Key_Name (Key : Inherited_Key) return String is
     (case Key is
         when Resources => "Resources", when MediaBox => "MediaBox", when CropBox => "CropBox",
         when Rotate => "Rotate");

   function Is_Inherited (Key : String) return Boolean is
     ((for some K in Inherited_Key => Key_Name (K) = Key));

   function Entry_Value (E : Internal.Page_Tree.Page_Entry; Key : Inherited_Key) return Objects.Object is
     (case Key is
         when Resources => E.Resources, when MediaBox => E.Media_Box, when CropBox => E.Crop_Box,
         when Rotate => E.Rotate);

   procedure Write
     (Doc    : Documents.Document;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Protect : access constant Security.Protection := null)
   is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op : aliased Internal.Budgets.Operation;
      --  The source's encryption, which strings and streams arrive decrypted from (D60), and the copy's, when
      --  Protect is set: its handler and what its encryption dictionary holds.
      Guarded : Boolean := False;
      Seal : aliased Internal.Security.Handler;
      Sealing : Boolean := False;
      Entries : Internal.Security.Revision_6_Entries;
      Items : Item_Vectors.Vector;
      Index : Index_Maps.Map;
      Page_Numbers : Index_Maps.Map;
      Pages : Natural := 0;
      Catalog_Ref : Objects.Reference := (0, 0);
      Info_Ref : Objects.Reference := (0, 0);
      --  Each page's objects, the page first; for the pages after the first also every object it uses.
      Lists, Uses : Position_Lists.Vector;
      Shared, Rest : Position_Vectors.Vector;

      function Page_Entry (I : Item) return Internal.Page_Tree.Page_Entry is
        (Internal.Page_Tree.Element (State.Pages, I.Position));

      function Is_Type (Value : Objects.Object; Name : String) return Boolean is
        (Objects.Kind (Value) = Objects.Dictionary_Object and then Objects.Is_Name (Objects.Get (Value, "Type"), Name));

      --  Every reference in Value, to Visit.
      procedure References
        (Value : Objects.Object; Visit : not null access procedure (Ref : Objects.Reference); Depth : Natural := 0)
      is
      begin
         if Depth > Max_Depth then
            Result := Invalid_Document;
            return;
         end if;
         case Objects.Kind (Value) is
            when Objects.Reference_Object =>
               Visit (Objects.Reference_Value (Value));
            when Objects.Array_Object =>
               for I in 1 .. Objects.Length (Value) loop
                  References (Objects.Element (Value, I), Visit, Depth + 1);
               end loop;
            when Objects.Dictionary_Object =>
               for I in 1 .. Objects.Length (Value) loop
                  References (Objects.Value_At (Value, I), Visit, Depth + 1);
               end loop;
            when Objects.Stream_Object =>
               References (Objects.Stream_Dictionary (Value), Visit, Depth + 1);
            when others =>
               null;
         end case;
      end References;

      --  The references of an object as the copy writes it: a page with the attributes it inherits, without its
      --  /Parent when Closure; a page tree node without the attributes its pages now carry.
      procedure Item_References
        (I : Item; Closure : Boolean; Visit : not null access procedure (Ref : Objects.Reference))
      is
      begin
         case I.Kind is
            when Page =>
               for K in 1 .. Objects.Length (I.Value) loop
                  if not (Closure and then Objects.Key_At (I.Value, K) = "Parent") then
                     References (Objects.Value_At (I.Value, K), Visit, 1);
                  end if;
               end loop;
               for Key in Inherited_Key loop
                  if not Objects.Has_Key (I.Value, Key_Name (Key)) then
                     References (Entry_Value (Page_Entry (I), Key), Visit, 1);
                  end if;
               end loop;
            when Tree =>
               for K in 1 .. Objects.Length (I.Value) loop
                  if not Is_Inherited (Objects.Key_At (I.Value, K)) then
                     References (Objects.Value_At (I.Value, K), Visit, 1);
                  end if;
               end loop;
            when Plain | Catalog =>
               References (I.Value, Visit);
         end case;
      end Item_References;

      --  Takes the object Ref names, unless it is taken, free or missing.
      procedure Add (Ref : Objects.Reference) is
         Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Value : Objects.Object;
         Kind : Role := Plain;
      begin
         if Result /= Success or else Ref.Number = 0 or else Index.Contains (Ref.Number) then
            return;
         elsif Natural (Items.Length) >= Objects.Max_Object_Number - 8 then
            Result := Resource_Limit_Exceeded;
            return;
         end if;
         Op.Charge (1, Result);
         if Result /= Success then
            return;
         end if;
         Walk.Resolve (Ref, Value, Result);
         if Result /= Success or else Objects.Kind (Value) = Objects.Null_Object then
            return;
         end if;
         if Page_Numbers.Contains (Ref.Number) then
            if Objects.Kind (Value) /= Objects.Dictionary_Object then
               Result := Invalid_Document;
               return;
            end if;
            Kind := Page;
         elsif Ref.Number = Catalog_Ref.Number then
            Kind := Catalog;
         elsif Is_Type (Value, "Pages") then
            Kind := Tree;
         end if;
         Items.Append (Item'(Old => Ref.Number, Value => Value, Kind => Kind,
                             Position => (if Kind = Page then Page_Numbers.Element (Ref.Number) else 0),
                             others => <>));
         Index.Insert (Ref.Number, Items.Last_Index);
      end Add;

      --  Every object the catalog, the document information and the pages reach, in the order found.
      procedure Discover is
         Next : Positive := 1;
         Trailer : constant Objects.Object := State.Store.Index.Trailer;
      begin
         Catalog_Ref := (if State.Found_Catalog.Number /= 0 then State.Found_Catalog
                         elsif Objects.Kind (Objects.Get (Trailer, "Root")) = Objects.Reference_Object
                         then Objects.Reference_Value (Objects.Get (Trailer, "Root")) else (0, 0));
         if Catalog_Ref.Number = 0 then
            Result := Invalid_Document;
            return;
         end if;
         if Objects.Kind (Objects.Get (Trailer, "Info")) = Objects.Reference_Object then
            Info_Ref := Objects.Reference_Value (Objects.Get (Trailer, "Info"));
         end if;
         for P in 1 .. Pages loop
            declare
               Number : constant Objects.Object_Number := Internal.Page_Tree.Element (State.Pages, P).Ref.Number;
            begin
               if Page_Numbers.Contains (Number) then
                  Result := Invalid_Document;
                  return;
               end if;
               Page_Numbers.Insert (Number, P);
            end;
         end loop;
         Add (Catalog_Ref);
         if Result = Success and then not Index.Contains (Catalog_Ref.Number) then
            Result := Invalid_Document;
         end if;
         Add (Info_Ref);
         for P in 1 .. Pages loop
            Add (Internal.Page_Tree.Element (State.Pages, P).Ref);
         end loop;
         while Result = Success and then Next <= Items.Last_Index loop
            declare
               --  A copy: Add appends to Items.
               Current : constant Item := Items (Next);
            begin
               Item_References (Current, False, Add'Access);
            end;
            Next := Next + 1;
         end loop;
      end Discover;

      --  What page P uses, stopping at pages, page tree nodes and the catalog; noted on each object.
      procedure Use_Page (P : Positive) is
         Start : constant Positive := Index.Element (Internal.Page_Tree.Element (State.Pages, P).Ref.Number);
         Seen : Position_Sets.Set;
         Queue : Position_Vectors.Vector;
         Next : Positive := 1;
         procedure Visit (Ref : Objects.Reference) is
         begin
            if Index.Contains (Ref.Number) then
               declare
                  J : constant Positive := Index.Element (Ref.Number);
               begin
                  if Items (J).Kind = Plain and then not Seen.Contains (J) then
                     Seen.Insert (J);
                     Queue.Append (J);
                  end if;
               end;
            end if;
         end Visit;
      begin
         Queue.Append (Start);
         while Result = Success and then Next <= Queue.Last_Index loop
            declare
               --  Visit appends to Queue.
               J : constant Positive := Queue (Next);
            begin
               Item_References (Items (J), True, Visit'Access);
            end;
            Next := Next + 1;
         end loop;
         Op.Charge (Byte_Count (Queue.Length), Result);
         for J of Seen loop
            if P = 1 then
               Items (J).In_First := True;
            else
               Items (J).Users := Natural'Min (2, Items (J).Users + 1);
               if Items (J).Users = 1 then
                  Items (J).Owner := P;
               end if;
            end if;
         end loop;
         if P > 1 then
            Uses (P) := Queue;
         end if;
      end Use_Page;

      --  Decides each object's part and number: the later pages, the shared and the other objects from 1, then
      --  the linearization dictionary, the catalog, the hint stream and the first page.
      procedure Arrange is
         Next : Objects.Object_Number := 1;
         procedure Number (List : Position_Vectors.Vector) is
         begin
            for J of List loop
               Items (J).Number := Next;
               Next := Next + 1;
            end loop;
         end Number;
      begin
         for J in Items.First_Index .. Items.Last_Index loop
            declare
               I : Item renames Items (J);
            begin
               case I.Kind is
                  when Catalog =>
                     I.Place := Catalog_Part;
                  when Page =>
                     I.Place := (if I.Position = 1 then First_Page else Other_Page);
                     Lists (I.Position).Prepend (J);
                  when Tree =>
                     I.Place := Rest_Part;
                     Rest.Append (J);
                  when Plain =>
                     if I.In_First then
                        I.Place := First_Page;
                        Lists (1).Append (J);
                     elsif I.Users = 1 then
                        I.Place := Other_Page;
                        Lists (I.Owner).Append (J);
                     elsif I.Users = 2 then
                        I.Place := Shared_Part;
                        Shared.Append (J);
                     else
                        I.Place := Rest_Part;
                        Rest.Append (J);
                     end if;
               end case;
            end;
         end loop;
         for P in 2 .. Pages loop
            Number (Lists (P));
         end loop;
         Number (Shared);
         Number (Rest);
         --  The linearization dictionary, the catalog and the hint stream take the next three.
         Items (Index.Element (Catalog_Ref.Number)).Number := Next + 1;
         Next := Next + 3;
         --  Discovery stopped 8 short of the largest number, so the three added and the first page fit.
         Number (Lists (1));
      end Arrange;

      Catalog_Text, First_Text, Later_Text, Shared_Text, Rest_Text : aliased Internal.Byte_Buffers.Builder;
      type Builder_Access is access all Internal.Byte_Buffers.Builder;
      Parts : constant array (1 .. 5) of Builder_Access :=
        [Catalog_Text'Access, First_Text'Access, Later_Text'Access, Shared_Text'Access, Rest_Text'Access];

      --  Writes Value with its references renumbered, those not copied as null.
      procedure Put_Value (Output : in out Writer.Output; Value : Objects.Object; Depth : Natural := 0) is
      begin
         if Depth > Max_Depth then
            Output.Result := Invalid_Document;
            return;
         end if;
         case Objects.Kind (Value) is
            when Objects.Reference_Object =>
               declare
                  Old : constant Objects.Object_Number := Objects.Reference_Value (Value).Number;
               begin
                  if Index.Contains (Old) then
                     Output.Put_Integer (Long_Long_Integer (Items (Index.Element (Old)).Number));
                     Output.Put (" 0 R");
                  else
                     Output.Put ("null");
                  end if;
               end;
            when Objects.Array_Object =>
               Output.Put ("[");
               for I in 1 .. Objects.Length (Value) loop
                  Output.Put (if I > 1 then " " else "");
                  Put_Value (Output, Objects.Element (Value, I), Depth + 1);
               end loop;
               Output.Put ("]");
            when Objects.Dictionary_Object =>
               Output.Put ("<<");
               for I in 1 .. Objects.Length (Value) loop
                  Output.Put_Name (Objects.Key_At (Value, I));
                  Output.Put (" ");
                  Put_Value (Output, Objects.Value_At (Value, I), Depth + 1);
               end loop;
               Output.Put (">>");
            when others =>
               Output.Put_Object (Value);
         end case;
      end Put_Value;

      --  Whether a stream's /Filter names a crypt filter of its own, which a decrypted copy cannot keep (D60).
      function Names_Crypt (Dict : Objects.Object) return Boolean is
         Filter : constant Objects.Object := Objects.Get (Dict, "Filter");
      begin
         return Objects.Is_Name (Filter, "Crypt")
           or else (Objects.Kind (Filter) = Objects.Array_Object
                    and then (for some K in 1 .. Objects.Length (Filter) =>
                                Objects.Is_Name (Objects.Element (Filter, K), "Crypt")));
      end Names_Crypt;

      --  Data as the copy holds it: as it is, or encrypted for object Number when the copy is sealed.
      procedure Put_Sealed
        (Data : Byte_Array; Number : Objects.Object_Number; Sealed : in out Internal.Byte_Buffers.Owned) is
      begin
         Sealed.Allocate (Op'Unchecked_Access, Internal.Security.Sealed_Length (Internal.Security.AES_256,
                                                                              Data'Length), Result);
         if Result = Success then
            Seal.Encrypt (Op, Internal.Security.AES_256, Number, 0, Data, Sealed.Data.all, Result);
         end if;
      end Put_Sealed;

      --  Appends one object to Into, noting where it starts and its length. Its strings are encrypted when the copy
      --  is sealed; a stream's data is copied byte for byte, unless it must be decrypted or encrypted, when it is
      --  read whole.
      procedure Put_Item (J : Positive; Into : not null access Internal.Byte_Buffers.Builder) is
         I : Item renames Items (J);
         Output : Writer.Output (Into);
         Start : constant Natural := Into.Length;
         Recoded : constant Boolean := Objects.Kind (I.Value) = Objects.Stream_Object and then (Guarded or Sealing);
         Clear, Sealed : Internal.Byte_Buffers.Owned;

         --  The bytes a recoded stream's data takes.
         function Recoded_Length return Natural is (if Sealing then Sealed.Length else Clear.Length);

         procedure Put_Dictionary (Value : Objects.Object; Skip : String := "") is
         begin
            for K in 1 .. Objects.Length (Value) loop
               if Objects.Key_At (Value, K) /= Skip then
                  Output.Put_Name (Objects.Key_At (Value, K));
                  Output.Put (" ");
                  Put_Value (Output, Objects.Value_At (Value, K), 1);
               end if;
            end loop;
         end Put_Dictionary;
      begin
         I.Offset := Start;
         if Recoded then
            if Guarded and then Names_Crypt (Objects.Stream_Dictionary (I.Value)) then
               Result := Unsupported_Feature;
               return;
            end if;
            Internal.Filters.Read_Encoded (Op, State.Store.Source.all, I.Value, Clear, Result);
            if Result = Success and then Sealing then
               if Clear.Is_Empty then
                  Put_Sealed (Byte_Array'(1 .. 0 => 0), I.Number, Sealed);
               else
                  Put_Sealed (Clear.Data.all (1 .. Clear.Length), I.Number, Sealed);
               end if;
               Clear.Free;
            end if;
            if Result /= Success then
               return;
            end if;
         end if;
         if Sealing then
            Output.Guard := Seal'Unchecked_Access;
            Output.Work := Op'Unchecked_Access;
            Output.Number := I.Number;
         end if;
         Output.Put_Integer (Long_Long_Integer (I.Number));
         Output.Put (" 0 obj" & ASCII.LF);
         case I.Kind is
            when Page =>
               Output.Put ("<<");
               Put_Dictionary (I.Value);
               for Key in Inherited_Key loop
                  if not Objects.Has_Key (I.Value, Key_Name (Key))
                    and then Objects.Kind (Entry_Value (Page_Entry (I), Key)) /= Objects.Null_Object
                  then
                     Output.Put_Name (Key_Name (Key));
                     Output.Put (" ");
                     Put_Value (Output, Entry_Value (Page_Entry (I), Key), 1);
                  end if;
               end loop;
               Output.Put (">>");
            when Tree =>
               Output.Put ("<<");
               for K in 1 .. Objects.Length (I.Value) loop
                  if not Is_Inherited (Objects.Key_At (I.Value, K)) then
                     Output.Put_Name (Objects.Key_At (I.Value, K));
                     Output.Put (" ");
                     Put_Value (Output, Objects.Value_At (I.Value, K), 1);
                  end if;
               end loop;
               Output.Put (">>");
            when Catalog =>
               if Sealing and then Objects.Kind (I.Value) = Objects.Dictionary_Object then
                  --  AES-256 in a PDF 1.7 file is Adobe's extension level 8, beside the catalog's other extensions.
                  declare
                     Given : constant Objects.Object := Objects.Get (I.Value, "Extensions");
                  begin
                     Output.Put ("<<");
                     Put_Dictionary (I.Value, Skip => "Extensions");
                     Output.Put ("/Extensions<<");
                     if Objects.Kind (Given) = Objects.Dictionary_Object then
                        Put_Dictionary (Given, Skip => "ADBE");
                     end if;
                     Output.Put ("/ADBE<</BaseVersion/1.7/ExtensionLevel 8>>>>>>");
                  end;
               else
                  Put_Value (Output, I.Value);
               end if;
            when Plain =>
               if Objects.Kind (I.Value) = Objects.Stream_Object then
                  Output.Put ("<<");
                  Put_Dictionary (Objects.Stream_Dictionary (I.Value), Skip => "Length");
                  Output.Put ("/Length ");
                  Output.Put_Integer (Long_Long_Integer (if Recoded then Long_Long_Integer (Recoded_Length)
                                                         else Long_Long_Integer (Objects.Stream_Length (I.Value))));
                  Output.Put (">>" & ASCII.LF & "stream" & ASCII.LF);
               else
                  Put_Value (Output, I.Value);
               end if;
         end case;
         Result := Output.Result;
         if Result = Success and then Recoded then
            if Sealing and then not Sealed.Is_Empty then
               Into.Append (Sealed.Data.all (1 .. Sealed.Length), Result);
            elsif not Sealing and then not Clear.Is_Empty then
               Into.Append (Clear.Data.all (1 .. Clear.Length), Result);
            end if;
            if Result = Success then
               Into.Append (To_Bytes (ASCII.LF & "endstream"), Result);
            end if;
         elsif Result = Success and then Objects.Kind (I.Value) = Objects.Stream_Object then
            --  The encoded data, byte for byte.
            declare
               Chunk : Byte_Array (1 .. Chunk_Bytes);
               Offset : Byte_Count := Objects.Stream_Offset (I.Value);
               Left : Byte_Count := Objects.Stream_Length (I.Value);
            begin
               while Result = Success and then Left > 0 loop
                  declare
                     Piece : Byte_Array renames Chunk (1 .. Natural (Byte_Count'Min (Chunk_Bytes, Left)));
                  begin
                     Op.Charge ((Piece'Length + 63) / 64, Result);
                     if Result = Success then
                        State.Store.Source.Read_At (Offset, Piece, Result);
                     end if;
                     if Result = Success then
                        Into.Append (Piece, Result);
                        Offset := Offset + Piece'Length;
                        Left := Left - Piece'Length;
                     end if;
                  end;
               end loop;
            end;
            if Result = Success then
               Into.Append (To_Bytes (ASCII.LF & "endstream"), Result);
            end if;
         end if;
         Clear.Free;
         Sealed.Free;
         if Result = Success then
            Into.Append (To_Bytes (ASCII.LF & "endobj" & ASCII.LF), Result);
         end if;
         I.Length := Into.Length - Start;
      end Put_Item;

      procedure Put_List (List : Position_Vectors.Vector; Into : not null access Internal.Byte_Buffers.Builder) is
      begin
         for J of List loop
            exit when Result /= Success;
            Put_Item (J, Into);
         end loop;
      end Put_List;

      --  Value as PDF text, its references renumbered.
      function Text_Of (Value : Objects.Object) return String is
         Text : aliased Internal.Byte_Buffers.Builder;
         Output : Writer.Output (Text'Access);
      begin
         Text.Start (Op'Unchecked_Access, 4_096);
         Put_Value (Output, Value);
         if Output.Result /= Success then
            return "";
         end if;
         return [for I in 1 .. Text.Length => Character'Val (Text.Element (I))];
      end Text_Of;

      Main_Count : Objects.Object_Number := 0;
      Version : Internal.Cross_References.Pdf_Version;
   begin
      Result := Invalid_State;
      if State = null then
         return;
      elsif not State.Store.Source.Tracked then
         return;
      elsif not State.Store.Source.Current then
         Result := IO_Error;
         return;
      end if;
      Guarded := Internal.Sources.Security (State.Store.Source).Active;
      Pages := Internal.Page_Tree.Count (State.Pages);
      if Pages = 0 then
         Result := Unsupported_Feature;
         return;
      end if;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         return;
      end if;
      Op.Reserve_Work (Chunk_Bytes, Result);
      if Result /= Success then
         return;
      end if;
      if Protect /= null and then Security.Is_Set (Protect.all) then
         Seal.Create (Op, Security.User_Password (Protect.all), Security.Owner_Password (Protect.all),
                      Security.Permission_Flags (Security.Allowed (Protect.all)), Entries, Result);
         if Result /= Success then
            return;
         end if;
         Sealing := True;
      end if;
      Version := State.Store.Index.Version;
      Discover;
      if Result /= Success then
         return;
      end if;
      Lists.Set_Length (Ada.Containers.Count_Type (Pages));
      Uses.Set_Length (Ada.Containers.Count_Type (Pages));
      for P in 1 .. Pages loop
         exit when Result /= Success;
         Use_Page (P);
      end loop;
      if Result = Success then
         Arrange;
      end if;
      if Result /= Success then
         return;
      end if;
      Main_Count := Objects.Object_Number (Natural (Items.Length) - Natural (Lists (1).Length) - 1);
      for B of Parts loop
         B.all.Start (Op'Unchecked_Access, Part_Ceiling);
      end loop;
      Put_Item (Index.Element (Catalog_Ref.Number), Catalog_Text'Access);
      Put_List (Lists (1), First_Text'Access);
      for P in 2 .. Pages loop
         Put_List (Lists (P), Later_Text'Access);
      end loop;
      Put_List (Shared, Shared_Text'Access);
      Put_List (Rest, Rest_Text'Access);
      if Result /= Success then
         return;
      end if;
      declare
         M : constant Natural := Natural (Main_Count);
         F : constant Natural := Natural (Lists (1).Length);
         --  A sealed copy's encryption dictionary is the last object of the first page's section, after the catalog.
         Sealed_Objects : constant Natural := (if Sealing then 1 else 0);
         Size : constant Natural := M + 4 + F + Sealed_Objects;
         Page_One : constant Natural := Natural (Items (Lists (1).First_Element).Number);
         --  AES-256 needs PDF 1.7 with Adobe's extension level 8, or later.
         Raised : constant Boolean :=
           Sealing and then (Version.Major < 1 or else (Version.Major = 1 and then Version.Minor < 7));
         Header : constant String :=
           "%PDF-" & (if Raised then "1.7" else Decimal (Version.Major) & "." & Decimal (Version.Minor)) & ASCII.LF
           & "%" & Character'Val (16#E2#) & Character'Val (16#E3#) & Character'Val (16#CF#)
           & Character'Val (16#D3#) & ASCII.LF;
         Trailer : constant Objects.Object := State.Store.Index.Trailer;
         --  A sealed copy's identifier is the random salt ending /U, written twice, as D60 gives it.
         Identity : constant String :=
           (if Sealing then "/Encrypt " & Decimal (Size - 1) & " 0 R/ID[<" & Hex (Entries.U (33 .. 48)) & "><"
                            & Hex (Entries.U (33 .. 48)) & ">]"
            elsif Objects.Kind (Objects.Get (Trailer, "ID")) = Objects.Array_Object
            then "/ID " & Text_Of (Objects.Get (Trailer, "ID")) else "");
         Encryption_Text : constant String := (if Sealing then Encryption (Size - 1, Entries) else "");
         Information : constant String :=
           (if Info_Ref.Number /= 0 and then Index.Contains (Info_Ref.Number)
            then "/Info " & Decimal (Natural (Items (Index.Element (Info_Ref.Number)).Number)) & " 0 R" else "");

         function Linearization (L, Hint_Offset, Hint_Length, E, T : Natural) return String is
           (Decimal (M + 1) & " 0 obj" & ASCII.LF & "<</Linearized 1/L " & Padded (L) & "/H [" & Padded (Hint_Offset)
            & " " & Padded (Hint_Length) & "]/O " & Decimal (Page_One) & "/E " & Padded (E) & "/N " & Decimal (Pages)
            & "/T " & Padded (T) & ">>" & ASCII.LF & "endobj" & ASCII.LF);

         First_Head : constant String :=
           "xref" & ASCII.LF & Decimal (M + 1) & " " & Decimal (3 + F + Sealed_Objects) & ASCII.LF;
         function First_Tail (Prev : Natural) return String is
           ("trailer" & ASCII.LF & "<</Size " & Decimal (Size) & "/Root " & Decimal (M + 2) & " 0 R" & Information
            & Identity & "/Prev " & Padded (Prev) & ">>" & ASCII.LF & "startxref" & ASCII.LF & "0" & ASCII.LF
            & "%%EOF" & ASCII.LF);
         Main_Head : constant String :=
           "xref" & ASCII.LF & "0 " & Decimal (M + 1) & ASCII.LF & "0000000000 65535 f " & ASCII.LF;

         function Entry_Text (Offset : Natural) return String is (Padded (Offset) & " 00000 n " & ASCII.LF);

         Lin_Length : constant Natural := Linearization (0, 0, 0, 0, 0)'Length;
         First_Length : constant Natural := First_Head'Length + 20 * (3 + F + Sealed_Objects) + First_Tail (0)'Length;
         --  Offsets as if the hint stream were not there, as the hint tables give them (Annex F.4).
         Base : constant Natural :=
           Header'Length + Lin_Length + First_Length + Catalog_Text.Length + Encryption_Text'Length;
         Hints : Bit_Writer;
         Shared_At : Natural;
         Page_Count, Page_Length : array (1 .. Pages) of Natural := [others => 0];
         Most_Shares, Most_Id : Natural := 0;
         Least_Group, Most_Group : Natural := Natural'Last;
      begin
         --  Each object's place in the shared object hint table: the first page's, then the shared ones.
         for K in 1 .. F loop
            Items (Lists (1) (K)).Share := K - 1;
         end loop;
         for K in 1 .. Natural (Shared.Length) loop
            Items (Shared (K)).Share := F + K - 1;
         end loop;
         for P in 1 .. Pages loop
            Page_Count (P) := Natural (Lists (P).Length);
            if P = 1 then
               Page_Length (P) := First_Text.Length;
            else
               for J of Lists (P) loop
                  Page_Length (P) := Page_Length (P) + Items (J).Length;
               end loop;
               declare
                  Shares : Natural := 0;
               begin
                  for J of Uses (P) loop
                     if Items (J).Place in First_Page | Shared_Part then
                        Shares := Shares + 1;
                        Most_Id := Natural'Max (Most_Id, Items (J).Share);
                     end if;
                  end loop;
                  Most_Shares := Natural'Max (Most_Shares, Shares);
               end;
            end if;
         end loop;
         --  The page offset hint table (F.4.1).
         declare
            Least_Count : constant Natural := Page_Count'Reduce (Natural'Min, Natural'Last);
            Least_Length : constant Natural := Page_Length'Reduce (Natural'Min, Natural'Last);
            Count_Bits : constant Natural := Bits (Page_Count'Reduce (Natural'Max, 0) - Least_Count);
            Length_Bits : constant Natural := Bits (Page_Length'Reduce (Natural'Max, 0) - Least_Length);
            Share_Bits : constant Natural := Bits (Most_Shares);
            Id_Bits : constant Natural := Bits (Most_Id);
            procedure Each_Share (P : Positive; Put : not null access procedure (Id : Natural)) is
            begin
               for J of Uses (P) loop
                  if Items (J).Place in First_Page | Shared_Part then
                     Put (Items (J).Share);
                  end if;
               end loop;
            end Each_Share;
            procedure Put_Id (Id : Natural) is
            begin
               Put_Bits (Hints, Id, Id_Bits);
            end Put_Id;
            Shares : Natural;
            procedure Count_Share (Id : Natural) is
               pragma Unreferenced (Id);
            begin
               Shares := Shares + 1;
            end Count_Share;
         begin
            Put_Bits (Hints, Least_Count, 32);
            Put_Bits (Hints, Base, 32);
            Put_Bits (Hints, Count_Bits, 16);
            Put_Bits (Hints, Least_Length, 32);
            Put_Bits (Hints, Length_Bits, 16);
            Put_Bits (Hints, 0, 32);
            Put_Bits (Hints, 0, 16);
            Put_Bits (Hints, Least_Length, 32);
            Put_Bits (Hints, Length_Bits, 16);
            Put_Bits (Hints, Share_Bits, 16);
            Put_Bits (Hints, Id_Bits, 16);
            Put_Bits (Hints, 0, 16);
            Put_Bits (Hints, 4, 16);
            for P in 1 .. Pages loop
               Put_Bits (Hints, Page_Count (P) - Least_Count, Count_Bits);
            end loop;
            Flush (Hints);
            for P in 1 .. Pages loop
               Put_Bits (Hints, Page_Length (P) - Least_Length, Length_Bits);
            end loop;
            Flush (Hints);
            for P in 1 .. Pages loop
               Shares := 0;
               if P > 1 then
                  Each_Share (P, Count_Share'Access);
               end if;
               Put_Bits (Hints, Shares, Share_Bits);
            end loop;
            Flush (Hints);
            for P in 2 .. Pages loop
               Each_Share (P, Put_Id'Access);
            end loop;
            Flush (Hints);
            --  No numerators and no content stream offsets; a page's content is as long as the page.
            Flush (Hints);
            Flush (Hints);
            for P in 1 .. Pages loop
               Put_Bits (Hints, Page_Length (P) - Least_Length, Length_Bits);
            end loop;
            Flush (Hints);
         end;
         --  The shared object hint table (F.4.2), each object a group of its own.
         Shared_At := Natural (Hints.Data.Length);
         for J of Lists (1) loop
            Least_Group := Natural'Min (Least_Group, Items (J).Length);
            Most_Group := Natural'Max (Most_Group, Items (J).Length);
         end loop;
         for J of Shared loop
            Least_Group := Natural'Min (Least_Group, Items (J).Length);
            Most_Group := Natural'Max (Most_Group, Items (J).Length);
         end loop;
         declare
            Group_Bits : constant Natural := Bits (Most_Group - Least_Group);
         begin
            Put_Bits (Hints, (if Shared.Is_Empty then 0 else Natural (Items (Shared.First_Element).Number)), 32);
            Put_Bits (Hints, (if Shared.Is_Empty then 0 else Base + First_Text.Length + Later_Text.Length), 32);
            Put_Bits (Hints, F, 32);
            Put_Bits (Hints, F + Natural (Shared.Length), 32);
            Put_Bits (Hints, 0, 16);
            Put_Bits (Hints, Least_Group, 32);
            Put_Bits (Hints, Group_Bits, 16);
            for J of Lists (1) loop
               Put_Bits (Hints, Items (J).Length - Least_Group, Group_Bits);
            end loop;
            for J of Shared loop
               Put_Bits (Hints, Items (J).Length - Least_Group, Group_Bits);
            end loop;
            Flush (Hints);
            for K in 1 .. F + Natural (Shared.Length) loop
               Put_Bits (Hints, 0, 1);
            end loop;
            Flush (Hints);
         end;
         declare
            --  The hint tables, encrypted as every stream is when the copy is sealed; /S counts in the clear bytes.
            function Hint_Data return Byte_Array is
               Clear : constant Byte_Array := [for B of Hints.Data => B];
               Sealed : Internal.Byte_Buffers.Owned;
            begin
               if not Sealing then
                  return Clear;
               end if;
               Put_Sealed (Clear, Objects.Object_Number (M + 3), Sealed);
               if Result /= Success then
                  return Clear;
               end if;
               return Data : constant Byte_Array := Sealed.Data.all (1 .. Sealed.Length) do
                  Sealed.Free;
               end return;
            end Hint_Data;
            Data : constant Byte_Array := Hint_Data;
            Hint_Head : constant String :=
              Decimal (M + 3) & " 0 obj" & ASCII.LF & "<</S " & Decimal (Shared_At) & "/Length "
              & Decimal (Natural (Data'Length)) & ">>" & ASCII.LF & "stream" & ASCII.LF;
            Hint_Foot : constant String := ASCII.LF & "endstream" & ASCII.LF & "endobj" & ASCII.LF;
            Hint_Length : constant Natural := Hint_Head'Length + Data'Length + Hint_Foot'Length;
            Lin_At : constant Natural := Header'Length;
            Catalog_At : constant Natural := Lin_At + Lin_Length + First_Length;
            Encryption_At : constant Natural := Catalog_At + Catalog_Text.Length;
            Hint_At : constant Natural := Encryption_At + Encryption_Text'Length;
            First_At : constant Natural := Hint_At + Hint_Length;
            Later_At : constant Natural := First_At + First_Text.Length;
            Shared_Start : constant Natural := Later_At + Later_Text.Length;
            Rest_At : constant Natural := Shared_Start + Shared_Text.Length;
            Main_At : constant Natural := Rest_At + Rest_Text.Length;
            Main_Tail : constant String :=
              "trailer" & ASCII.LF & "<</Size " & Decimal (M + 1) & ">>" & ASCII.LF & "startxref" & ASCII.LF
              & Decimal (Lin_At + Lin_Length) & ASCII.LF & "%%EOF" & ASCII.LF;
            Main_Length : constant Natural := Main_Head'Length + 20 * M + Main_Tail'Length;
            Total : constant Long_Long_Integer := Long_Long_Integer (Main_At) + Long_Long_Integer (Main_Length);
            Table : aliased Internal.Byte_Buffers.Builder;

            procedure Send (Bytes : Byte_Array) is
               First : Natural := Bytes'First;
            begin
               while Result = Success and then First <= Bytes'Last loop
                  declare
                     Last : constant Natural := Natural'Min (Bytes'Last, First + Chunk_Bytes - 1);
                  begin
                     Result := Op.Poll;
                     if Result = Success then
                        Emit (Bytes (First .. Last));
                     end if;
                     First := Last + 1;
                  end;
               end loop;
            end Send;

            procedure Send (Text : String) is
            begin
               Send (To_Bytes (Text));
            end Send;

            procedure Send (Part_Text : in out Internal.Byte_Buffers.Builder) is
               Done : Internal.Byte_Buffers.Owned;
            begin
               if Result = Success and then Part_Text.Length > 0 then
                  Part_Text.Finish (Done, Result);
                  if Result = Success then
                     Send (Done.Data (1 .. Done.Length));
                  end if;
               end if;
            end Send;

            procedure Table_Entry (Offset : Natural) is
            begin
               if Result = Success then
                  Table.Append (To_Bytes (Entry_Text (Offset)), Result);
               end if;
            end Table_Entry;
         begin
            if Result /= Success then
               return;
            elsif Total > Long_Long_Integer (Part_Ceiling) then
               Result := Resource_Limit_Exceeded;
               return;
            end if;
            Send (Header);
            Send (Linearization (Natural (Total), Hint_At, Hint_Length, Later_At,
                                 Main_At + Main_Head'Length - 21));
            --  The first page's cross-reference section: the linearization dictionary, the catalog, the hint stream,
            --  the first page's objects and a sealed copy's encryption dictionary.
            Table.Start (Op'Unchecked_Access, Part_Ceiling);
            Table_Entry (Lin_At);
            Table_Entry (Catalog_At);
            Table_Entry (Hint_At);
            for J of Lists (1) loop
               Table_Entry (First_At + Items (J).Offset);
            end loop;
            if Sealing then
               Table_Entry (Encryption_At);
            end if;
            Send (First_Head);
            Send (Table);
            Send (First_Tail (Main_At));
            Send (Catalog_Text);
            Send (Encryption_Text);
            Send (Hint_Head);
            Send (Data);
            Send (Hint_Foot);
            Send (First_Text);
            Send (Later_Text);
            Send (Shared_Text);
            Send (Rest_Text);
            --  The main cross-reference section, in the order the objects are numbered.
            Table.Start (Op'Unchecked_Access, Part_Ceiling);
            for P in 2 .. Pages loop
               for J of Lists (P) loop
                  Table_Entry (Later_At + Items (J).Offset);
               end loop;
            end loop;
            for J of Shared loop
               Table_Entry (Shared_Start + Items (J).Offset);
            end loop;
            for J of Rest loop
               Table_Entry (Rest_At + Items (J).Offset);
            end loop;
            Send (Main_Head);
            Send (Table);
            Send (Main_Tail);
         end;
      end;
   end Write;
end Pdflib.Linearized_Copies;
