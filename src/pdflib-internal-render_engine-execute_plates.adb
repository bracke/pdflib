with Pdflib.Internal.Colour_Spaces;

separate (Pdflib.Internal.Render_Engine)
procedure Execute_Plates
  (Data       : Display_Data.Snapshot;
   Device     : Geometry.Matrix;
   Area       : Scan.Region;
   Grid       : Scan.Grid_Size;
   Background : Colour;
   Pixels     : in out Float_Array;
   Transfers  : Transfer_Map_Access;
   Conditions : Optional_Content_States.Flags_Access;
   Op         : in out Budgets.Operation;
   Result     : out Status;
   Overprint  : Boolean := True)
is
   package CS renames Pdflib.Internal.Colour_Spaces;
   use type Functions.Profile_Id;

   Cells    : constant Natural := Area.Width * Area.Height;
   Spots    : constant Natural := Functions.Spots (Data.Functions);
   Passes   : constant Positive := (4 + Spots + 2) / 3;
   Bytes    : constant Byte_Count := Byte_Count (Cells) * 16;
   Paper    : constant Colour := (Background.A, Background.A, Background.A, Background.A);   --  white
   Process  : Float_Access;   --  plates 1 .. 3
   Rest     : Float_Access;   --  plates 4 .. 6, then those of the later passes
   Reserved : Byte_Count := 0;

   --  DeviceCMYK as the compiler converts it: the store's profile, if any.
   CMYK : constant CS.Space :=
     (Family => CS.Device, Device => DC.Device_CMYK, Profile => Functions.Device_CMYK (Data.Functions),
      others => <>);

   type Tint_Values is array (1 .. 4) of Float;

   Last_Tints : Tint_Values := [others => -1.0];   --  the last converted process tints
   Last_Shown : RGB;

   --  sRGB component to linear light and back (IEC 61966-2-1).
   function Linear (V : Float) return Float is
     (if V <= 0.04045 then V / 12.92 else Math."**" ((V + 0.055) / 1.055, 2.4));

   function Encoded (V : Float) return Float is
     (if V <= 0.0031308 then V * 12.92 else 1.055 * Math."**" (V, 1.0 / 2.4) - 0.055);

   --  The tint of plate value P (premultiplied, additive) at alpha A.
   function Tint (P, A : Float) return Float is (1.0 - Clip_Unit (P / A));

   --  The sRGB colour of process tints, through the profile or naively.
   function Shown (Tints : Tint_Values) return RGB is
   begin
      if Tints = Last_Tints then
         return Last_Shown;
      end if;
      if Functions.Device_CMYK (Data.Functions) = Functions.No_Profile then
         Last_Shown := ((1.0 - Tints (1)) * (1.0 - Tints (4)), (1.0 - Tints (2)) * (1.0 - Tints (4)),
                        (1.0 - Tints (3)) * (1.0 - Tints (4)));
      else
         declare
            C : constant DC.Colour :=
              CS.To_Colour (CMYK, Data.Functions,
                            [Long_Float (Tints (1)), Long_Float (Tints (2)), Long_Float (Tints (3)),
                             Long_Float (Tints (4)), others => 0.0]);
         begin
            Last_Shown := (Float (C.Components (1)), Float (C.Components (2)), Float (C.Components (3)));
         end;
      end if;
      Last_Tints := Tints;
      return Last_Shown;
   end Shown;

   procedure Allocate (Item : out Float_Access) is
   begin
      Item := null;
      Op.Reserve_Work (Bytes, Result);
      if Result /= Success then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Reserved := Reserved + Bytes;
      Item := new Float_Array'(0 .. Cells * 4 - 1 => 0.0);
   end Allocate;

   procedure Clean is
   begin
      Free_Floats (Process);
      Free_Floats (Rest);
      if Reserved > 0 then
         Op.Release_Work (Reserved);
         Reserved := 0;
      end if;
   end Clean;

   --  Pixels from the process plates: straight sRGB and the alpha.
   procedure Show_Process is
   begin
      for Y in 0 .. Area.Height - 1 loop
         Op.Charge (Byte_Count (Area.Width), Result);
         exit when Result /= Success;
         for I in Y * Area.Width .. Y * Area.Width + Area.Width - 1 loop
            declare
               A : constant Float := Process (4 * I + 3);
            begin
               if A > 0.0 then
                  declare
                     C : constant RGB :=
                       Shown ([Tint (Process (4 * I), A), Tint (Process (4 * I + 1), A),
                               Tint (Process (4 * I + 2), A), Tint (Rest (4 * I), A)]);
                  begin
                     Pixels (4 * I .. 4 * I + 3) := [C.R, C.G, C.B, A];
                  end;
               else
                  Pixels (4 * I .. 4 * I + 3) := [others => 0.0];
               end if;
            end;
         end loop;
      end loop;
   end Show_Process;

   --  Multiplies pixel I in linear light by colour (R, G, B).
   procedure Multiply (I : Natural; R, G, B : Float) is
   begin
      Pixels (4 * I) := Encoded (Linear (Pixels (4 * I)) * Linear (R));
      Pixels (4 * I + 1) := Encoded (Linear (Pixels (4 * I + 1)) * Linear (G));
      Pixels (4 * I + 2) := Encoded (Linear (Pixels (4 * I + 2)) * Linear (B));
   end Multiply;

   --  Multiplies in the spot plates of pass Pass (rendered into Rest).
   procedure Show_Spots (Pass : Positive) is
   begin
      for Y in 0 .. Area.Height - 1 loop
         Op.Charge (Byte_Count (Area.Width), Result);
         exit when Result /= Success;
         for I in Y * Area.Width .. Y * Area.Width + Area.Width - 1 loop
            for K in 0 .. 2 loop
               declare
                  Plate : constant Natural := 3 * (Pass - 1) + K + 1 - 4;   --  the spot plate
                  A     : constant Float := Rest (4 * I + 3);
               begin
                  if Plate in 1 .. Spots and then A > 0.0 and then Tint (Rest (4 * I + K), A) > 0.0 then
                     declare
                        R, G, B : Float;
                     begin
                        Functions.Spot_Colour (Data.Functions, Plate, Tint (Rest (4 * I + K), A), R, G, B);
                        Multiply (I, R, G, B);
                     end;
                  end if;
               end;
            end loop;
         end loop;
      end loop;
   end Show_Spots;

   --  The background colour as paper, then premultiplied pixels.
   procedure Finish is
      Coloured : constant Boolean :=
        Background.A > 0.0 and then (Background.R /= Background.A or else Background.G /= Background.A
                                     or else Background.B /= Background.A);
   begin
      for I in 0 .. Cells - 1 loop
         declare
            A : constant Float := Pixels (4 * I + 3);
         begin
            if Coloured then
               Multiply (I, Background.R / Background.A, Background.G / Background.A, Background.B / Background.A);
            end if;
            for K in 0 .. 2 loop
               Pixels (4 * I + K) := Clip_Unit (Pixels (4 * I + K)) * A;
            end loop;
         end;
      end loop;
   end Finish;
begin
   Result := Success;
   Allocate (Process);
   if Result = Success then
      Allocate (Rest);
   end if;
   if Result = Success then
      Execute (Data, Device, Area, Grid, Paper, Process.all, Transfers, Conditions, Op, Result, Pass => 1,
               Overprint => Overprint);
   end if;
   if Result = Success then
      Execute (Data, Device, Area, Grid, Paper, Rest.all, null, Conditions, Op, Result, Pass => 2,
               Overprint => Overprint);
   end if;
   if Result = Success then
      Show_Process;
   end if;
   for Pass in 2 .. Passes loop
      exit when Result /= Success;
      if Pass > 2 then
         Execute (Data, Device, Area, Grid, Paper, Rest.all, null, Conditions, Op, Result, Pass => Pass,
                     Overprint => Overprint);
         exit when Result /= Success;
      end if;
      Show_Spots (Pass);
   end loop;
   if Result = Success then
      Finish;
      Op.Messages.Flag (Diagnostics.Approximate_Colour);
   end if;
   Clean;
end Execute_Plates;
