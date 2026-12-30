separate (Pdflib.Page_Copies)
procedure Write
  (First  : Documents.Document;
   Second : Documents.Document;
   Pages  : Choice_Vectors.Vector;
   Emit   : not null access procedure (Data : Byte_Array);
   Result : out Status;
   Cancel : Cancellation.Token_Access;
   Outline : Outline_Vectors.Vector;
   Replace_Outline : Boolean;
   Replacing : Replacement_Maps.Map;
   Protect : access constant Security.Protection)
is
   States : array (Source_Number) of Internal.Document_State.State_Access := [others => null];
   Choices : Choice_Vectors.Vector := Pages;
   Chosen : Chosen_Table;
   Numbers : Number_Table;
   Forms : Object_Table := [others => Objects.Null_Value];
   --  The sources' /Names /Dests trees and /Dests dictionaries.
   Name_Dests, Old_Dests : Object_Table := [others => Objects.Null_Value];
   --  The label of each choice's page, in the order of Choices, and whether any source has labels.
   Labels : Label_Vectors.Vector;
   Labelled : Boolean := False;
   Items : Item_Vectors.Vector;
   Outline_Root : Objects.Object_Number := 0;
   --  The new number of each choice's page, in the order of Choices.
   Kids : Offset_Vectors.Vector;
   Offsets : Offset_Vectors.Vector;
   Written : Byte_Count := 0;
   Next : Objects.Object_Number := First_Copied;
   Spare : aliased Internal.Budgets.Operation;
   --  The new document's encryption, when Protect is set (D60): its handler, what its dictionary
   --  holds and that dictionary's number. Plain writes an object without it (the dictionary).
   Seal : aliased Internal.Security.Handler;
   Sealing : Boolean := False;
   Plain : Boolean := False;
   Entries : Internal.Security.Revision_6_Entries;
   Encrypt_Number : Objects.Object_Number := 0;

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
      if Sealing and then not Plain then
         --  Revision 6 encrypts every object with the file key, whatever its number.
         Output.Guard := Seal'Unchecked_Access;
         Output.Work := Op;
         Output.Number := 1;
      end if;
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
   procedure Copy_Source (Source : Source_Number) is separate;

   --  The catalog, with the sources' forms combined.
   --  The outline entries kept, as new objects after the copied ones, and their root.
   procedure Put_Outline is separate;

   --  The given outline as kept items: titles in UTF-16BE, parents from the levels.
   procedure Take_Given_Outline is separate;

   --  The catalog's /Outlines, /PageLabels, /Names and /Dests.
   procedure Put_Navigation (Output : in out Writer.Output) is separate;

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
      if Sealing then
         --  AES-256 in a PDF 1.7 file is Adobe's extension level 8.
         Output.Put ("/Extensions<</ADBE<</BaseVersion/1.7/ExtensionLevel 8>>>>");
      end if;
      Put_Navigation (Output);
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

   --  The new document's encryption dictionary, numbered Next, its strings as they are (D60).
   procedure Put_Encryption is
      procedure Fill (Output : in out Writer.Output) is
      begin
         Output.Put_Integer (Long_Long_Integer (Next));
         Output.Put (" 0 obj" & ASCII.LF & "<</Filter/Standard/V 5/R 6/Length 256"
                     & "/CF<</StdCF<</AuthEvent/DocOpen/CFM/AESV3/Length 32>>>>/StmF/StdCF/StrF/StdCF/P ");
         Output.Put_Integer (Long_Long_Integer (Entries.P));
         Output.Put ("/O");
         Output.Put_Hex (Entries.O);
         Output.Put ("/U");
         Output.Put_Hex (Entries.U);
         Output.Put ("/OE");
         Output.Put_Hex (Entries.OE);
         Output.Put ("/UE");
         Output.Put_Hex (Entries.UE);
         Output.Put ("/Perms");
         Output.Put_Hex (Entries.Perms);
         Output.Put ("/EncryptMetadata true>>" & ASCII.LF & "endobj" & ASCII.LF);
      end Fill;
   begin
      if Next = Objects.Max_Object_Number then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Encrypt_Number := Next;
      Offsets.Append (Written);
      Plain := True;
      Put_Object (Spare'Unchecked_Access, Fill'Access);
      Plain := False;
      Next := Next + 1;
   end Put_Encryption;

   procedure Put_Table is
      At_Table : constant Byte_Count := Written;
      Count : constant Positive := Natural (Next);
   begin
      Send ("xref" & ASCII.LF & "0" & Count'Image & ASCII.LF & "0000000000 65535 f" & ASCII.CR & ASCII.LF);
      for Offset of Offsets loop
         Send (Padded (Offset) & " 00000 n" & ASCII.CR & ASCII.LF);
      end loop;
      Send ("trailer" & ASCII.LF & "<</Size" & Count'Image & "/Root 1 0 R");
      if Sealing then
         --  The file identifier: the random salts at the end of /U, written twice.
         Send ("/Encrypt" & Encrypt_Number'Image & " 0 R/ID[<" & Hex (Entries.U (33 .. 48)) & "><"
               & Hex (Entries.U (33 .. 48)) & ">]");
      end if;
      Send (">>" & ASCII.LF & "startxref" & ASCII.LF & Padded (At_Table) & ASCII.LF & "%%EOF" & ASCII.LF);
   end Put_Table;

   function Refused (State : Internal.Document_State.State_Access) return Status is
   begin
      if not State.Store.Source.Tracked then
         return Invalid_State;
      elsif not State.Store.Source.Current then
         return IO_Error;
      end if;
      return Success;
   end Refused;

   --  Whether Box is finite, within a million units and not empty.
   function Good_Crop (Box : Geometry.Rectangle) return Boolean is
     ((for all V of Long_Float_Array'[Box.Lower_Left.X, Box.Lower_Left.Y, Box.Upper_Right.X, Box.Upper_Right.Y]
       => V'Valid and then abs V <= 1.0E6)
      and then Box.Upper_Right.X > Box.Lower_Left.X and then Box.Upper_Right.Y > Box.Lower_Left.Y);
   --  Whether Given keeps the rules of Outline_Entry for a document of Count pages.
   function Good_Outline (Given : Outline_Vectors.Vector; Count : Natural) return Boolean is
      Before : Natural := 0;
   begin
      if Natural (Given.Length) > Max_Outline_Items then
         return False;
      end if;
      for E of Given loop
         if E.Level > Before + 1 or else E.Level > Max_Outline_Depth or else E.Page > Count
           or else Ada.Strings.Wide_Wide_Unbounded.Length (E.Title) > Max_Title
         then
            return False;
         end if;
         Before := E.Level;
      end loop;
      return True;
   end Good_Outline;

   --  Whether a choice's crop box or the given outline cannot be written.
   function Bad_Arguments return Boolean is
     ((for some C of Choices => C.Cropped and then not C.Blank and then not Good_Crop (C.Crop))
      or else (for some C of Choices => C.Blank and then not (C.Size.X in Min_Blank .. Max_Blank
                                                               and then C.Size.Y in Min_Blank .. Max_Blank))
      or else (Replace_Outline and then not Good_Outline (Outline, Natural (Choices.Length))));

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
      if Choices.Is_Empty or else Natural (Choices.Length) > Max_Pages or else Bad_Arguments then
         return;
      end if;
      for C of Choices loop
         if C.Blank then
            C.Source := 1;
         elsif C.Page > Page_Tree.Count (States (C.Source).Pages) or else Chosen (C.Source).Contains (C.Page) then
            return;
         else
            Chosen (C.Source).Insert (C.Page);
         end if;
      end loop;
      Result := Success;
      for S in Source_Number loop
         if Result = Success and then not Chosen (S).Is_Empty then
            Result := Refused (States (S));
         end if;
      end loop;
   end Validate;

   --  A new empty page of Size, numbered Next, under the new page tree (D59).
   procedure Put_Blank (Size : Geometry.Point) is
      procedure Fill (Output : in out Writer.Output) is
      begin
         Output.Put_Integer (Long_Long_Integer (Next));
         Output.Put (" 0 obj" & ASCII.LF & "<</Type/Page/Parent 2 0 R/Resources<<>>/MediaBox[0 0 ");
         Output.Put_Real (Size.X);
         Output.Put (" ");
         Output.Put_Real (Size.Y);
         Output.Put ("]>>" & ASCII.LF & "endobj" & ASCII.LF);
      end Fill;
   begin
      if Next = Objects.Max_Object_Number then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Kids.Append (Byte_Count (Next));
      Offsets.Append (Written);
      Put_Object (Spare'Unchecked_Access, Fill'Access);
      Next := Next + 1;
   end Put_Blank;

   --  The page tree, the catalog and the cross-reference table after the copied objects.
   procedure Finish is
      Catalog_Offset, Root_Offset : Byte_Count := 0;
   begin
      Internal.Document_State.Begin_Query (States (Choices.First_Element.Source), Spare, Cancel, Result);
      for C of Choices loop
         exit when Result /= Success;
         if C.Blank then
            Put_Blank (C.Size);
         else
            Kids.Append (Byte_Count (Numbers (C.Source).Element (Page_Tree.Element (States (C.Source).Pages, C.Page)
              .Ref.Number)));
         end if;
      end loop;
      if Result = Success then
         if Replace_Outline then
            Take_Given_Outline;
         end if;
         Put_Outline;
      end if;
      if Result = Success then
         Catalog_Offset := Written;
         Put_Object (Spare'Unchecked_Access, Put_Catalog'Access);
      end if;
      if Result = Success then
         Root_Offset := Written;
         Put_Object (Spare'Unchecked_Access, Put_Root'Access);
      end if;
      if Result = Success and then Sealing then
         Put_Encryption;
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
   if Protect /= null and then Security.Is_Set (Protect.all) then
      declare
         Setup : aliased Internal.Budgets.Operation;
      begin
         Internal.Document_State.Begin_Query (States (Choices.First_Element.Source), Setup, Cancel, Result);
         if Result = Success then
            Seal.Create (Setup, Security.User_Password (Protect.all), Security.Owner_Password (Protect.all),
                         Security.Permission_Flags (Security.Allowed (Protect.all)), Entries, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         Sealing := True;
      end;
   end if;
   Labels.Set_Length (Choices.Length);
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
