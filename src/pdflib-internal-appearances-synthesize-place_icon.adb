separate (Pdflib.Internal.Appearances.Synthesize)
procedure Place_Icon (Raw : Objects.Object; Fit : Objects.Object; Box : Point_Pair) is
   Icon   : constant Objects.Object := Direct (Raw);
   BW     : constant Long_Float := Box.High.X - Box.Low.X;
   BH     : constant Long_Float := Box.High.Y - Box.Low.Y;
   Image_Icon : Boolean := False;
   X0, Y0 : Long_Float := 0.0;
   W, H   : Long_Float := 0.0;
   SX, SY : Long_Float := 1.0;

   --  The icon's extent: an image's Width by Height, a form's BBox under its Matrix.
   procedure Measure is
      Info    : constant Objects.Object := Objects.Stream_Dictionary (Icon);
      Kind_Name : constant Objects.Object := Get (Info, "Subtype");
   begin
      if Objects.Is_Name (Kind_Name, "Image") then
         Image_Icon := True;
         W := Number (Objects.Get (Info, "Width"));
         H := Number (Objects.Get (Info, "Height"));
         return;
      elsif not Objects.Is_Name (Kind_Name, "Form") then
         raise Malformed_Entry;
      end if;
      declare
         BBox   : constant Objects.Object := Numbers (Objects.Get (Info, "BBox"), 4, 4);
         Raw_M  : constant Objects.Object := Objects.Get (Info, "Matrix");
         M      : array (1 .. 6) of Long_Float := [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
         Lo     : Point := (Long_Float'Last, Long_Float'Last);
         Hi     : Point := (Long_Float'First, Long_Float'First);
      begin
         if not Objects.Is_Null (Direct (Raw_M)) then
            declare
               Values : constant Objects.Object := Numbers (Raw_M, 6, 6);
            begin
               for K in M'Range loop
                  M (K) := Number (Objects.Element (Values, K));
               end loop;
            end;
         end if;
         for XI in 0 .. 1 loop
            for YI in 0 .. 1 loop
               declare
                  X : constant Long_Float := Number (Objects.Element (BBox, 1 + 2 * XI));
                  Y : constant Long_Float := Number (Objects.Element (BBox, 2 + 2 * YI));
                  P : constant Point :=
                    (Checked (M (1) * X + M (3) * Y + M (5)), Checked (M (2) * X + M (4) * Y + M (6)));
               begin
                  Lo := (Long_Float'Min (Lo.X, P.X), Long_Float'Min (Lo.Y, P.Y));
                  Hi := (Long_Float'Max (Hi.X, P.X), Long_Float'Max (Hi.Y, P.Y));
               end;
            end loop;
         end loop;
         X0 := Lo.X;
         Y0 := Lo.Y;
         W := Hi.X - Lo.X;
         H := Hi.Y - Lo.Y;
      end;
   end Measure;

   --  The scale of the icon fit (ISO 32000-2 12.5.6.19 Table 250): SW when to
   --  scale (A always, B when bigger, S when smaller, N never), S how
   --  (P proportionally, A anamorphically).
   procedure Choose_Scale is
      When_Name : constant Objects.Object := Get (Fit, "SW");
      How_Name  : constant Objects.Object := Get (Fit, "S");
      Bigger    : constant Boolean := W > BW or else H > BH;
      Scale     : constant Boolean :=
        (if Objects.Is_Name (When_Name, "B") then Bigger
         elsif Objects.Is_Name (When_Name, "S") then W < BW and then H < BH
         elsif Objects.Is_Name (When_Name, "N") then False
         else True);
   begin
      if Scale then
         SX := BW / W;
         SY := BH / H;
         if not Objects.Is_Name (How_Name, "A") then
            SX := Long_Float'Min (SX, SY);
            SY := SX;
         end if;
      end if;
   end Choose_Scale;

   --  The fraction of the space left over to the left (Index 1) or below (2), default 0.5.
   function Leftover (Index : Positive) return Long_Float is
      A : constant Objects.Object := Get (Fit, "A");
   begin
      if Objects.Is_Null (A) then
         return 0.5;
      end if;
      return Long_Float'Max (0.0, Long_Float'Min (1.0, Number (Objects.Element (Numbers (A, 2, 2), Index))));
   end Leftover;
begin
   if Objects.Kind (Icon) /= Objects.Stream_Object or else Objects.Kind (Raw) /= Objects.Reference_Object then
      raise Malformed_Entry;
   end if;
   Measure;
   if W < 0.001 or else H < 0.001 or else BW <= 0.0 or else BH <= 0.0 then
      return;   --  an icon or box without extent shows nothing
   end if;
   Choose_Scale;
   Count (8);
   Icon_Resource := Raw;
   declare
      TX : constant Long_Float := Checked (Box.Low.X + (BW - W * SX) * Leftover (1) - X0 * SX);
      TY : constant Long_Float := Checked (Box.Low.Y + (BH - H * SY) * Leftover (2) - Y0 * SY);
   begin
      if Image_Icon then
         Emit ("q " & Box_Path (Box, 0.0) & " W n " & Image (Checked (W * SX)) & " 0 0 " & Image (Checked (H * SY))
               & " " & Image (TX) & " " & Image (TY) & " cm /I0 Do Q");
      else
         Emit ("q " & Box_Path (Box, 0.0) & " W n " & Image (Checked (SX)) & " 0 0 " & Image (Checked (SY))
               & " " & Image (TX) & " " & Image (TY) & " cm /I0 Do Q");
      end if;
   end;
end Place_Icon;
