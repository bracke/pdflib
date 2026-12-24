pragma Validity_Checks (Off);   --  see the package description: a caller built without them

with Ada.Unchecked_Conversion;

package body Pdflib.Testing.Unchecked_Calls is

   function To_Float is new Ada.Unchecked_Conversion (Interfaces.Unsigned_64, Long_Float);

   procedure Build
     (List     : in out Display_Lists.Display_List;
      Doc      : Documents.Document;
      Bits     : Interfaces.Unsigned_64;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status) is
   begin
      Display_Lists.Build (List, Doc, 1, Messages, Result, Image_Resolution => To_Float (Bits));
   end Build;

   procedure Render
     (List     : Display_Lists.Display_List;
      Bits     : Interfaces.Unsigned_64;
      Target   : in out Rendering.Surface;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status) is
   begin
      Rendering.Render (List, To_Float (Bits), Target, Messages, Result);
   end Render;

   procedure Page_Region
     (List   : Display_Lists.Display_List;
      Bits   : Interfaces.Unsigned_64;
      Region : out Rendering.Pixel_Rectangle;
      Result : out Status) is
   begin
      Rendering.Page_Region (List, To_Float (Bits), Region, Result);
   end Page_Region;

   procedure Pixel_Size
     (Page   : Pages.Page_Descriptor;
      Bits   : Interfaces.Unsigned_64;
      Width  : out Natural;
      Height : out Natural;
      Result : out Status) is
   begin
      Pages.Pixel_Size (Page, To_Float (Bits), Width, Height, Result);
   end Pixel_Size;

end Pdflib.Testing.Unchecked_Calls;
