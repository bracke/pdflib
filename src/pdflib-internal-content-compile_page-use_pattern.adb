separate (Pdflib.Internal.Content.Compile_Page)
procedure Use_Pattern (Name : Objects.Object; Stroking : Boolean; Values : CS.Value_Array) is
   Value   : Objects.Object;
   Raw     : Objects.Object;
   Dict    : Objects.Object;
   Kind    : Objects.Object;
   Item    : DD.Pattern;
   Matrix  : Geometry.Matrix;
   State   : Objects.Object := Objects.Null_Value;   --  a shading pattern's ExtGState, null if none
   Space   : constant CS.Space := (if Stroking then C.GS.Stroke_Space else C.GS.Fill_Space);

   --  Looks up the pattern and reads its type and matrix. Proceed is False when it fails.
   procedure Read_Header (Proceed : out Boolean) is
   begin
      Proceed := False;
      Resource ("Pattern", Name, Value, Raw);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Value) = Objects.Stream_Object then
         Dict := Objects.Stream_Dictionary (Value);
      elsif Objects.Kind (Value) = Objects.Dictionary_Object then
         Dict := Value;
      else
         Fail (Diag.Pattern_Invalid);
         return;
      end if;
      Walk.Direct (Objects.Get (Dict, "PatternType"), Kind, Result);
      if Result /= Success then
         return;
      end if;
      if not Matrix_Entry (Dict, "Matrix", Matrix) then
         return;
      end if;
      Item.Matrix := Geometry.Multiply (Matrix, C.Default_Space);
      if not Bounded (Item.Matrix) then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return;
      end if;
      Proceed := True;
   end Read_Header;

   --  Whether /PaintType and /TilingType have valid values.
   function Valid_Types (Paint, Tiling : Objects.Object) return Boolean is
     (Objects.Kind (Paint) = Objects.Integer_Object and then Objects.Integer_Value (Paint) in 1 .. 2
      and then Objects.Kind (Tiling) = Objects.Integer_Object
      and then Objects.Integer_Value (Tiling) in 1 .. 3);

   --  /XStep and /YStep. Proceed is False when they are invalid.
   procedure Read_Steps (Proceed : out Boolean) is
      Step : Objects.Object;
   begin
      Proceed := False;
      for Key in 1 .. 2 loop
         Walk.Direct (Objects.Get (Dict, (if Key = 1 then "XStep" else "YStep")), Step, Result);
         if Result /= Success then
            return;
         end if;
         if not Objects.Is_Number (Step) or else Objects.Number_Value (Step) = 0.0
           or else not Small (Objects.Number_Value (Step))
         then
            Fail (Diag.Pattern_Invalid);
            return;
         end if;
         if Key = 1 then
            Item.X_Step := Objects.Number_Value (Step);
         else
            Item.Y_Step := Objects.Number_Value (Step);
         end if;
      end loop;
      Proceed := True;
   end Read_Steps;

   --  Whether pattern Id (0: none) is a tiling pattern with an object that is not fully opaque.
   function Translucent_Cell (Id : Natural) return Boolean is
     (Id /= 0 and then DD."=" (Target.Patterns (Id).Kind, DD.Tiling) and then not Target.Patterns (Id).Opaque);

   --  Whether the fill (Stroking False) or stroke of Item is fully opaque: alpha 1, Normal, no soft mask,
   --  not in a tiling pattern with an object that is not.
   function Opaque_Paint (Item : DC.Command; Stroking : Boolean) return Boolean is
     ((if Stroking then Item.Stroke_Alpha else Item.Fill_Alpha) = 1.0
      and then DC."=" (Item.Blend, DC.Normal) and then Item.Soft_Mask = 0
      and then not Translucent_Cell (if Stroking then Item.Stroke_Pattern else Item.Fill_Pattern));

   --  Whether Item, an object or group of a tiling cell, is fully opaque (11.7.5.2); an image also without
   --  an /SMask.
   function Opaque_Command (Item : DC.Command) return Boolean is
     (case Item.Kind is
         when DC.Fill_Path | DC.Paint_Shading | DC.Begin_Group => Opaque_Paint (Item, False),
         when DC.Stroke_Path => Opaque_Paint (Item, True),
         when DC.Fill_And_Stroke_Path => Opaque_Paint (Item, False) and then Opaque_Paint (Item, True),
         when DC.Draw_Image =>
           Opaque_Paint (Item, False) and then not Image_Cache.Get (Target.Images (Item.Image)).Soft_Mask,
         when others => True);

   --  Whether every object of the cell Program is fully opaque, as the transfer function of the object
   --  painting the pattern requires (11.7.5.2).
   function Cell_Opaque (Program : DC.Item_Range) return Boolean is
     (for all K in Program.First .. Program.First + Program.Count - 1 => Opaque_Command (Target.Programs (K)));

   --  A tiling pattern: its cell is compiled. Proceed is False when it fails.
   procedure Read_Tiling (Proceed : out Boolean) is
      Paint  : Objects.Object;
      Tiling : Objects.Object;
   begin
      Proceed := False;
      if Objects.Kind (Value) /= Objects.Stream_Object or else Objects.Kind (Raw) /= Objects.Reference_Object
      then
         Fail (Diag.Pattern_Invalid);
         return;
      end if;
      Walk.Direct (Objects.Get (Dict, "PaintType"), Paint, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Dict, "TilingType"), Tiling, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      if not Valid_Types (Paint, Tiling) then
         Fail (Diag.Pattern_Invalid);
         return;
      end if;
      Item.Kind := DD.Tiling;
      Item.Uncoloured := Objects.Integer_Value (Paint) = 2;
      if not Box_Entry (Dict, "BBox", Item.BBox) then
         return;
      end if;
      if Item.BBox (1) = Item.BBox (3) or else Item.BBox (2) = Item.BBox (4) then
         Fail (Diag.Pattern_Invalid);
         return;
      end if;
      Read_Steps (Proceed);
      if not Proceed then
         return;
      end if;
      Proceed := False;
      if Item.Uncoloured and then not Space.Has_Base then
         Fail (Diag.Pattern_Invalid);   --  an uncoloured pattern needs [/Pattern base]
         return;
      end if;
      --  TilingType 1 .. 3 differ only in device-pixel spacing
      --  adjustments; cells are placed exactly at the steps.
      Compile_Program (Objects.Reference_Value (Raw).Number, Value, Geometry.Identity, False,
                       Item.Uncoloured, Item.Program);
      Proceed := Result = Success;
      Item.Opaque := Proceed and then Cell_Opaque (Item.Program);
   end Read_Tiling;

   --  A shading pattern: its shading is stored. Proceed is False when it fails.
   procedure Read_Shaded (Proceed : out Boolean) is
      Entry_Value : Objects.Object;
   begin
      Proceed := False;
      Item.Kind := DD.Shaded;
      --  The pattern's ExtGState is put into effect when it paints (Enter_Pattern_State).
      Walk.Direct (Objects.Get (Dict, "ExtGState"), Entry_Value, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Entry_Value) = Objects.Dictionary_Object then
         State := Entry_Value;
      elsif not Objects.Is_Null (Entry_Value) then
         Fail (Diag.Pattern_Invalid);
         return;
      end if;
      if not Objects.Has_Key (Dict, "Shading") then
         Fail (Diag.Pattern_Invalid);
         return;
      end if;
      Store_Shading (Objects.Get (Dict, "Shading"), Item.Shading);
      Proceed := Result = Success;
   end Read_Shaded;

   --  Stores the pattern and makes it the current colour.
   procedure Install is
   begin
      Reserve (256);
      if Result /= Success then
         return;
      end if;
      Target.Patterns.Append (Item);
      declare
         Colour : constant DC.Colour :=
           (if Space.Has_Base then CS.To_Colour (Under_Intent (Space), Target.Functions, Values) else DC.Black);
      begin
         if Stroking then
            C.GS.Stroke_Pattern := Natural (Target.Patterns.Length);
            C.GS.Stroke_Colour := Colour;
            C.GS.Stroke_Source := (Kind => From_Pattern, Values => Values, Index => 0);
            C.GS.Stroke_Pattern_State := State;
         else
            C.GS.Fill_Pattern := Natural (Target.Patterns.Length);
            C.GS.Fill_Colour := Colour;
            C.GS.Fill_Source := (Kind => From_Pattern, Values => Values, Index => 0);
            C.GS.Fill_Pattern_State := State;
         end if;
      end;
      Result := Success;
   end Install;

   Proceed : Boolean;
begin
   Read_Header (Proceed);
   if not Proceed then
      return;
   end if;
   if Objects.Kind (Kind) = Objects.Integer_Object and then Objects.Integer_Value (Kind) = 1 then
      Read_Tiling (Proceed);
   elsif Objects.Kind (Kind) = Objects.Integer_Object and then Objects.Integer_Value (Kind) = 2 then
      Read_Shaded (Proceed);
   else
      Fail (Diag.Pattern_Invalid);
      return;
   end if;
   if not Proceed then
      return;
   end if;
   Install;
end Use_Pattern;
