with Pdflib.Internal.Deflate_Output;
with Pdflib.Internal.Embedded_Fonts;
with Pdflib.Internal.Field_Text;
with Pdflib.Pages;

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
   Protect : access constant Security.Protection;
   Stamp : Stamping;
   Drop_Form : Boolean := False)
is
   States : array (Source_Number) of Internal.Document_State.State_Access := [others => null];
   Choices : Choice_Vectors.Vector := Pages;
   Chosen : Chosen_Table;
   Numbers : Number_Table;
   Forms : Object_Table := [others => Objects.Null_Value];
   --  The sources' /OCProperties, with /OCGs, /D and the arrays of /D resolved.
   Layers : Object_Table := [others => Objects.Null_Value];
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

   --  A chosen page as it is shown, when stamping (D61): its crop box clipped to its media box in
   --  default user space, its rotation with the turn added, and its user unit.
   type Page_Frame is record
      Box      : Geometry.Rectangle;
      Rotation : Natural := 0;
      Unit     : Long_Float := 1.0;
   end record;
   package Frame_Vectors is new Ada.Containers.Vectors (Positive, Page_Frame);
   package Place_Maps is new Ada.Containers.Ordered_Maps (Positive, Positive);
   Stamping_On : constant Boolean := not Stamp.Stamps.Is_Empty or else not Stamp.Pictures.Is_Empty;
   --  Each choice's frame, by its position, and each source's chosen pages' positions.
   Frames : Frame_Vectors.Vector;
   Places : array (Source_Number) of Place_Maps.Map;
   --  The Helvetica font of the stamps and the stream that saves the graphics state before a page's
   --  content, once numbered.
   Font_Number, Head_Number : Objects.Object_Number := 0;
   --  With a font file (D64): its face, and the numbers of the font's other objects after Head_Number.
   Embedded : constant Boolean := Stamping_On and then Ada.Strings.Unbounded.Length (Stamp.Font_File) > 0;
   Face : Internal.Embedded_Fonts.Face;
   Font_Objects : constant := Internal.Embedded_Fonts.Object_Count - 1;

   --  A picture decoded (D73): its size in pixels and its samples compressed, the colour as RGB and the
   --  transparency as gray, null when every pixel is opaque.
   type Prepared_Picture is record
      Width, Height : Natural := 0;
      Colour, Alpha : Internal.Byte_Array_Access;
   end record;
   type Prepared_Array is array (Positive range <>) of Prepared_Picture;
   Prepared : Prepared_Array (1 .. Natural (Stamp.Pictures.Length));
   --  Two numbers each picture keeps after the font's: its image and its soft mask, or a null object.
   Picture_Objects : constant Natural := 2 * Prepared'Length;

   --  The number of picture K's image; its soft mask's is one more.
   function Picture_Number (K : Positive) return Objects.Object_Number is
     (Head_Number + 1 + Objects.Object_Number ((if Embedded then Font_Objects else 0) + 2 * (K - 1)));

   --  Whether picture K goes on the page at Choice.
   function On_Page (K : Positive; Choice : Positive) return Boolean is
     (Stamp.Pictures (K).Page in 0 | Choice);

   --  Decodes the pictures and compresses their samples: Invalid_Argument for one that does not decode.
   procedure Load_Pictures is separate;

   --  Frees what Load_Pictures made.
   procedure Free_Pictures is
   begin
      for P of Prepared loop
         Internal.Deflate_Output.Free (P.Colour);
         Internal.Deflate_Output.Free (P.Alpha);
      end loop;
   end Free_Pictures;

   function Decimal_Image (N : Long_Long_Integer) return String is
      Image : constant String := Long_Long_Integer'Image (N);
   begin
      return Image (Image'First + 1 .. Image'Last);
   end Decimal_Image;

   function Decimal_Image (N : Natural) return String is (Decimal_Image (Long_Long_Integer (N)));

   --  Value for a content stream, with four decimals: enough for a turned text matrix to stay square.
   function Fixed (Value : Long_Float) return String is
      Scaled : constant Long_Long_Integer := Long_Long_Integer (Value * 10_000.0);
      Part : constant String := Decimal_Image (abs Scaled mod 10_000 + 10_000);
   begin
      return (if Scaled < 0 then "-" else "") & Decimal_Image (abs Scaled / 10_000) & "."
        & Part (Part'First + 1 .. Part'Last);
   end Fixed;

   --  Reads and loads the stamping's font file and takes the glyphs every stamp needs, with the digits
   --  numbers are written in: Unsupported_Feature for a file that cannot be read, is no TrueType font,
   --  or lacks a glyph.
   procedure Load_Stamp_Font is separate;

   --  What draws the stamps on the page at Choice, in a box of Width by Height shown upright.
   function Stamp_Content (Choice : Positive; Width, Height, Unit : Long_Float) return String is separate;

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

   --  The catalog, with the sources' forms combined.
   --  The outline entries kept, as new objects after the copied ones, and their root.
   procedure Put_Outline is separate;

   --  The given outline as kept items: titles in UTF-16BE, parents from the levels.
   procedure Take_Given_Outline is separate;

   --  The catalog's /Outlines, /PageLabels, /Names and /Dests.
   procedure Put_Navigation (Output : in out Writer.Output) is separate;

   --  The catalog's /OCProperties: one source's as it is; several sources' groups, settings, order, radio groups
   --  and locks joined, the first one's other settings kept and a later source whose base state differs from the
   --  first's listing its groups on or off, so that every group starts as in its own document.
   procedure Put_Layers (Output : in out Writer.Output) is
      Count : Natural := 0;
      First : Source_Number := 1;
      function Default_Of (S : Source_Number) return Objects.Object is (Objects.Get (Layers (S), "D"));
      function Array_Of (S : Source_Number; Key : String) return Objects.Object is
        (Objects.Get (Default_Of (S), Key));
      function Base_Off (S : Source_Number) return Boolean is (Objects.Is_Name (Array_Of (S, "BaseState"), "OFF"));
      --  Whether the array Item holds a reference to object Number.
      function Holds (Item : Objects.Object; Number : Objects.Object_Number) return Boolean is
        (Objects.Kind (Item) = Objects.Array_Object
         and then (for some I in 1 .. Objects.Length (Item) =>
                     Objects.Kind (Objects.Element (Item, I)) = Objects.Reference_Object
                     and then Objects.Reference_Value (Objects.Element (Item, I)).Number = Number));
      --  The elements of Key's array of every source, or of /D's when In_Default; with Extra, a later source's
      --  groups that its base state sets to the state Key names.
      procedure Joined
        (Key : String; In_Default : Boolean; Extra : Boolean := False; Groups_Otherwise : Boolean := False)
      is
      begin
         Output.Put ("[");
         for S in Source_Number loop
            if Objects.Kind (Layers (S)) = Objects.Dictionary_Object then
               declare
                  Groups : constant Objects.Object := Objects.Get (Layers (S), "OCGs");
                  Own : constant Objects.Object :=
                    (if In_Default then Array_Of (S, Key) else Objects.Get (Layers (S), Key));
                  Item : constant Objects.Object :=
                    (if Groups_Otherwise and then Objects.Kind (Own) /= Objects.Array_Object then Groups else Own);
               begin
                  if Objects.Kind (Item) = Objects.Array_Object then
                     for I in 1 .. Objects.Length (Item) loop
                        Output.Put (" ");
                        Put_Value (Output, Objects.Element (Item, I), S);
                     end loop;
                  end if;
                  --  Groups a later source leaves at a base state the first does not have.
                  if Extra and then S /= First and then Base_Off (S) /= Base_Off (First)
                    and then (Key = "OFF") = Base_Off (S)
                  then
                     for I in 1 .. Objects.Length (Groups) loop
                        declare
                           G : constant Objects.Object := Objects.Element (Groups, I);
                        begin
                           if Objects.Kind (G) = Objects.Reference_Object
                             and then not Holds (Array_Of (S, (if Key = "OFF" then "ON" else "OFF")),
                                                 Objects.Reference_Value (G).Number)
                           then
                              Output.Put (" ");
                              Put_Value (Output, G, S);
                           end if;
                        end;
                     end loop;
                  end if;
               end;
            end if;
         end loop;
         Output.Put ("]");
      end Joined;
   begin
      for S in reverse Source_Number loop
         if Objects.Kind (Layers (S)) = Objects.Dictionary_Object then
            First := S;
            Count := Count + 1;
         end if;
      end loop;
      if Count = 0 then
         return;
      elsif Count = 1 then
         Output.Put ("/OCProperties ");
         Put_Value (Output, Layers (First), First);
         return;
      end if;
      Output.Put ("/OCProperties<</OCGs");
      Joined ("OCGs", False);
      Output.Put ("/D<<");
      for I in 1 .. Objects.Length (Default_Of (First)) loop
         if Objects.Key_At (Default_Of (First), I) not in "ON" | "OFF" | "Order" | "RBGroups" | "Locked" then
            Output.Put_Name (Objects.Key_At (Default_Of (First), I));
            Output.Put (" ");
            Put_Value (Output, Objects.Value_At (Default_Of (First), I), First);
         end if;
      end loop;
      Output.Put ("/ON");
      Joined ("ON", True, Extra => True);
      Output.Put ("/OFF");
      Joined ("OFF", True, Extra => True);
      --  A source without an order shows all its groups, so they are listed in its place.
      Output.Put ("/Order");
      Joined ("Order", True, Groups_Otherwise => True);
      Output.Put ("/RBGroups");
      Joined ("RBGroups", True);
      Output.Put ("/Locked");
      Joined ("Locked", True);
      Output.Put (">>>>");
   end Put_Layers;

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
      Put_Layers (Output);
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
   --  Whether a stamp keeps the rules of Page_Stamp.
   function Good_Stamp (S : Page_Stamp) return Boolean is
      use Ada.Strings.Wide_Wide_Unbounded;
      Lossy : Boolean;
   begin
      if Length (S.Text) > Max_Stamp_Text
        or else not (S.Size'Valid and then S.Gray'Valid and then S.Opacity'Valid)
        or else not (S.Size in Min_Stamp_Size .. Max_Stamp_Size or else (S.Place = Across and then S.Size = 0.0))
        or else S.Gray not in 0.0 .. 1.0 or else S.Opacity not in 0.0 .. 1.0
      then
         return False;
      elsif Embedded then
         --  The font decides which characters it draws.
         return True;
      end if;
      declare
         Text : constant String := Internal.Field_Text.Win_Ansi (To_Wide_Wide_String (S.Text), Lossy) with Unreferenced;
      begin
         return not Lossy;
      end;
   end Good_Stamp;

   --  Whether a picture keeps the rules of Page_Picture, but for decoding.
   function Good_Picture (P : Page_Picture) return Boolean is
     (Ada.Strings.Unbounded.Length (P.Data) in 1 .. Max_Picture_Bytes
      and then P.Page <= Natural (Choices.Length)
      and then P.X'Valid and then P.Y'Valid and then P.Width'Valid and then P.Height'Valid and then P.Opacity'Valid
      and then P.X in -Max_Picture_Point .. Max_Picture_Point and then P.Y in -Max_Picture_Point .. Max_Picture_Point
      and then P.Width in Long_Float'Model_Small .. 2.0 * Max_Picture_Point
      and then P.Height in Long_Float'Model_Small .. 2.0 * Max_Picture_Point
      and then P.Opacity in 0.0 .. 1.0);

   function Bad_Arguments return Boolean is
     ((for some C of Choices => C.Cropped and then not C.Blank and then not Good_Crop (C.Crop))
      or else (for some C of Choices => C.Blank and then not (C.Size.X in Min_Blank .. Max_Blank
                                                               and then C.Size.Y in Min_Blank .. Max_Blank))
      or else (Replace_Outline and then not Good_Outline (Outline, Natural (Choices.Length)))
      or else Natural (Stamp.Stamps.Length) > Max_Stamps
      or else (for some S of Stamp.Stamps => not Good_Stamp (S))
      or else Natural (Stamp.Pictures.Length) > Max_Stamp_Pictures
      or else (for some P of Stamp.Pictures => not Good_Picture (P)));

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

   --  The frame of each choice and the positions of each source's chosen pages (D61).
   procedure Frame_Pages is
      Page : Pdflib.Pages.Page_Descriptor;
   begin
      for K in Choices.First_Index .. Choices.Last_Index loop
         exit when Result /= Success;
         declare
            C : constant Page_Choice := Choices (K);
         begin
            if C.Blank then
               Frames.Append (Page_Frame'(Box => ((0.0, 0.0), C.Size), Rotation => 0, Unit => 1.0));
            else
               Places (C.Source).Insert (C.Page, K);
               Pdflib.Pages.Get ((if C.Source = 1 then First else Second), C.Page, Page, Result);
               if Result = Success then
                  declare
                     Media : constant Geometry.Rectangle := Page.Boxes (Pdflib.Pages.Media_Box);
                     Box : Geometry.Rectangle := (if C.Cropped then C.Crop else Page.Boxes (Pdflib.Pages.Crop_Box));
                  begin
                     Box := ((Long_Float'Max (Box.Lower_Left.X, Media.Lower_Left.X),
                              Long_Float'Max (Box.Lower_Left.Y, Media.Lower_Left.Y)),
                             (Long_Float'Min (Box.Upper_Right.X, Media.Upper_Right.X),
                              Long_Float'Min (Box.Upper_Right.Y, Media.Upper_Right.Y)));
                     if Box.Upper_Right.X <= Box.Lower_Left.X or else Box.Upper_Right.Y <= Box.Lower_Left.Y then
                        Box := Media;
                     end if;
                     Frames.Append (Page_Frame'(Box => Box, Rotation => (Page.Rotation + 90 * Natural (C.Turn)) mod 360,
                                                 Unit => Page.User_Unit));
                  end;
               end if;
            end if;
         end;
      end loop;
   end Frame_Pages;

   function Reference (Number : Objects.Object_Number) return String is
     (Decimal_Image (Long_Long_Integer (Number)) & " 0 R");

   --  Writes the stamping's font as a Type 0 font numbered Font_Number, its descendant, descriptor,
   --  program and ToUnicode map after Head_Number.
   procedure Put_Stamp_Font (Output : in out Writer.Output; Number : Objects.Object_Number) is separate;

   --  The name a page's stamp has among its /XObject resources: one they do not use.
   function Stamp_Name (XObjects : Objects.Object) return String is
   begin
      for N in 0 .. 999 loop
         declare
            Name : constant String := "PdflibStamp" & (if N = 0 then "" else Decimal_Image (N));
         begin
            if Objects.Kind (XObjects) /= Objects.Dictionary_Object or else not Objects.Has_Key (XObjects, Name) then
               return Name;
            end if;
         end;
      end loop;
      return "PdflibStampX";
   end Stamp_Name;

   --  A stamped page's /Resources: Resources with its /XObject, and the stamp Form among them.
   procedure Put_Resources
     (Output : in out Writer.Output; Resources, XObjects : Objects.Object; Form : Objects.Object_Number;
      Source : Source_Number)
   is
   begin
      Output.Put ("/Resources<<");
      if Objects.Kind (Resources) = Objects.Dictionary_Object then
         for I in 1 .. Objects.Length (Resources) loop
            if Objects.Key_At (Resources, I) /= "XObject" then
               Output.Put_Name (Objects.Key_At (Resources, I));
               Output.Put (" ");
               Put_Value (Output, Objects.Value_At (Resources, I), Source);
            end if;
         end loop;
      end if;
      Output.Put ("/XObject<<");
      if Objects.Kind (XObjects) = Objects.Dictionary_Object then
         for I in 1 .. Objects.Length (XObjects) loop
            Output.Put_Name (Objects.Key_At (XObjects, I));
            Output.Put (" ");
            Put_Value (Output, Objects.Value_At (XObjects, I), Source);
         end loop;
      end if;
      Output.Put_Name (Stamp_Name (XObjects));
      Output.Put (" " & Reference (Form) & ">>>>");
   end Put_Resources;

   --  Numbers the stamps' font and the stream that saves the graphics state, when not yet numbered.
   --  @return Whether they were numbered now, and are to be written next.
   function Number_Shared return Boolean is
   begin
      if Font_Number > 0 then
         return False;
      end if;
      Font_Number := Next;
      Head_Number := Next + 1;
      Next := Next + 2 + Objects.Object_Number ((if Embedded then Font_Objects else 0) + Picture_Objects);
      return True;
   end Number_Shared;

   --  Picture K's image, numbered Picture_Number (K), then its soft mask or a null object in the number after.
   procedure Put_Picture (Op : not null access Internal.Budgets.Operation; K : Positive) is
      use type Internal.Byte_Array_Access;
      P : Prepared_Picture renames Prepared (K);
      procedure Fill_Image (Output : in out Writer.Output) is
      begin
         Output.Put (Decimal_Image (Long_Long_Integer (Picture_Number (K))) & " 0 obj" & ASCII.LF
                     & "<</Type/XObject/Subtype/Image/Width " & Decimal_Image (P.Width) & "/Height "
                     & Decimal_Image (P.Height) & "/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/FlateDecode"
                     & (if P.Alpha = null then "" else "/SMask " & Reference (Picture_Number (K) + 1)));
         Output.Put_Stream_Data (P.Colour.all);
         Output.Put (ASCII.LF & "endobj" & ASCII.LF);
      end Fill_Image;
      procedure Fill_Mask (Output : in out Writer.Output) is
      begin
         Output.Put (Decimal_Image (Long_Long_Integer (Picture_Number (K) + 1)) & " 0 obj" & ASCII.LF);
         if P.Alpha = null then
            Output.Put ("null");
         else
            Output.Put ("<</Type/XObject/Subtype/Image/Width " & Decimal_Image (P.Width) & "/Height "
                        & Decimal_Image (P.Height) & "/ColorSpace/DeviceGray/BitsPerComponent 8/Filter/FlateDecode");
            Output.Put_Stream_Data (P.Alpha.all);
         end if;
         Output.Put (ASCII.LF & "endobj" & ASCII.LF);
      end Fill_Mask;
   begin
      Offsets.Append (Written);
      Put_Object (Op, Fill_Image'Access);
      if Result = Success then
         Offsets.Append (Written);
         Put_Object (Op, Fill_Mask'Access);
      end if;
   end Put_Picture;

   procedure Put_Shared (Op : not null access Internal.Budgets.Operation) is
      procedure Fill_Font (Output : in out Writer.Output) is
      begin
         if Embedded then
            Put_Stamp_Font (Output, Font_Number);
            return;
         end if;
         Output.Put (Decimal_Image (Long_Long_Integer (Font_Number)) & " 0 obj" & ASCII.LF
                     & "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>" & ASCII.LF
                     & "endobj" & ASCII.LF);
      end Fill_Font;
      procedure Fill_Head (Output : in out Writer.Output) is
      begin
         Output.Put (Decimal_Image (Long_Long_Integer (Head_Number)) & " 0 obj" & ASCII.LF & "<<");
         Output.Put_Stream_Data ("q" & ASCII.LF);
         Output.Put (ASCII.LF & "endobj" & ASCII.LF);
      end Fill_Head;
   begin
      Offsets.Append (Written);
      Put_Object (Op, Fill_Font'Access);
      if Result = Success then
         Offsets.Append (Written);
         Put_Object (Op, Fill_Head'Access);
      end if;
      for K in 1 .. (if Embedded then Font_Objects else 0) loop
         exit when Result /= Success;
         declare
            procedure Fill_Part (Output : in out Writer.Output) is
            begin
               Put_Stamp_Font (Output, Head_Number + Objects.Object_Number (K));
            end Fill_Part;
         begin
            Offsets.Append (Written);
            Put_Object (Op, Fill_Part'Access);
         end;
      end loop;
      for K in Prepared'Range loop
         exit when Result /= Success;
         Put_Picture (Op, K);
      end loop;
   end Put_Shared;

   --  The stamp of the page at Choice as a form numbered Form, then the stream Tail that ends the
   --  page's content and draws it, upright as the page is shown.
   procedure Put_Stamp
     (Op : not null access Internal.Budgets.Operation; Choice : Positive; Form, Tail : Objects.Object_Number;
      XObjects : Objects.Object)
   is
      F : constant Page_Frame := Frames (Choice);
      X0 : constant Long_Float := F.Box.Lower_Left.X;
      Y0 : constant Long_Float := F.Box.Lower_Left.Y;
      X1 : constant Long_Float := F.Box.Upper_Right.X;
      Y1 : constant Long_Float := F.Box.Upper_Right.Y;
      Upright : constant Boolean := F.Rotation in 0 | 180;
      Width : constant Long_Float := (if Upright then X1 - X0 else Y1 - Y0);
      Height : constant Long_Float := (if Upright then Y1 - Y0 else X1 - X0);
      procedure Fill_Form (Output : in out Writer.Output) is
         Faded : Boolean := False;
      begin
         Output.Put (Decimal_Image (Long_Long_Integer (Form)) & " 0 obj" & ASCII.LF
                     & "<</Type/XObject/Subtype/Form/BBox[0 0 ");
         Output.Put_Real (Width);
         Output.Put (" ");
         Output.Put_Real (Height);
         Output.Put ("]/Resources<</Font<</Helv " & Reference (Font_Number) & ">>");
         for K in Stamp.Stamps.First_Index .. Stamp.Stamps.Last_Index loop
            if Stamp.Stamps (K).Opacity < 1.0 then
               Output.Put ((if Faded then "" else "/ExtGState<<") & "/G" & Decimal_Image (K) & "<</ca ");
               Output.Put_Real (Stamp.Stamps (K).Opacity);
               Output.Put ("/CA ");
               Output.Put_Real (Stamp.Stamps (K).Opacity);
               Output.Put (">>");
               Faded := True;
            end if;
         end loop;
         for K in Prepared'Range loop
            if On_Page (K, Choice) and then Stamp.Pictures (K).Opacity < 1.0 then
               Output.Put ((if Faded then "" else "/ExtGState<<") & "/Q" & Decimal_Image (K) & "<</ca ");
               Output.Put_Real (Stamp.Pictures (K).Opacity);
               Output.Put (">>");
               Faded := True;
            end if;
         end loop;
         Output.Put (if Faded then ">>" else "");
         if (for some K in Prepared'Range => On_Page (K, Choice)) then
            Output.Put ("/XObject<<");
            for K in Prepared'Range loop
               if On_Page (K, Choice) then
                  Output.Put ("/PdflibPicture" & Decimal_Image (K) & " " & Reference (Picture_Number (K)));
               end if;
            end loop;
            Output.Put (">>");
         end if;
         Output.Put (">>");
         Output.Put_Stream_Data (Stamp_Content (Choice, Width, Height, F.Unit));
         Output.Put (ASCII.LF & "endobj" & ASCII.LF);
      end Fill_Form;
      procedure Fill_Tail (Output : in out Writer.Output) is
         function N (V : Long_Float) return String renames Fixed;
         Matrix : constant String :=
           (case F.Rotation is
               when 90 => "0 1 -1 0 " & N (X1) & " " & N (Y0),
               when 180 => "-1 0 0 -1 " & N (X1) & " " & N (Y1),
               when 270 => "0 -1 1 0 " & N (X0) & " " & N (Y1),
               when others => "1 0 0 1 " & N (X0) & " " & N (Y0));
      begin
         Output.Put (Decimal_Image (Long_Long_Integer (Tail)) & " 0 obj" & ASCII.LF & "<<");
         Output.Put_Stream_Data (ASCII.LF & "Q q " & Matrix & " cm /" & Stamp_Name (XObjects) & " Do Q" & ASCII.LF);
         Output.Put (ASCII.LF & "endobj" & ASCII.LF);
      end Fill_Tail;
   begin
      Offsets.Append (Written);
      Put_Object (Op, Fill_Form'Access);
      if Result = Success then
         Offsets.Append (Written);
         Put_Object (Op, Fill_Tail'Access);
      end if;
   end Put_Stamp;

   --  A new empty page of Size at Choice, numbered Next, under the new page tree (D59), and its stamp.
   procedure Put_Blank (Size : Geometry.Point; Choice : Positive) is
      Form, Tail : Objects.Object_Number := 0;
      procedure Fill (Output : in out Writer.Output) is
      begin
         Output.Put_Integer (Long_Long_Integer (Next));
         Output.Put (" 0 obj" & ASCII.LF & "<</Type/Page/Parent 2 0 R");
         if Stamping_On then
            Put_Resources (Output, Objects.Null_Value, Objects.Null_Value, Form, 1);
            Output.Put ("/Contents[" & Reference (Head_Number) & " " & Reference (Tail) & "]");
         else
            Output.Put ("/Resources<<>>");
         end if;
         Output.Put ("/MediaBox[0 0 ");
         Output.Put_Real (Size.X);
         Output.Put (" ");
         Output.Put_Real (Size.Y);
         Output.Put ("]>>" & ASCII.LF & "endobj" & ASCII.LF);
      end Fill;
   begin
      if Natural (Next) + 4 + Font_Objects + Picture_Objects >= Objects.Max_Object_Number then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      if Stamping_On and then Number_Shared then
         Put_Shared (Spare'Unchecked_Access);
         if Result /= Success then
            return;
         end if;
      end if;
      if Stamping_On then
         Form := Next + 1;
         Tail := Next + 2;
      end if;
      Kids.Append (Byte_Count (Next));
      Offsets.Append (Written);
      Put_Object (Spare'Unchecked_Access, Fill'Access);
      Next := Next + 1;
      if Result = Success and then Stamping_On then
         Put_Stamp (Spare'Unchecked_Access, Choice, Form, Tail, Objects.Null_Value);
         Next := Next + 2;
      end if;
   end Put_Blank;

   --  Copies the objects of one source.
   procedure Copy_Source (Source : Source_Number) is separate;

   --  The page tree, the catalog and the cross-reference table after the copied objects.
   procedure Finish is
      Catalog_Offset, Root_Offset : Byte_Count := 0;
   begin
      Internal.Document_State.Begin_Query (States (Choices.First_Element.Source), Spare, Cancel, Result);
      for K in Choices.First_Index .. Choices.Last_Index loop
         exit when Result /= Success;
         declare
            C : constant Page_Choice := Choices (K);
         begin
            if C.Blank then
               Put_Blank (C.Size, K);
            else
               Kids.Append (Byte_Count (Numbers (C.Source).Element
                 (Page_Tree.Element (States (C.Source).Pages, C.Page).Ref.Number)));
            end if;
         end;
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
   if Result = Success and then Embedded then
      Load_Stamp_Font;
   end if;
   if Result = Success and then not Stamp.Pictures.Is_Empty then
      Load_Pictures;
   end if;
   if Result = Success and then Stamping_On then
      Frame_Pages;
   end if;
   if Result /= Success then
      Free_Pictures;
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
            Free_Pictures;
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
   Free_Pictures;
end Write;
