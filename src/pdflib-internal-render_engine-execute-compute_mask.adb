separate (Pdflib.Internal.Render_Engine.Execute)
procedure Compute_Mask (Id : Positive; Values : out Float_Access) is
begin
   Values := null;
   declare
      M     : constant DD.Soft_Mask := Data.Masks (Id);
      Full  : Scan.Mask_Access;
      Saved : constant Geometry.Matrix := Current;
      Back  : constant RGB := To_Rgb (M.Backdrop);
      Was_Marking : constant Boolean := Marking;
   begin
      New_Floats (Cells, Values);
      if Result /= Success then
         return;
      end if;
      New_Mask (Full);
      if Result /= Success then
         Dispose (Values);
         return;
      end if;
      Full.all := [others => All_Samples];
      Clips.Append (Full);
      Push_Layer (True, False, 1.0, DC.Normal, null);
      if Result /= Success then
         Drop_Mask;
         Dispose (Values);
         return;
      end if;
      Current := Geometry.Multiply (M.Matrix, Saved);
      Marking := False;   --  the mask group is not painted on the page
      Run (False, M.Program.First, M.Program.Count, False, (0.0, 0.0, 0.0));
      Marking := Was_Marking;
      Current := Saved;
      if Result /= Success then
         Pop_Layer (Paint => False);
         Drop_Mask;
         Dispose (Values);
         return;
      end if;
      Op.Charge (Byte_Count (Cells) * Functions.Extra_Cost (Data.Functions, M.Transfer), Result);
      if Result /= Success then
         Pop_Layer (Paint => False);
         Drop_Mask;
         Dispose (Values);
         return;
      end if;
      declare
         P : Float_Array renames Layers.Last_Element.Pixels.all;
      begin
         for I in 0 .. Cells - 1 loop
            declare
               A : constant Float := P (4 * I + 3);
               V : Float;
            begin
               if M.Kind = DD.Alpha_Mask then
                  V := A;
               else
                  --  The group over an opaque backdrop of BC, then its luminosity.
                  V := 0.30 * (P (4 * I) + (1.0 - A) * Back.R) + 0.59 * (P (4 * I + 1) + (1.0 - A) * Back.G)
                    + 0.11 * (P (4 * I + 2) + (1.0 - A) * Back.B);
               end if;
               V := Clip_Unit (V);
               if M.Transfer /= Functions.No_Function then
                  declare
                     Output : Functions.Value_Array (1 .. 1);
                  begin
                     Functions.Evaluate (Data.Functions, M.Transfer, [1 => Long_Float (V)], Output);
                     V := Clip_Unit (Float (Output (1)));
                  end;
               end if;
               Values (I) := V;
            end;
         end loop;
      end;
      Pop_Layer (Paint => False);
      Drop_Mask;
      Mask_Cache.Append (Cached_Mask'(Id => Id, Device => Current, Values => Values));
   end;
end Compute_Mask;
