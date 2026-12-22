with Ada.Directories;
with AUnit.Assertions;
with Pdflib.Documents;
with Pdflib.Internal.Test_Support;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Font_Files is
   use AUnit.Assertions;

   --  One page (MediaBox 200 x 100) whose /Font resources are Fonts and
   --  whose content is Content; Objects are added from number 5.
   function File (Content : String; Fonts : String; Objects : Extra_List; Other_Resources : String := "";
                  Page_Extra : String := ""; Catalog_Extra : String := "") return Byte_Array is
      W    : Writer.Writer;
      Size : Positive := 5;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R " & Catalog_Extra & " >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] " & Page_Extra
                & " /Resources << /Font << " & Fonts & " >> " & Other_Resources & " >> /Contents 4 0 R >>");
      W.Stream (4, "", Content);
      for O of Objects loop
         if O.Is_Stream then
            W.Stream (O.Number, To_String (O.Dict), To_String (O.Data));
         else
            W.Object (O.Number, To_String (O.Dict));
         end if;
         Size := Positive'Max (Size, O.Number + 1);
      end loop;
      W.Classic_Xref ("<< /Size " & Writer.Img (Long_Long_Integer (Size)) & " /Root 1 0 R >>");
      return W.Bytes;
   end File;

   function Fonts_Dir return String is
     (Ada.Directories.Full_Name (Internal.Test_Support.Fixture_Dir & "/../../share/fonts/urw-base35"));

   procedure Build
     (Data       : Byte_Array;
      List       : in out DL.Display_List;
      Messages   : out Diag.Diagnostic_List;
      Result     : out Status;
      Mode       : DL.Build_Mode := DL.Strict;
      Profile    : Limits.Limit_Profile := Limits.Default_Profile;
      Font_Dir   : String := "")
   is
      Doc : Documents.Document;
   begin
      Documents.Open_Memory (Doc, Data, Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      Documents.Set_Standard_Font_Directory (Doc, Font_Dir, Result);
      Assert (Result = Success, "font directory: " & Result'Image);
      DL.Build (List, Doc, 1, Messages, Result, Mode);
   end Build;

   --  Width array for codes 32 .. 97 of the test fonts.
   function Widths return String is
      Result : Unbounded_String := To_Unbounded_String ("[250");
   begin
      for Code in 33 .. 97 loop
         Append (Result, (case Code is
                             when 65 => " 700", when 66 => " 600", when 67 => " 1300", when 68 => " 500",
                             when 97 => " 200", when others => " 0"));
      end loop;
      return To_String (Result) & "]";
   end Widths;

end Pdflib.Testing.Font_Files;
