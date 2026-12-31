with Ada.Calendar.Formatting;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Strings.Fixed;
with Ada.Strings.Wide_Wide_Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Drawings;
with Pdflib.Internal.Field_Text;
with Pdflib.Internal.Object_Writer;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Signing;
with Pdflib.Internal.Sources;
with Pdflib.Diagnostics;
with Pdflib.Forms;
with Pdflib.Metadata;
with Pdflib.Pages;

package body Pdflib.Annotation_Copies is

   use Ada.Strings.Unbounded;
   use type Internal.Objects.Object_Kind;
   use type Internal.Objects.Object_Number;
   use type Optional_Content.Layer_Id;
   use type Byte;

   package Objects renames Internal.Objects;
   package Writer renames Internal.Object_Writer;

   --  The update is held in memory before anything is emitted.
   Update_Ceiling : constant := 64 * 1_048_576;
   Chunk_Bytes : constant := 65_536;

   --  Where each written object starts, by number. A repaired document's update also lists the
   --  source's objects as the repair found them, members of object streams and object 0 among them (D52).
   type Row_Kind is (Free_Row, Offset_Row, Member_Row);
   type Placed is record
      Generation : Objects.Generation_Number := 0;
      Offset     : Byte_Count := 0;
      Kind       : Row_Kind := Offset_Row;
      Stream     : Objects.Object_Number := 0;
      Member     : Natural := 0;
   end record;
   package Offset_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Placed);
   --  The numbers of the annotations added to each page, by page.
   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");
   package Number_Vectors is new Ada.Containers.Vectors (Positive, Objects.Object_Number);
   package Page_Maps is new Ada.Containers.Ordered_Maps (Positive, Number_Vectors.Vector, "=" => Number_Vectors."=");

   function Finite (P : Geometry.Point) return Boolean is (Geometry.Is_Finite (P.X) and then Geometry.Is_Finite (P.Y));

   --  UTF-8 Text as a PDF text string: UTF-16BE with a byte order mark; Valid is False for invalid UTF-8.
   function Text_String (Text : String; Valid : out Boolean) return Byte_Array is
      Decoded : Wide_Wide_String (1 .. Text'Length);
      Last : Natural := 0;
   begin
      Valid := True;
      begin
         declare
            Value : constant Wide_Wide_String := Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Text);
         begin
            Last := Value'Length;
            Decoded (1 .. Last) := Value;
         end;
      exception
         when Ada.Strings.UTF_Encoding.Encoding_Error =>
            Valid := False;
            return [1 .. 0 => 0];
      end;
      declare
         Result : Byte_Array (1 .. 2 + 4 * Last);
         Size : Natural := 2;
         procedure Unit (Value : Natural) is
         begin
            Result (Size + 1) := Byte (Value / 256);
            Result (Size + 2) := Byte (Value mod 256);
            Size := Size + 2;
         end Unit;
      begin
         Result (1 .. 2) := [16#FE#, 16#FF#];
         for C of Decoded (1 .. Last) loop
            declare
               Code : constant Natural := Wide_Wide_Character'Pos (C);
            begin
               if Code > 16#FFFF# then
                  Unit (16#D800# + (Code - 16#1_0000#) / 1024);
                  Unit (16#DC00# + (Code - 16#1_0000#) mod 1024);
               else
                  Unit (Code);
               end if;
            end;
         end loop;
         return Result (1 .. Size);
      end;
   end Text_String;

   function Valid_Text (Text : Unbounded_String) return Boolean is
      Valid : Boolean := Length (Text) <= Max_Text_Bytes;
   begin
      if Valid and then Length (Text) > 0 then
         declare
            Unused : constant Byte_Array := Text_String (To_String (Text), Valid);
         begin
            null;
         end;
      end if;
      return Valid;
   end Valid_Text;

   --  Ends at least a point apart one way and at most 14 400 points apart both ways.
   function Valid_Span (A, B : Geometry.Point) return Boolean is
     (abs (A.X - B.X) <= 14_400.0 and then abs (A.Y - B.Y) <= 14_400.0
      and then abs (A.X - B.X) + abs (A.Y - B.Y) >= 1.0);

   function Valid_Box (Box : Geometry.Rectangle) return Boolean is
     (Finite (Box.Lower_Left) and then Finite (Box.Upper_Right)
      and then Geometry.Width (Box) in 1.0 .. 14_400.0 and then Geometry.Height (Box) in 1.0 .. 14_400.0);

   function Point_Count (Item : Markup) return Natural is
      Total : Natural := 0;
   begin
      for S of Item.Strokes loop
         Total := Total + Natural'Min (Natural (S.Length), Max_Points + 1);
         exit when Total > Max_Points;
      end loop;
      return Total;
   end Point_Count;

   function Valid_Ink (Item : Markup) return Boolean is
     (Natural (Item.Strokes.Length) in 1 .. Max_Strokes and then Point_Count (Item) <= Max_Points
      and then (for all S of Item.Strokes => Natural (S.Length) >= 2 and then (for all P of S => Finite (P))));

   function Valid_Shape (Item : Markup) return Boolean is
     (case Item.Kind is
         when Highlight => Natural (Item.Quads.Length) in 1 .. Max_Quads
                             and then (for all Q of Item.Quads => (for all P of Q => Finite (P))),
         when Note => Finite (Item.Anchor),
         when Ink => Valid_Ink (Item) and then Item.Line_Width in Line_Widths,
         when Square | Circle => Valid_Box (Item.Box) and then Item.Line_Width in Line_Widths,
         when Free_Text => Valid_Box (Item.Box) and then Item.Font_Size in Font_Sizes,
         when Line => Finite (Item.Anchor) and then Finite (Item.Line_End) and then Item.Line_Width in Line_Widths
                        and then Valid_Span (Item.Anchor, Item.Line_End),
         when Polygon => Valid_Ink (Item) and then Natural (Item.Strokes.Length) = 1
                           and then Natural (Item.Strokes (1).Length) >= 3 and then Item.Line_Width in Line_Widths,
         when Stamp => Valid_Box (Item.Box) and then Item.Line_Width in Line_Widths
                         and then Ada.Strings.Unbounded.Length (Item.Contents) > 0);

   function Valid_Markup (Item : Markup; Pages_In_Document : Natural) return Boolean is
     (Item.Page <= Pages_In_Document and then Valid_Shape (Item) and then (Item.Kind = Ink or else not Item.Marker)
      and then Valid_Text (Item.Contents) and then Valid_Text (Item.Name)
      and then (Ada.Strings.Unbounded.Length (Item.Stamp_Name) = 0
                or else (Item.Kind = Stamp
                         and then Internal.Drawings.Standard_Name (Ada.Strings.Unbounded.To_String (Item.Stamp_Name))
                                    /= ""))
      and then ((for all C of Item.Modified => C = ' ') or else (for all C of Item.Modified => C in '0' .. '9')));

   function Is_Valid (Item : Markup; Page_Count : Natural) return Boolean is (Valid_Markup (Item, Page_Count));

   --  The offset after the last "startxref" in the final kilobyte of Source.
   procedure Last_Start
     (Source : not null access Internal.Sources.Source; Offset : out Byte_Count; Result : out Status)
   is
      Tail_Length : constant Natural := Natural (Byte_Count'Min (1024, Source.Length));
      Tail : Byte_Array (1 .. Tail_Length);
      Keyword : constant String := "startxref";
      At_Key : Natural := 0;
   begin
      Offset := 0;
      Source.Read_At (Source.Length - Byte_Count (Tail_Length), Tail, Result);
      if Result /= Success then
         return;
      end if;
      for I in reverse 1 .. Tail_Length - Keyword'Length + 1 loop
         if (for all J in Keyword'Range => Tail (I + J - 1) = Character'Pos (Keyword (J))) then
            At_Key := I + Keyword'Length;
            exit;
         end if;
      end loop;
      Result := Invalid_Document;
      if At_Key = 0 then
         return;
      end if;
      while At_Key <= Tail_Length and then Tail (At_Key) in 9 | 10 | 12 | 13 | 32 loop
         At_Key := At_Key + 1;
      end loop;
      while At_Key <= Tail_Length and then Tail (At_Key) in Character'Pos ('0') .. Character'Pos ('9') loop
         if Offset > Source.Length then
            return;
         end if;
         Offset := Offset * 10 + Byte_Count (Tail (At_Key) - Character'Pos ('0'));
         At_Key := At_Key + 1;
         Result := Success;
      end loop;
      if Offset >= Source.Length then
         Result := Invalid_Document;
      end if;
   end Last_Start;

   procedure Write
     (Doc    : Documents.Document;
      Items  : Markup_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null)
   is
   begin
      Write (Doc, Items, Fill_Vectors.Empty_Vector, Emit, Result, Cancel);
   end Write;

   procedure Write
     (Doc    : Documents.Document;
      Items  : Markup_Vectors.Vector;
      Fills  : Fill_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null)
   is
   begin
      Write (Doc, Items, Fills, Edit_Vectors.Empty_Vector, Emit, Result, Cancel, No_Font);
   end Write;

   --  The Write of every overload; Signed tells whether Signing is wanted.
   procedure Write
     (Doc     : Documents.Document;
      Items   : Markup_Vectors.Vector;
      Fills   : Fill_Vectors.Vector;
      Edits   : Edit_Vectors.Vector;
      Signing : Signature_Request;
      Signed  : Boolean;
      Emit    : not null access procedure (Data : Byte_Array);
      Result  : out Status;
      Cancel  : Cancellation.Token_Access;
      Font    : Appearance_Font;
      Layers  : Optional_Content.Layer_Choices)
   is separate;

   procedure Write
     (Doc    : Documents.Document;
      Items  : Markup_Vectors.Vector;
      Fills  : Fill_Vectors.Vector;
      Edits  : Edit_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Font   : Appearance_Font := No_Font;
      Layers : Optional_Content.Layer_Choices := Optional_Content.No_Layer_Choices)
   is
   begin
      Write (Doc, Items, Fills, Edits, (others => <>), False, Emit, Result, Cancel, Font, Layers);
   end Write;

   procedure Write
     (Doc     : Documents.Document;
      Items   : Markup_Vectors.Vector;
      Fills   : Fill_Vectors.Vector;
      Edits   : Edit_Vectors.Vector;
      Signing : Signature_Request;
      Emit    : not null access procedure (Data : Byte_Array);
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Font    : Appearance_Font := No_Font)
   is
   begin
      Write (Doc, Items, Fills, Edits, Signing, True, Emit, Result, Cancel, Font, Optional_Content.No_Layer_Choices);
   end Write;

end Pdflib.Annotation_Copies;
