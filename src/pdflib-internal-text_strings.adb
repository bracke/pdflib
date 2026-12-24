with Interfaces;

package body Pdflib.Internal.Text_Strings is

   use type Interfaces.Unsigned_8;

   use Ada.Strings.Wide_Wide_Unbounded;

   function WWC (Code : Natural) return Wide_Wide_Character is (Wide_Wide_Character'Val (Code));

   --  Scalars of the codes 16#18# .. 16#1F# (ISO 32000-1 Annex D, Table D.2).
   type Low_Scalar_Table is array (Byte range 16#18# .. 16#1F#) of Natural;
   Low_Scalars : constant Low_Scalar_Table :=
     [16#02D8#, 16#02C7#, 16#02C6#, 16#02D9#, 16#02DD#, 16#02DB#, 16#02DA#, 16#02DC#];

   --  Scalars of the codes 16#80# .. 16#A0# (Table D.2); 16#9F# is undefined and never looked up.
   type High_Scalar_Table is array (Byte range 16#80# .. 16#A0#) of Natural;
   High_Scalars : constant High_Scalar_Table :=
     [16#2022#, 16#2020#, 16#2021#, 16#2026#, 16#2014#, 16#2013#, 16#0192#, 16#2044#,
      16#2039#, 16#203A#, 16#2212#, 16#2030#, 16#201E#, 16#201C#, 16#201D#, 16#2018#,
      16#2019#, 16#201A#, 16#2122#, 16#FB01#, 16#FB02#, 16#0141#, 16#0152#, 16#0160#,
      16#0178#, 16#017D#, 16#0131#, 16#0142#, 16#0153#, 16#0161#, 16#017E#, 16#FFFD#,
      16#20AC#];

   --  ISO 32000-1 Annex D, Table D.2: codes whose scalar differs from Latin-1.
   function PDF_Doc_Scalar (Code : Byte) return Wide_Wide_Character is
   begin
      case Code is
         when 16#09# | 16#0A# | 16#0D# | 16#20# .. 16#7E# | 16#A1# .. 16#AC# | 16#AE# .. 16#FF# =>
            return WWC (Natural (Code));
         when 16#18# .. 16#1F# => return WWC (Low_Scalars (Code));
         when 16#80# .. 16#9E# | 16#A0# => return WWC (High_Scalars (Code));
         when 16#00# .. 16#08# | 16#0B# | 16#0C# | 16#0E# .. 16#17# | 16#7F# | 16#9F# | 16#AD# =>
            return Replacement;
      end case;
   end PDF_Doc_Scalar;

   --  The length and value bits of a UTF-8 sequence starting with Lead: Extra continuation bytes, the
   --  lead's value bits in Code, the Lowest scalar the sequence may encode; Ok is False for an invalid lead.
   procedure Classify_UTF_8_Lead
     (Lead   : Natural;
      Extra  : out Natural;
      Code   : out Natural;
      Lowest : out Natural;
      Ok     : out Boolean) is
   begin
      Ok := True;
      case Lead is
         when 16#00# .. 16#7F# => Extra := 0; Code := Lead; Lowest := 0;
         when 16#C2# .. 16#DF# => Extra := 1; Code := Lead mod 32; Lowest := 16#80#;
         when 16#E0# .. 16#EF# => Extra := 2; Code := Lead mod 16; Lowest := 16#800#;
         when 16#F0# .. 16#F4# => Extra := 3; Code := Lead mod 8; Lowest := 16#10000#;
         when others => Extra := 0; Code := 0; Lowest := 0; Ok := False;
      end case;
   end Classify_UTF_8_Lead;

   procedure Decode
     (Bytes    : Byte_Array;
      Text     : out Unbounded_Wide_Wide_String;
      Encoding : out Text_Encoding;
      Valid    : out Boolean)
   is
      procedure Put (Code : Natural) is
      begin
         Append (Text, WWC (Code));
      end Put;

      procedure Bad is
      begin
         Append (Text, Replacement);
         Valid := False;
      end Bad;

      --  Decodes the UTF-16BE units after the byte order mark.
      procedure Decode_UTF_16 is
         Pos       : Natural := Bytes'First + 2;
         In_Escape : Boolean := False;

         function Unit (At_Index : Positive) return Natural is
           (Natural (Bytes (At_Index)) * 256 + Natural (Bytes (At_Index + 1)));
      begin
         while Pos + 1 <= Bytes'Last loop
            declare
               U : constant Natural := Unit (Pos);
            begin
               Pos := Pos + 2;
               if U = 16#1B# then
                  In_Escape := not In_Escape;   --  language tag delimiter
               elsif In_Escape then
                  null;
               elsif U in 16#D800# .. 16#DBFF# then
                  if Pos + 1 <= Bytes'Last and then Unit (Pos) in 16#DC00# .. 16#DFFF# then
                     Put (16#10000# + (U - 16#D800#) * 1024 + (Unit (Pos) - 16#DC00#));
                     Pos := Pos + 2;
                  else
                     Bad;
                  end if;
               elsif U in 16#DC00# .. 16#DFFF# then
                  Bad;
               else
                  Put (U);
               end if;
            end;
         end loop;
         if Pos <= Bytes'Last or else In_Escape then
            Bad;   --  odd trailing byte or unterminated language escape
         end if;
      end Decode_UTF_16;

      --  Decodes the UTF-8 bytes after the byte order mark.
      procedure Decode_UTF_8 is
         Pos       : Natural := Bytes'First + 3;
         In_Escape : Boolean := False;   --  inside a language escape (ISO 32000-2 7.9.2.2.2)
      begin
         while Pos <= Bytes'Last loop
            declare
               Extra  : Natural;
               Code   : Natural;
               Lowest : Natural;
               Ok     : Boolean;
            begin
               Classify_UTF_8_Lead (Natural (Bytes (Pos)), Extra, Code, Lowest, Ok);
               Pos := Pos + 1;
               for K in 1 .. Extra loop
                  if Pos > Bytes'Last or else Natural (Bytes (Pos)) / 64 /= 2 then
                     Ok := False;
                     exit;
                  end if;
                  Code := Code * 64 + Natural (Bytes (Pos)) mod 64;
                  Pos := Pos + 1;
               end loop;
               if not (Ok and then Code >= Lowest and then Code <= 16#10FFFF#
                       and then Code not in 16#D800# .. 16#DFFF#)
               then
                  Bad;
               elsif Code = 16#1B# then
                  In_Escape := not In_Escape;   --  language tag delimiter
               elsif not In_Escape then
                  Put (Code);
               end if;
            end;
         end loop;
         if In_Escape then
            Bad;   --  unterminated language escape
         end if;
      end Decode_UTF_8;
   begin
      Text := Null_Unbounded_Wide_Wide_String;
      Valid := True;
      if Bytes'Length >= 2 and then Bytes (Bytes'First) = 16#FE# and then Bytes (Bytes'First + 1) = 16#FF# then
         Encoding := UTF_16BE;
         Decode_UTF_16;
      elsif Bytes'Length >= 3 and then Bytes (Bytes'First) = 16#EF# and then Bytes (Bytes'First + 1) = 16#BB#
        and then Bytes (Bytes'First + 2) = 16#BF#
      then
         Encoding := UTF_8;
         Decode_UTF_8;
      else
         Encoding := PDF_Doc;
         for B of Bytes loop
            declare
               Scalar : constant Wide_Wide_Character := PDF_Doc_Scalar (B);
            begin
               if Scalar = Replacement then
                  Valid := False;
               end if;
               Append (Text, Scalar);
            end;
         end loop;
      end if;
   end Decode;

end Pdflib.Internal.Text_Strings;
