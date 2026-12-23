with Ada.Numerics.Long_Elementary_Functions;
with Pdflib.Diagnostics;
with Pdflib.Internal.Budgets;

package body Pdflib.Internal.Shadings is

   use type Objects.Object_Kind;

   package CS renames Pdflib.Internal.Colour_Spaces;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   Ceiling : constant := 1.0E7;

   procedure Parse
     (Walk      : in out Resolver.Traversal;
      Value     : Objects.Object;
      Resources : Objects.Object;
      Store     : in out Functions.Store;
      Item      : out Shading;
      Result    : out Status;
      Intent    : ICC.Intent := ICC.Relative_Colorimetric)
   is
      Op     : constant not null access Budgets.Operation := Walk.Op;
      Object : Objects.Object;
      Dict   : Objects.Object;
      V      : Objects.Object;

      procedure Bad is
      begin
         Op.Fail (Diagnostics.Pattern_Invalid, Invalid_Document, Result);
      end Bad;

      function Number_Array (Key : String; Length : Positive; Into : out CS.Value_Array) return Boolean
      with Pre => Length <= CS.Max_Components
      is
      begin
         Into := [others => 0.0];
         Walk.Direct (Objects.Get (Dict, Key), V, Result);
         if Result /= Success then
            return False;
         end if;
         if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) /= Length then
            Bad;
            return False;
         end if;
         for K in 1 .. Length loop
            if not Objects.Is_Number (Objects.Element (V, K))
              or else abs Objects.Number_Value (Objects.Element (V, K)) > Ceiling
            then
               Bad;
               return False;
            end if;
            Into (K) := Objects.Number_Value (Objects.Element (V, K));
         end loop;
         return True;
      end Number_Array;

      Values : CS.Value_Array;
      N      : Positive;
   begin
      Item := (others => <>);
      Walk.Direct (Value, Object, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Object) = Objects.Stream_Object then
         Dict := Objects.Stream_Dictionary (Object);
      elsif Objects.Kind (Object) = Objects.Dictionary_Object then
         Dict := Object;
      else
         Bad;
         return;
      end if;
      Walk.Direct (Objects.Get (Dict, "ShadingType"), V, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (V) /= Objects.Integer_Object or else Objects.Integer_Value (V) not in 1 .. 7 then
         Bad;
         return;
      end if;
      if Objects.Integer_Value (V) not in 2 | 3 then
         Op.Fail (Diagnostics.Feature_Unsupported, Unsupported_Feature, Result);   --  types 1, 4 .. 7: deferred
         return;
      end if;
      Item.Kind := (if Objects.Integer_Value (V) = 2 then Axial else Radial);
      if not Objects.Has_Key (Dict, "ColorSpace") then
         Bad;
         return;
      end if;
      CS.Resolve (Walk, Objects.Get (Dict, "ColorSpace"), Resources, False, Store, Item.Space, Result);
      if Result /= Success then
         return;
      end if;
      Item.Space.Intent := Intent;   --  its colours are converted, now and when rendered, under it
      if Item.Space.Indexed then
         Bad;   --  an Indexed space cannot be used with a shading function
         return;
      end if;
      N := CS.Value_Components (Item.Space);
      if not Number_Array ("Coords", (if Item.Kind = Axial then 4 else 6), Values) then
         return;
      end if;
      for K in Item.Coords'Range loop
         Item.Coords (K) := Values (K);
      end loop;
      if Item.Kind = Radial and then (Item.Coords (3) < 0.0 or else Item.Coords (6) < 0.0) then
         Bad;
         return;
      end if;
      Item.T0 := 0.0;
      Item.T1 := 1.0;
      if Objects.Has_Key (Dict, "Domain") then
         if not Number_Array ("Domain", 2, Values) then
            return;
         end if;
         Item.T0 := Values (1);
         Item.T1 := Values (2);
      end if;
      if Objects.Has_Key (Dict, "Extend") then
         Walk.Direct (Objects.Get (Dict, "Extend"), V, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) /= 2
           or else Objects.Kind (Objects.Element (V, 1)) /= Objects.Boolean_Object
           or else Objects.Kind (Objects.Element (V, 2)) /= Objects.Boolean_Object
         then
            Bad;
            return;
         end if;
         Item.Extend_Start := Objects.Boolean_Value (Objects.Element (V, 1));
         Item.Extend_End := Objects.Boolean_Value (Objects.Element (V, 2));
      end if;
      if Objects.Has_Key (Dict, "BBox") then
         if not Number_Array ("BBox", 4, Values) then
            return;
         end if;
         Item.Has_BBox := True;
         Item.BBox := Geometry.Normalize (Values (1), Values (2), Values (3), Values (4));
      end if;
      if Objects.Has_Key (Dict, "Background") then
         if not Number_Array ("Background", N, Values) then
            return;
         end if;
         Item.Has_Background := not Item.Space.No_Marks;
         Item.Background := CS.To_Colour (Item.Space, Store, Values);
      end if;
      --  Function: one N-output function or N one-output functions of one input.
      Walk.Direct (Objects.Get (Dict, "Function"), V, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (V) = Objects.Array_Object then
         if Objects.Length (V) /= N then
            Bad;
            return;
         end if;
         Item.Function_Count := N;
         for K in 1 .. N loop
            Functions.Parse (Walk, Objects.Element (V, K), Store, 1, 1, Item.Funcs (K), Result);
            if Result /= Success then
               return;
            end if;
         end loop;
      elsif Objects.Kind (V) in Objects.Dictionary_Object | Objects.Stream_Object then
         Item.Function_Count := 1;
         Functions.Parse (Walk, Objects.Get (Dict, "Function"), Store, 1, N, Item.Funcs (1), Result);
         if Result /= Success then
            return;
         end if;
      else
         Bad;
         return;
      end if;
      Result := Success;
   end Parse;

   procedure Colour_At
     (Item    : Shading;
      Store   : Functions.Store;
      Point   : Geometry.Point;
      Colour  : out DC.Colour;
      Defined : out Boolean)
   is
      S : Long_Float := 0.0;   --  parameter in [0, 1] (or beyond when extended)
   begin
      Colour := DC.Black;
      Defined := False;
      if Item.Has_BBox
        and then (Point.X < Item.BBox.Lower_Left.X or else Point.X > Item.BBox.Upper_Right.X
                  or else Point.Y < Item.BBox.Lower_Left.Y or else Point.Y > Item.BBox.Upper_Right.Y)
      then
         return;
      end if;
      case Item.Kind is
         when Axial =>
            declare
               DX : constant Long_Float := Item.Coords (3) - Item.Coords (1);
               DY : constant Long_Float := Item.Coords (4) - Item.Coords (2);
               L2 : constant Long_Float := DX * DX + DY * DY;
            begin
               if L2 = 0.0 then
                  return;   --  a degenerate axis paints nothing
               end if;
               S := ((Point.X - Item.Coords (1)) * DX + (Point.Y - Item.Coords (2)) * DY) / L2;
               if S < 0.0 then
                  if not Item.Extend_Start then
                     return;
                  end if;
                  S := 0.0;
               elsif S > 1.0 then
                  if not Item.Extend_End then
                     return;
                  end if;
                  S := 1.0;
               end if;
            end;
         when Radial =>
            declare
               X0 : constant Long_Float := Item.Coords (1);
               Y0 : constant Long_Float := Item.Coords (2);
               R0 : constant Long_Float := Item.Coords (3);
               DX : constant Long_Float := Item.Coords (4) - X0;
               DY : constant Long_Float := Item.Coords (5) - Y0;
               DR : constant Long_Float := Item.Coords (6) - R0;
               PX : constant Long_Float := Point.X - X0;
               PY : constant Long_Float := Point.Y - Y0;
               A  : constant Long_Float := DX * DX + DY * DY - DR * DR;
               B  : constant Long_Float := PX * DX + PY * DY + R0 * DR;
               C  : constant Long_Float := PX * PX + PY * PY - R0 * R0;

               function Valid (T : Long_Float) return Boolean is
                 (R0 + T * DR >= 0.0
                  and then (T >= 0.0 or else Item.Extend_Start) and then (T <= 1.0 or else Item.Extend_End));

               Found : Boolean := False;
            begin
               if abs A < 1.0E-12 then
                  --  Linear case: 2 B s = C.
                  if B /= 0.0 then
                     declare
                        T : constant Long_Float := C / (2.0 * B);
                     begin
                        if Valid (T) then
                           S := T;
                           Found := True;
                        end if;
                     end;
                  end if;
               else
                  declare
                     Disc : constant Long_Float := B * B - A * C;
                  begin
                     if Disc >= 0.0 then
                        declare
                           Root  : constant Long_Float := Math.Sqrt (Disc);
                           First : constant Long_Float := (B + Root) / A;
                           Other : constant Long_Float := (B - Root) / A;
                           Big   : constant Long_Float := Long_Float'Max (First, Other);
                           Small : constant Long_Float := Long_Float'Min (First, Other);
                        begin
                           if Valid (Big) then
                              S := Big;
                              Found := True;
                           elsif Valid (Small) then
                              S := Small;
                              Found := True;
                           end if;
                        end;
                     end if;
                  end;
               end if;
               if not Found then
                  return;
               end if;
               S := Long_Float'Max (0.0, Long_Float'Min (1.0, S));
            end;
      end case;
      declare
         T      : constant Long_Float := Item.T0 + S * (Item.T1 - Item.T0);
         Values : CS.Value_Array := [others => 0.0];
         N      : constant Positive := CS.Value_Components (Item.Space);
      begin
         if Item.Space.No_Marks then
            Defined := False;   --  a /None colorant never marks the page
            return;
         end if;
         if Item.Function_Count = 1 then
            declare
               Out_Values : Functions.Value_Array (1 .. N);
            begin
               Functions.Evaluate (Store, Item.Funcs (1), [1 => T], Out_Values);
               for K in 1 .. N loop
                  Values (K) := Out_Values (K);
               end loop;
            end;
         else
            for K in 1 .. N loop
               declare
                  One : Functions.Value_Array (1 .. 1);
               begin
                  Functions.Evaluate (Store, Item.Funcs (K), [1 => T], One);
                  Values (K) := One (1);
               end;
            end loop;
         end if;
         Colour := CS.To_Colour (Item.Space, Store, Values);
         Defined := True;
      end;
   end Colour_At;

end Pdflib.Internal.Shadings;
