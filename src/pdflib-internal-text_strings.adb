with Interfaces;

package body Pdflib.Internal.Text_Strings is

   use type Interfaces.Unsigned_8;

   use Ada.Strings.Wide_Wide_Unbounded;

   function WWC (Code : Natural) return Wide_Wide_Character is (Wide_Wide_Character'Val (Code));

   --  ISO 32000-1 Annex D, Table D.2: codes whose scalar differs from Latin-1.
   function PDF_Doc_Scalar (Code : Byte) return Wide_Wide_Character is
   begin
      case Code is
         when 16#09# | 16#0A# | 16#0D# => return WWC (Natural (Code));
         when 16#00# .. 16#08# | 16#0B# | 16#0C# | 16#0E# .. 16#17# => return Replacement;
         when 16#18# => return WWC (16#02D8#);
         when 16#19# => return WWC (16#02C7#);
         when 16#1A# => return WWC (16#02C6#);
         when 16#1B# => return WWC (16#02D9#);
         when 16#1C# => return WWC (16#02DD#);
         when 16#1D# => return WWC (16#02DB#);
         when 16#1E# => return WWC (16#02DA#);
         when 16#1F# => return WWC (16#02DC#);
         when 16#20# .. 16#7E# => return WWC (Natural (Code));
         when 16#7F# => return Replacement;
         when 16#80# => return WWC (16#2022#);
         when 16#81# => return WWC (16#2020#);
         when 16#82# => return WWC (16#2021#);
         when 16#83# => return WWC (16#2026#);
         when 16#84# => return WWC (16#2014#);
         when 16#85# => return WWC (16#2013#);
         when 16#86# => return WWC (16#0192#);
         when 16#87# => return WWC (16#2044#);
         when 16#88# => return WWC (16#2039#);
         when 16#89# => return WWC (16#203A#);
         when 16#8A# => return WWC (16#2212#);
         when 16#8B# => return WWC (16#2030#);
         when 16#8C# => return WWC (16#201E#);
         when 16#8D# => return WWC (16#201C#);
         when 16#8E# => return WWC (16#201D#);
         when 16#8F# => return WWC (16#2018#);
         when 16#90# => return WWC (16#2019#);
         when 16#91# => return WWC (16#201A#);
         when 16#92# => return WWC (16#2122#);
         when 16#93# => return WWC (16#FB01#);
         when 16#94# => return WWC (16#FB02#);
         when 16#95# => return WWC (16#0141#);
         when 16#96# => return WWC (16#0152#);
         when 16#97# => return WWC (16#0160#);
         when 16#98# => return WWC (16#0178#);
         when 16#99# => return WWC (16#017D#);
         when 16#9A# => return WWC (16#0131#);
         when 16#9B# => return WWC (16#0142#);
         when 16#9C# => return WWC (16#0153#);
         when 16#9D# => return WWC (16#0161#);
         when 16#9E# => return WWC (16#017E#);
         when 16#9F# => return Replacement;
         when 16#A0# => return WWC (16#20AC#);
         when 16#AD# => return Replacement;
         when 16#A1# .. 16#AC# | 16#AE# .. 16#FF# => return WWC (Natural (Code));
      end case;
   end PDF_Doc_Scalar;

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
   begin
      Text := Null_Unbounded_Wide_Wide_String;
      Valid := True;
      if Bytes'Length >= 2 and then Bytes (Bytes'First) = 16#FE# and then Bytes (Bytes'First + 1) = 16#FF# then
         Encoding := UTF_16BE;
         declare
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
         end;
      elsif Bytes'Length >= 3 and then Bytes (Bytes'First) = 16#EF# and then Bytes (Bytes'First + 1) = 16#BB#
        and then Bytes (Bytes'First + 2) = 16#BF#
      then
         Encoding := UTF_8;
         declare
            Pos       : Natural := Bytes'First + 3;
            In_Escape : Boolean := False;   --  inside a language escape (ISO 32000-2 7.9.2.2.2)
         begin
            while Pos <= Bytes'Last loop
               declare
                  Lead   : constant Natural := Natural (Bytes (Pos));
                  Extra  : Natural;
                  Code   : Natural;
                  Lowest : Natural;
                  Ok     : Boolean := True;
               begin
                  case Lead is
                     when 16#00# .. 16#7F# => Extra := 0; Code := Lead; Lowest := 0;
                     when 16#C2# .. 16#DF# => Extra := 1; Code := Lead mod 32; Lowest := 16#80#;
                     when 16#E0# .. 16#EF# => Extra := 2; Code := Lead mod 16; Lowest := 16#800#;
                     when 16#F0# .. 16#F4# => Extra := 3; Code := Lead mod 8; Lowest := 16#10000#;
                     when others => Extra := 0; Code := 0; Lowest := 0; Ok := False;
                  end case;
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
         end;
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
