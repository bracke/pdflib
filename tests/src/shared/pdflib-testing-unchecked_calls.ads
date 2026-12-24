with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Pages;
with Pdflib.Rendering;

--  @summary
--  Calls of the public API with a floating-point argument given as IEEE bits.
--  @description
--  The body is compiled without validity checks, as a caller of the library
--  usually is, so an infinity or a NaN reaches the library as such: a test
--  compiled with validity checks cannot hold one in a scalar. Each procedure
--  converts Bits and calls the operation of the same name.
package Pdflib.Testing.Unchecked_Calls is

   --  Display_Lists.Build of page 1 with Image_Resolution from Bits.
   --  @param List The list built.
   --  @param Doc The document.
   --  @param Bits The image resolution's IEEE bits.
   --  @param Messages The diagnostics.
   --  @param Result The status.
   procedure Build
     (List     : in out Display_Lists.Display_List;
      Doc      : Documents.Document;
      Bits     : Interfaces.Unsigned_64;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status);

   --  Rendering.Render at the DPI of Bits.
   --  @param List The display list.
   --  @param Bits The DPI's IEEE bits.
   --  @param Target The surface.
   --  @param Messages The diagnostics.
   --  @param Result The status.
   procedure Render
     (List     : Display_Lists.Display_List;
      Bits     : Interfaces.Unsigned_64;
      Target   : in out Rendering.Surface;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status);

   --  Rendering.Page_Region at the DPI of Bits.
   --  @param List The display list.
   --  @param Bits The DPI's IEEE bits.
   --  @param Region The region.
   --  @param Result The status.
   procedure Page_Region
     (List   : Display_Lists.Display_List;
      Bits   : Interfaces.Unsigned_64;
      Region : out Rendering.Pixel_Rectangle;
      Result : out Status);

   --  Pages.Pixel_Size at the DPI of Bits.
   --  @param Page The page.
   --  @param Bits The DPI's IEEE bits.
   --  @param Width The width.
   --  @param Height The height.
   --  @param Result The status.
   procedure Pixel_Size
     (Page   : Pages.Page_Descriptor;
      Bits   : Interfaces.Unsigned_64;
      Width  : out Natural;
      Height : out Natural;
      Result : out Status);

end Pdflib.Testing.Unchecked_Calls;
