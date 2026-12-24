separate (Pdflib.Internal.Content.Compile_Page)
procedure Assign_Ink (Item : in out DC.Command) is
   use type DD.Ink_Pair;
   use type Functions.Profile_Id;
   use type CS.Family_Kind;
   use type CS.Colorant_Code;

   function Unit (Value : Long_Float) return Float is (Float (Long_Float'Max (0.0, Long_Float'Min (1.0, Value))));

   Spots : constant Natural := Functions.Spots (Target.Functions);
   Last  : constant DD.Plate := 4 + Spots;   --  the plates in use so far
   Pair  : DD.Ink_Pair;

   --  The component values of the current colour, in the space the fields
   --  of Space describe (the base of Indexed or Pattern).
   function Values_Of (Space : CS.Space; Source : Colour_Source) return CS.Value_Array is
   begin
      case Source.Kind is
         when From_Values | From_Pattern =>
            return Source.Values;
         when From_Index =>
            return CS.Index_Values (Space, Source.Index);
         when From_Initial =>
            if Space.Indexed then
               return CS.Index_Values (Space, 0);
            elsif Space.Tinted > 0 then
               return [others => 1.0];
            elsif Space.Device = DC.Device_CMYK then
               return [4 => 1.0, others => 0.0];
            else
               return [others => 0.0];
            end if;
      end case;
   end Values_Of;

   --  A paint in a process colour space: every process plate from the
   --  colour, the spot plates kept when overprinting (ISO 32000-2 Table 146).
   function Process_Ink (Overprint : Boolean) return DD.Ink is
      Result_Ink : DD.Ink;
   begin
      if Overprint then
         for P in 5 .. Last loop
            Result_Ink.Keep (P) := True;
         end loop;
      end if;
      return Result_Ink;
   end Process_Ink;

   --  A Separation or DeviceN colour: its colorants as given, every other
   --  plate erased, or kept when overprinting (8.6.7, Table 146). A
   --  colorant without a plate shows the colour through its alternate space.
   function Tinted_Ink (Space : CS.Space; Values : CS.Value_Array; Overprint : Boolean) return DD.Ink is
      Result_Ink : DD.Ink := (Process => True, others => <>);
      Named      : DD.Plate_Flags := [others => False];

      procedure Mark (P : DD.Plate; Tint : Float) is
      begin
         Result_Ink.Tints (P) := Tint;
         Named (P) := True;
      end Mark;
   begin
      for K in 1 .. Space.Tinted loop
         declare
            Code : constant CS.Colorant_Code := Space.Colorants (K);
            Tint : constant Float := Unit (Values (K));
         begin
            case Code is
               when CS.No_Colorant =>
                  null;
               when 1 .. 4 =>
                  Mark (DD.Plate (Code), Tint);
               when CS.All_Colorants =>
                  for P in 1 .. Last loop
                     Mark (P, Tint);
                  end loop;
               when CS.First_Spot .. CS.Last_Spot =>
                  Mark (DD.Plate (5 + Natural (Code - CS.First_Spot)), Tint);
               when CS.Unplated =>
                  Op.Messages.Flag (Diag.Approximate_Colour);
                  return Process_Ink (Overprint);
            end case;
         end;
      end loop;
      if Overprint then
         for P in 1 .. Last loop
            Result_Ink.Keep (P) := not Named (P);
         end loop;
      end if;
      return Result_Ink;
   end Tinted_Ink;

   --  A DeviceCMYK (or CMYK ICCBased) colour: its four tints; when
   --  overprinting, the spot plates are kept and, in nonzero overprint mode
   --  for DeviceCMYK given directly, the process plates whose tint is 0.
   function CMYK_Ink
     (Space : CS.Space; Values : CS.Value_Array; Colour : DC.Colour; Overprint : Boolean; Current : Boolean)
      return DD.Ink
   is
      Result_Ink : DD.Ink := Process_Ink (Overprint);
      Direct     : constant Boolean :=
        Current and then not Space.Indexed
        and then (Space.Profile = Functions.No_Profile
                  or else Space.Profile = Functions.Device_CMYK (Target.Functions));
   begin
      if Colour.Space /= DC.Device_CMYK then
         --  A profile converted the colour: keep the tints.
         Result_Ink.Process := True;
         for P in 1 .. 4 loop
            Result_Ink.Tints (P) := Unit (Values (P));
         end loop;
      end if;
      if Overprint and then C.GS.Nonzero_Overprint and then Direct then
         for P in 1 .. 4 loop
            Result_Ink.Keep (P) := Values (P) = 0.0;
         end loop;
      end if;
      return Result_Ink;
   end CMYK_Ink;

   --  The ink of a paint in the current colour of Space.
   function Current_Ink
     (Space : CS.Space; Source : Colour_Source; Colour : DC.Colour; Overprint : Boolean) return DD.Ink is
   begin
      if Space.Pattern and then not Space.Has_Base then
         return Process_Ink (Overprint);
      elsif Space.Tinted > 0 then
         return Tinted_Ink (Space, Values_Of (Space, Source), Overprint);
      elsif Space.Family = CS.Device and then Space.Device = DC.Device_CMYK then
         return CMYK_Ink (Space, Values_Of (Space, Source), Colour, Overprint, not Space.Pattern);
      else
         return Process_Ink (Overprint);
      end if;
   end Current_Ink;

   function Fill_Ink return DD.Ink is
     (Current_Ink (C.GS.Fill_Space, C.GS.Fill_Source, C.GS.Fill_Colour, C.GS.Fill_Overprint));

   function Stroke_Ink return DD.Ink is
     (Current_Ink (C.GS.Stroke_Space, C.GS.Stroke_Source, C.GS.Stroke_Colour, C.GS.Stroke_Overprint));

   function Keeps (Paint : DD.Ink) return Boolean is (for some K of Paint.Keep => K);
begin
   Result := Success;
   case Item.Kind is
      when DC.Fill_Path =>
         Pair.Fill := Fill_Ink;
      when DC.Stroke_Path =>
         Pair.Stroke := Stroke_Ink;
      when DC.Fill_And_Stroke_Path =>
         Pair := (Fill => Fill_Ink, Stroke => Stroke_Ink);
      when DC.Draw_Image =>
         --  A stencil mask paints the current colour; other images, like
         --  shadings, their own process colours (nonzero overprint mode
         --  never applies to them, 8.6.7).
         Pair.Fill :=
           (if Image_Cache.Get (Target.Images (Item.Image)).Stencil then Fill_Ink
            else Process_Ink (C.GS.Fill_Overprint));
      when DC.Paint_Shading =>
         Pair.Fill := Process_Ink (C.GS.Fill_Overprint);
      when others =>
         return;
   end case;
   if Pair = (others => <>) then
      return;
   end if;
   if Target.Inks.Is_Empty or else Target.Inks.Last_Element /= Pair then
      Reserve (DD.Ink_Bytes);
      if Result /= Success then
         return;
      end if;
      Target.Inks.Append (Pair);
   end if;
   Item.Ink := Natural (Target.Inks.Length);
   if Keeps (Pair.Fill) or else Keeps (Pair.Stroke) then
      Target.Overprint := True;
   end if;
end Assign_Ink;
