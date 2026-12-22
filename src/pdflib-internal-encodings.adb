with Pdflib.Internal.Standard_Font_Data;

package body Pdflib.Internal.Encodings is

   use type Pdflib.Byte;

   package SFD renames Pdflib.Internal.Standard_Font_Data;

   --  The 95 printable ASCII glyph names of codes 32 .. 126 as Annex D gives
   --  them for WinAnsi and MacRoman (39 quotesingle, 96 grave).
   ASCII_Names : constant String :=
     "space exclam quotedbl numbersign dollar percent ampersand quotesingle parenleft parenright asterisk "
     & "plus comma hyphen period slash zero one two three four five six seven eight nine colon semicolon "
     & "less equal greater question at A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft "
     & "backslash bracketright asciicircum underscore grave a b c d e f g h i j k l m n o p q r s t u v w x "
     & "y z braceleft bar braceright asciitilde";

   --  Codes 127 .. 255 of WinAnsiEncoding (ISO 32000-2 Annex D.2); "." is no
   --  glyph. The unused codes 127, 129, 141, 143, 144 and 157 show the bullet.
   Win_Ansi_High : constant String :=
     "bullet Euro bullet quotesinglbase florin quotedblbase ellipsis dagger daggerdbl circumflex perthousand "
     & "Scaron guilsinglleft OE bullet Zcaron bullet bullet quoteleft quoteright quotedblleft quotedblright "
     & "bullet endash emdash tilde trademark scaron guilsinglright oe bullet zcaron Ydieresis space exclamdown "
     & "cent sterling currency yen brokenbar section dieresis copyright ordfeminine guillemotleft logicalnot "
     & "hyphen registered macron degree plusminus twosuperior threesuperior acute mu paragraph "
     & "periodcentered cedilla onesuperior ordmasculine guillemotright onequarter onehalf threequarters "
     & "questiondown Agrave Aacute Acircumflex Atilde Adieresis Aring AE Ccedilla Egrave Eacute Ecircumflex "
     & "Edieresis Igrave Iacute Icircumflex Idieresis Eth Ntilde Ograve Oacute Ocircumflex Otilde Odieresis "
     & "multiply Oslash Ugrave Uacute Ucircumflex Udieresis Yacute Thorn germandbls agrave aacute acircumflex "
     & "atilde adieresis aring ae ccedilla egrave eacute ecircumflex edieresis igrave iacute icircumflex "
     & "idieresis eth ntilde ograve oacute ocircumflex otilde odieresis divide oslash ugrave uacute "
     & "ucircumflex udieresis yacute thorn ydieresis";

   --  Codes 127 .. 255 of MacRomanEncoding (Annex D.2): Mac OS Roman without
   --  the 15 characters it shares with Symbol.
   Mac_Roman_High : constant String :=
     ". Adieresis Aring Ccedilla Eacute Ntilde Odieresis Udieresis aacute agrave acircumflex adieresis "
     & "atilde aring ccedilla eacute egrave ecircumflex edieresis iacute igrave icircumflex idieresis ntilde "
     & "oacute ograve ocircumflex odieresis otilde uacute ugrave ucircumflex udieresis dagger degree cent "
     & "sterling section bullet paragraph germandbls registered copyright trademark acute dieresis . AE "
     & "Oslash . plusminus . . yen mu . . . . . ordfeminine ordmasculine . ae oslash questiondown exclamdown "
     & "logicalnot . florin . . guillemotleft guillemotright ellipsis space Agrave Atilde Otilde OE oe endash "
     & "emdash quotedblleft quotedblright quoteleft quoteright divide . ydieresis Ydieresis fraction currency "
     & "guilsinglleft guilsinglright fi fl daggerdbl periodcentered quotesinglbase quotedblbase perthousand "
     & "Acircumflex Ecircumflex Aacute Edieresis Egrave Iacute Icircumflex Idieresis Igrave Oacute "
     & "Ocircumflex . Ograve Uacute Ucircumflex Ugrave dotlessi circumflex tilde macron breve dotaccent ring "
     & "cedilla hungarumlaut ogonek caron";

   --  The 15 Mac OS Roman codes MacRomanEncoding leaves out.
   Mac_OS_Extra : constant String :=
     "notequal infinity lessequal greaterequal partialdiff summation product pi integral Omega radical "
     & "approxequal Delta lozenge apple";
   Mac_OS_Extra_Codes : constant array (1 .. 15) of Byte :=
     [173, 176, 178, 179, 182, 183, 184, 185, 186, 189, 195, 197, 198, 215, 240];

   --  MacExpertEncoding, all 256 codes (Annex D.4), transcribed and checked
   --  against an independent copy of the table.
   Mac_Expert_All : constant String :=
     ". . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . space exclamsmall Hungarumlautsmall "
     & "centoldstyle dollaroldstyle dollarsuperior ampersandsmall Acutesmall parenleftsuperior "
     & "parenrightsuperior twodotenleader onedotenleader comma hyphen period fraction zerooldstyle "
     & "oneoldstyle twooldstyle threeoldstyle fouroldstyle fiveoldstyle sixoldstyle sevenoldstyle "
     & "eightoldstyle nineoldstyle colon semicolon . threequartersemdash . questionsmall . . . "
     & ". Ethsmall . . onequarter onehalf threequarters oneeighth threeeighths fiveeighths seveneighths "
     & "onethird twothirds . . . . . . ff fi fl ffi ffl parenleftinferior . parenrightinferior "
     & "Circumflexsmall hypheninferior Gravesmall Asmall Bsmall Csmall Dsmall Esmall Fsmall Gsmall "
     & "Hsmall Ismall Jsmall Ksmall Lsmall Msmall Nsmall Osmall Psmall Qsmall Rsmall Ssmall Tsmall "
     & "Usmall Vsmall Wsmall Xsmall Ysmall Zsmall colonmonetary onefitted rupiah Tildesmall . "
     & ". asuperior centsuperior . . . . Aacutesmall Agravesmall Acircumflexsmall Adieresissmall "
     & "Atildesmall Aringsmall Ccedillasmall Eacutesmall Egravesmall Ecircumflexsmall Edieresissmall "
     & "Iacutesmall Igravesmall Icircumflexsmall Idieresissmall Ntildesmall Oacutesmall Ogravesmall "
     & "Ocircumflexsmall Odieresissmall Otildesmall Uacutesmall Ugravesmall Ucircumflexsmall Udieresissmall "
     & ". eightsuperior fourinferior threeinferior sixinferior eightinferior seveninferior Scaronsmall "
     & ". centinferior twoinferior . Dieresissmall . Caronsmall osuperior fiveinferior . commainferior "
     & "periodinferior Yacutesmall . dollarinferior . . Thornsmall . nineinferior zeroinferior "
     & "Zcaronsmall AEsmall Oslashsmall questiondownsmall oneinferior Lslashsmall . . . . . . "
     & "Cedillasmall . . . . . OEsmall figuredash hyphensuperior . . . . exclamdownsmall . Ydieresissmall "
     & ". onesuperior twosuperior threesuperior foursuperior fivesuperior sixsuperior sevensuperior "
     & "ninesuperior zerosuperior . esuperior rsuperior tsuperior . . isuperior ssuperior dsuperior "
     & ". . . . . lsuperior Ogoneksmall Brevesmall Macronsmall bsuperior nsuperior msuperior commasuperior "
     & "periodsuperior Dotaccentsmall Ringsmall . . . .";

   --  A word of a space-separated list: Text (First .. Last).
   type Word is record
      First : Positive := 1;
      Last  : Natural := 0;
   end record;

   type Word_Array is array (Natural range <>) of Word;

   --  The words of Text, numbered from Base.
   function Split (Text : String; Base : Natural; Count : Positive) return Word_Array is
      Result : Word_Array (Base .. Base + Count - 1);
      N      : Natural := Base;
      Start  : Positive := Text'First;
   begin
      for I in Text'Range loop
         if I = Text'Last or else Text (I + 1) = ' ' then
            if Text (I) /= ' ' then
               if N > Result'Last then
                  raise Program_Error with "encoding table too long";
               end if;
               Result (N) := (Start, I);
               N := N + 1;
            end if;
            Start := I + 2;
         end if;
      end loop;
      if N /= Result'Last + 1 then
         raise Program_Error with "encoding table miscounted";
      end if;
      return Result;
   end Split;

   ASCII_Words      : constant Word_Array := Split (ASCII_Names, 32, 95);
   Win_Words        : constant Word_Array := Split (Win_Ansi_High, 127, 129);
   Mac_Words        : constant Word_Array := Split (Mac_Roman_High, 127, 129);
   Expert_Words     : constant Word_Array := Split (Mac_Expert_All, 0, 256);
   Mac_OS_Words     : constant Word_Array := Split (Mac_OS_Extra, 1, 15);

   function Text_Of (Text : String; W : Word) return String is
     (if W.Last < W.First or else Text (W.First .. W.Last) = "." then "" else Text (W.First .. W.Last));

   Helvetica_Font : constant := 5;
   Symbol_Font    : constant := 13;
   Zapf_Font      : constant := 14;

   type Name_Cache is array (Byte) of Word;

   --  StandardEncoding, Symbol and ZapfDingbats tables, built once from the
   --  AFM codes: each entry indexes SFD.Names.
   function Build (Font : Positive) return Name_Cache is
      Result : Name_Cache := [others => (1, 0)];
      F      : SFD.Font_Metric renames SFD.Fonts (Font);
   begin
      for I in F.First .. F.Last loop
         if SFD.Metrics (I).Code in 0 .. 255 then
            Result (Byte (SFD.Metrics (I).Code)) := (SFD.Metrics (I).Name_First, SFD.Metrics (I).Name_Last);
         end if;
      end loop;
      return Result;
   end Build;

   Standard_Names : constant Name_Cache := Build (Helvetica_Font);
   Symbol_Names   : constant Name_Cache := Build (Symbol_Font);
   Zapf_Names     : constant Name_Cache := Build (Zapf_Font);

   function Glyph_Name (Encoding : Base_Encoding; Code : Byte) return String is
   begin
      case Encoding is
         when Standard =>
            return Text_Of (SFD.Names, Standard_Names (Code));
         when Symbol_Builtin =>
            return Text_Of (SFD.Names, Symbol_Names (Code));
         when Zapf_Dingbats_Builtin =>
            return Text_Of (SFD.Names, Zapf_Names (Code));
         when Mac_Expert =>
            return Text_Of (Mac_Expert_All, Expert_Words (Natural (Code)));
         when Win_Ansi | Mac_Roman =>
            if Code in 32 .. 126 then
               return Text_Of (ASCII_Names, ASCII_Words (Natural (Code)));
            elsif Code >= 127 then
               return (if Encoding = Win_Ansi then Text_Of (Win_Ansi_High, Win_Words (Natural (Code)))
                       else Text_Of (Mac_Roman_High, Mac_Words (Natural (Code))));
            end if;
            return "";
      end case;
   end Glyph_Name;

   function Mac_OS_Roman_Code (Name : String; Code : out Byte) return Boolean is
   begin
      Code := 0;
      if Name'Length = 0 then
         return False;
      end if;
      for C in Byte loop
         if Glyph_Name (Mac_Roman, C) = Name then
            Code := C;
            return True;
         end if;
      end loop;
      for K in Mac_OS_Words'Range loop
         if Text_Of (Mac_OS_Extra, Mac_OS_Words (K)) = Name then
            Code := Mac_OS_Extra_Codes (K);
            return True;
         end if;
      end loop;
      return False;
   end Mac_OS_Roman_Code;

   function From_Name (Name : String; Encoding : out Base_Encoding) return Boolean is
   begin
      Encoding := Standard;
      if Name = "StandardEncoding" then
         return True;
      elsif Name = "WinAnsiEncoding" then
         Encoding := Win_Ansi;
      elsif Name = "MacRomanEncoding" then
         Encoding := Mac_Roman;
      elsif Name = "MacExpertEncoding" then
         Encoding := Mac_Expert;
      else
         return False;
      end if;
      return True;
   end From_Name;

end Pdflib.Internal.Encodings;
