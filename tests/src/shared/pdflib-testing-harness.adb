with Ada.Exceptions;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Annotations;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Forms;
with Pdflib.Geometry;
with Pdflib.Metadata;
with Pdflib.Navigation;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Search;
with Pdflib.Selection;
with Pdflib.Text;

package body Pdflib.Testing.Harness is

   use Ada.Strings.Unbounded;
   use type Interfaces.Unsigned_64;
   use type Pdflib.Display_Lists.Build_Mode;

   package Diag renames Pdflib.Diagnostics;
   package DL renames Pdflib.Display_Lists;

   function Fuzz_Profile return Limits.Limit_Profile is
     ((Limits.Default_Profile with delta
        Input_File_Bytes     => 1_048_576,
        Memory_Source_Bytes  => 1_048_576,
        Document_Live_Bytes  => 16_777_216,
        Operation_Work_Bytes => 16_777_216,
        Total_Live_Bytes     => 67_108_864,
        Decoded_Stream_Bytes => 4_194_304,
        Total_Decoded_Bytes  => 8_388_608,
        Content_Operations   => 20_000,
        Path_Segments        => 50_000,
        Pattern_Tiles        => 2_000,
        Image_Pixels         => 262_144,
        Image_Decoded_Bytes  => 1_048_576,
        Glyphs_Per_Page      => 5_000,
        Glyph_Operations     => 5_000,
        Extracted_Characters => 20_000,
        Output_Pixels        => 1_048_576,
        Work_Units           => 2_000_000,
        Cache_Bytes          => 4_194_304));

   function To_Bytes (Text : String) return Byte_Array is
      Result : Byte_Array (1 .. Text'Length);
   begin
      for K in Text'Range loop
         Result (K - Text'First + 1) := Character'Pos (Text (K));
      end loop;
      return Result;
   end To_Bytes;

   --  The common body: Data from memory when Path is empty, else the file.
   function Run (Data : Byte_Array; Path : String; Font_Directory : String; Profile : Limits.Limit_Profile)
                 return Outcome
   is
      Item    : Outcome;
      Context : Contexts.Context;
      Result  : Status;

      procedure Mix (Value : Natural) is
      begin
         Item.Digest := (Item.Digest xor Interfaces.Unsigned_64 (Value)) * 16#100_0000_01B3#;
      end Mix;

      procedure Note (Code : Status) is
      begin
         Mix (Status'Pos (Code));
      end Note;

      procedure Violation (Text : String) is
      begin
         if Item.Passed then
            Item.Passed := False;
            Item.Message := To_Unbounded_String (Text);
         end if;
      end Violation;

      --  A Success result must not carry an error diagnostic.
      procedure Check (Label : String; Code : Status; Messages : Diag.Diagnostic_List) is
      begin
         Note (Code);
         if Code = Success and then Messages.Has_Error then
            Violation (Label & ": Success with error diagnostic "
                       & Diag.Identifier (Messages.Primary_Failure.Id));
         end if;
      end Check;

      procedure Run_Page (Doc : Documents.Document; Page : Positive) is
         Messages : Diag.Diagnostic_List;
         Descriptor : Pages.Page_Descriptor;
      begin
         Pages.Get (Doc, Page, Descriptor, Messages, Result);
         Check ("page" & Page'Image, Result, Messages);
         for Mode in DL.Build_Mode loop
            declare
               List : DL.Display_List;
            begin
               DL.Build (List, Doc, Page, Messages, Result, Mode);
               Check ("build" & Page'Image & " " & Mode'Image, Result, Messages);
               if Result = Success and then not List.Is_Complete then
                  Violation ("build: Success but not complete");
               end if;
               if List.Is_Built then
                  Mix (List.Length);
                  Item.Built := Item.Built + 1;
                  if List.Is_Complete then
                     Item.Complete := Item.Complete + 1;
                  end if;
                  if List.Is_Complete and then Result /= Success then
                     Violation ("build: complete list with " & Result'Image);
                  end if;
                  if Mode = DL.Best_Effort then
                     declare
                        Thumb : Rendering.Surface;
                     begin
                        Rendering.Thumbnail (List, 48, 48, Thumb, Messages, Result);
                        Check ("thumbnail", Result, Messages);
                     end;
                     declare
                        Content : Text.Extracted_Text;
                     begin
                        Text.Extract (List, Content, Messages, Result);
                        Check ("extract", Result, Messages);
                        if Result in Success | Incomplete_Text then
                           Mix (Text.Length (Content));
                           Item.Glyphs := Item.Glyphs + Text.Length (Content);
                           if Result = Success and then not Text.Is_Complete (Content) then
                              Violation ("extract: Success but incomplete");
                           end if;
                           if Text.Cluster_Count (Content) > 0 then
                              declare
                                 C : constant Text.Text_Cluster := Text.Cluster (Content, 1);
                                 P : constant Geometry.Point := C.Box (1);
                              begin
                                 if Geometry.Is_Finite (P.X) and then Geometry.Is_Finite (P.Y) then
                                    Mix (Selection.Hit_Test (Content, P).Cluster);
                                 end if;
                                 Mix (Selection.Range_Text (Content, 1, Text.Length (Content) + 1)'Length);
                              end;
                           end if;
                        end if;
                     end;
                     declare
                        Found : Search.Search_Result;
                     begin
                        Search.Find (List, "a", Found, Messages, Result, (Case_Fold => True, others => <>));
                        Check ("search", Result, Messages);
                        Mix (Found.Match_Count);
                     end;
                  end if;
               end if;
            end;
         end loop;
         declare
            Links : Navigation.Link_List;
         begin
            Navigation.Get_Links (Doc, Page, Links, Messages, Result);
            Check ("links", Result, Messages);
         end;
         declare
            Items : Annotations.Annotation_List;
         begin
            Annotations.Get_Annotations (Doc, Page, Items, Messages, Result);
            Check ("annotations", Result, Messages);
         end;
         declare
            Label     : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String;
            Has_Label : Boolean;
         begin
            Navigation.Get_Page_Label (Doc, Page, Label, Has_Label, Messages, Result);
            Check ("label", Result, Messages);
         end;
      end Run_Page;

   begin
      Contexts.Create (Context, Profile, Result);
      if Result /= Success then
         Violation ("context: " & Result'Image);
         return Item;
      end if;
      begin
         declare
            Doc : Documents.Document;
         begin
            if Path = "" then
               Documents.Open_Memory (Doc, Data, Context, Result);
            else
               Documents.Open_File (Doc, Path, Context, Result);
            end if;
            Note (Result);
            if Result = Success and then Font_Directory /= "" then
               Documents.Set_Standard_Font_Directory (Doc, Font_Directory, Result);
               if Result /= Success then
                  Violation ("font directory: " & Result'Image);
               end if;
            end if;
            if Result = Success then
               Item.Opened := True;
               declare
                  Messages : Diag.Diagnostic_List;
                  Count    : constant Natural := Pages.Count (Doc);
               begin
                  Mix (Count);
                  declare
                     Info : Metadata.Document_Info;
                  begin
                     Metadata.Get_Info (Doc, Info, Messages, Result);
                     Check ("info", Result, Messages);
                  end;
                  declare
                     Items : Navigation.Outline_List;
                  begin
                     Navigation.Get_Outline (Doc, Items, Messages, Result);
                     Check ("outline", Result, Messages);
                  end;
                  declare
                     Features : Navigation.Document_Features;
                  begin
                     Navigation.Get_Features (Doc, Features, Messages, Result);
                     Check ("features", Result, Messages);
                  end;
                  declare
                     Form   : Forms.Form_Info;
                     Fields : Forms.Field_List;
                  begin
                     Forms.Get_Fields (Doc, Form, Fields, Messages, Result);
                     Check ("fields", Result, Messages);
                  end;
                  for Page in 1 .. Natural'Min (Count, 2) loop
                     Run_Page (Doc, Page);
                     Item.Pages := Item.Pages + 1;
                  end loop;
                  if Count > 2 then
                     Run_Page (Doc, Count);
                     Item.Pages := Item.Pages + 1;
                  end if;
               end;
            elsif Doc.Is_Open then
               Violation ("open: " & Result'Image & " but the document is open");
            end if;
            Doc.Close;
         end;
         if Context.Live_Bytes /= 0 then
            Violation ("leak:" & Context.Live_Bytes'Image & " live bytes after close");
         end if;
         if Context.Active_Operations /= 0 then
            Violation ("leak:" & Context.Active_Operations'Image & " operations after close");
         end if;
      exception
         --  Any exception escaping the library is a defect this harness exists to record, whatever its
         --  identity; the context is still destroyed below.
         when E : others =>  --  AQ: audited exception boundary
            Violation ("exception: " & Ada.Exceptions.Exception_Information (E));
      end;
      Context.Destroy;
      return Item;
   end Run;

   function Exercise (Data : Byte_Array; Profile : Limits.Limit_Profile := Fuzz_Profile) return Outcome is
     (Run (Data, "", "", Profile));

   function Exercise_File (Path : String; Font_Directory : String; Profile : Limits.Limit_Profile := Fuzz_Profile)
                           return Outcome is
     (Run ([], Path, Font_Directory, Profile));

end Pdflib.Testing.Harness;
