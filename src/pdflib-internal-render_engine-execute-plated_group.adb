separate (Pdflib.Internal.Render_Engine.Execute)
procedure Plated_Group
  (Item : DC.Command; From_Main : Boolean; Index : Natural; Override : Boolean; Override_Colour : RGB;
   Next : out Natural)
is
   Last        : constant Natural := Group_End (From_Main, Index);
   Spots       : constant Natural := Functions.Spots (Data.Functions);
   Passes      : constant Positive := (4 + Spots + 2) / 3;
   Saved_Pass  : constant Natural := Plate_Pass;
   Saved_Paint : constant DD.Ink := Paint;
   Saved_Black : constant Natural := Black;
   Process     : Float_Access;   --  pass 1: cyan, magenta, yellow; then the group's straight RGB
   Rest        : Float_Access;   --  the plates of a later pass
   Mask        : Float_Access;

   --  The tint of plate value P (premultiplied, additive) at alpha A.
   function Tint (P, A : Float) return Float is (1.0 - Clip_Unit (P / A));

   --  The group's content on the plates of pass P, from a transparent backdrop.
   procedure Render_Pass (P : Positive; Into : out Float_Access) is
   begin
      Into := null;
      Plate_Pass := P;
      Paint := DD.Default_Ink;
      Push_Layer (True, Item.Knockout, 1.0, DC.Normal, null, DC.Blend_CMYK);
      if Result = Success then
         Run (From_Main, Index + 1, Last - Index - 1, Override, Override_Colour);
         Take_Layer (Into);
      end if;
   end Render_Pass;

   --  Process := the straight sRGB of pass 1's tints and pass 2's black.
   procedure Show_Process is
   begin
      for I in 0 .. Cells - 1 loop
         declare
            A : constant Float := Process (4 * I + 3);
         begin
            if A > 0.0 then
               declare
                  C : constant RGB :=
                    Shown_Process (Data, [Tint (Process (4 * I), A), Tint (Process (4 * I + 1), A),
                                          Tint (Process (4 * I + 2), A), Tint (Rest (4 * I), A)]);
               begin
                  Process (4 * I .. 4 * I + 2) := [C.R, C.G, C.B];
               end;
            end if;
         end;
      end loop;
   end Show_Process;

   --  The spot plates of pass P multiplied into Process.
   procedure Show_Spots (P : Positive) is
   begin
      for I in 0 .. Cells - 1 loop
         for K in 0 .. 2 loop
            declare
               Plate : constant Integer := 3 * (P - 1) + K + 1 - 4;
               A     : constant Float := Rest (4 * I + 3);
            begin
               if Plate in 1 .. Spots and then A > 0.0 and then Process (4 * I + 3) > 0.0
                 and then Tint (Rest (4 * I + K), A) > 0.0
               then
                  declare
                     R, G, B : Float;
                     C       : RGB;
                  begin
                     Functions.Spot_Colour (Data.Functions, Plate, Tint (Rest (4 * I + K), A), R, G, B);
                     C := Times ((Process (4 * I), Process (4 * I + 1), Process (4 * I + 2)), R, G, B);
                     Process (4 * I .. 4 * I + 2) := [C.R, C.G, C.B];
                  end;
               end if;
            end;
         end loop;
      end loop;
   end Show_Spots;
begin
   Next := Last + 1;
   if Result /= Success then
      return;
   end if;
   for P in 1 .. Passes loop
      if P = 1 then
         Render_Pass (P, Process);
      else
         Dispose (Rest);
         Render_Pass (P, Rest);
      end if;
      exit when Result /= Success;
      if P = 2 then
         Show_Process;
      end if;
      if P >= 2 then
         Show_Spots (P);
      end if;
      Op.Charge (Byte_Count (Cells), Result);
      exit when Result /= Success;
   end loop;
   Plate_Pass := Saved_Pass;
   Paint := Saved_Paint;
   Black := Saved_Black;
   Dispose (Rest);
   if Result = Success then
      --  The group painted as one object in the parent's space, with the
      --  alpha, blend mode and soft mask in effect at Do (11.6.6).
      for I in 0 .. Cells - 1 loop
         for K in 0 .. 2 loop
            Process (4 * I + K) := Clip_Unit (Process (4 * I + K)) * Process (4 * I + 3);
         end loop;
      end loop;
      Mask_For (Item.Soft_Mask, Mask);
      if Result = Success then
         Push_Layer (True, False, Float (Item.Fill_Alpha), Item.Blend, Mask, DC.Blend_CMYK);
      end if;
      if Result = Success then
         Layers (Layers.Last_Index).Pixels.all := Process.all;
         Pop_Layer;
         Approximate := True;   --  CMYK shown through the profile or naively, as on the plates
      end if;
   end if;
   Dispose (Process);
end Plated_Group;
