package body Pdflib.Internal.Colour_Spaces.Plates is

   procedure Find_Plates (Item : Space; Plates : out Channel_Plates; Known : out Boolean) is
   begin
      Plates := [others => 0];
      Known := False;
      if Item.Pattern and then not Item.Has_Base then
         return;
      elsif Item.Tinted > 0 then
         for K in 1 .. Item.Tinted loop
            if Item.Colorants (K) = Unplated then
               return;
            end if;
            Plates (K) := Plate_Of (Item.Colorants (K));
         end loop;
         Known := True;
      elsif Item.Family = Device and then Item.Device = DC.Device_CMYK then
         Plates (1 .. 4) := [1, 2, 3, 4];
         Known := True;
      end if;
   end Find_Plates;

   function Plate_Colour (View : Plate_View; Values : Value_Array; Count : Positive) return DC.Colour is
      Tints : array (0 .. 2) of Long_Float := [others => 0.0];
   begin
      for K in 1 .. Count loop
         declare
            P    : constant Plate_Number := View.Plates (K);
            Tint : constant Long_Float := Long_Float'Max (0.0, Long_Float'Min (1.0, Values (K)));
         begin
            for J in Tints'Range loop
               if P = View.First + J or else (P = Every_Plate and then View.First + J <= View.Last) then
                  Tints (J) := Tint;
               end if;
            end loop;
         end;
      end loop;
      return (Space => DC.Device_RGB, Components => [1.0 - Tints (0), 1.0 - Tints (1), 1.0 - Tints (2), 0.0],
              Count => 3);
   end Plate_Colour;

end Pdflib.Internal.Colour_Spaces.Plates;
