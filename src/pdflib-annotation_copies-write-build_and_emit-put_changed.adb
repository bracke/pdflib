separate (Pdflib.Annotation_Copies.Write.Build_And_Emit)
procedure Put_Changed (Dict : Objects.Object; Item : Change) is
   --  Entries a form fill writes again (D42).
   function Filled (Key : String) return Boolean is
     ((Key = "V" and then Item.Value_Kind /= Unchanged)
      or else (Key = "AS" and then Length (Item.State) > 0)
      or else (Key = "NeedAppearances" and then Item.Need)
      or else (Key = "AcroForm" and then (Item.Form_Need or else Item.Form_Sign /= 0))
      or else ((Key = "Fields" or else Key = "SigFlags") and then Item.Sign_Field /= 0));
   --  Entries an annotation edit writes again (D45, D46).
   function Edited (Key : String) return Boolean is
     ((Key = "AP" and then (Item.Look /= 0 or else Item.Drop_Look))
      or else (Key = "Contents" and then Item.Text_Set)
      or else (Key = "C" and then Item.Recolour)
      or else (Item.Reframe and then (Key = "Rect" or else Is_Mapped (Key))));
   function Replaced (Key : String) return Boolean is
     (Filled (Key) or else Edited (Key) or else (Key = "Pages" and then Item.Repage /= 0)
      or else (Key = "OCProperties" and then Item.Layers_At /= 0));
   Old_W : constant Long_Float := Geometry.Width (Item.Old_Frame);
   Old_H : constant Long_Float := Geometry.Height (Item.Old_Frame);
   Scale_X : constant Long_Float := Geometry.Width (Item.New_Frame) / Old_W;
   Scale_Y : constant Long_Float := Geometry.Height (Item.New_Frame) / Old_H;
   --  Write the numbers of Value as x and y pairs mapped to the new frame, or for /RD as scaled margins.
   procedure Put_Mapped (Value : Objects.Object; Margins : Boolean) is
   begin
      Output.Put ("[");
      for I in 1 .. Objects.Length (Value) loop
         declare
            Element : constant Objects.Object := Objects.Element (Value, I);
         begin
            if Objects.Kind (Element) = Objects.Array_Object then
               Put_Mapped (Element, False);
            else
               declare
                  V : constant Long_Float := Objects.Number_Value (Element);
                  X : constant Boolean := I mod 2 = 1;
               begin
                  Output.Put (" ");
                  Output.Put_Real
                    (if Margins then V * (if X then Scale_X else Scale_Y)
                     elsif X then Item.New_Frame.Lower_Left.X + (V - Item.Old_Frame.Lower_Left.X) * Scale_X
                     else Item.New_Frame.Lower_Left.Y + (V - Item.Old_Frame.Lower_Left.Y) * Scale_Y);
               end;
            end if;
         end;
      end loop;
      Output.Put ("]");
   end Put_Mapped;
   --  The new /C, /Rect and mapped points of a recoloured or reframed annotation (D46).
   procedure Put_Frame_And_Colour is
   begin
      if Item.Recolour then
         Put_Colour (Item.Colour);
      end if;
      if Item.Reframe then
         Put_Rect (Item.New_Frame.Lower_Left, Item.New_Frame.Upper_Right);
         for I in Mapped_Index loop
            if Objects.Kind (Objects.Get (Dict, Mapped_Key (I))) /= Objects.Null_Object then
               Output.Put_Name (Mapped_Key (I));
               Put_Mapped (Objects.Get (Dict, Mapped_Key (I)), Mapped_Key (I) = "RD");
            end if;
         end loop;
      end if;
   end Put_Frame_And_Colour;
begin
   Output.Put ("<<");
   for I in 1 .. Objects.Length (Dict) loop
      if not Replaced (Objects.Key_At (Dict, I)) then
         Output.Put_Name (Objects.Key_At (Dict, I));
         Output.Put (" ");
         Output.Put_Object (Objects.Value_At (Dict, I));
      end if;
   end loop;
   case Item.Value_Kind is
      when Text_Bytes =>
         Output.Put ("/V");
         Output.Put_Hex ([for C of To_String (Item.Value) => Byte (Character'Pos (C))]);
      when Name_Value =>
         Output.Put ("/V");
         Output.Put_Name (To_String (Item.Value));
      when Unchanged => null;
   end case;
   if Length (Item.State) > 0 then
      Output.Put ("/AS");
      Output.Put_Name (To_String (Item.State));
   end if;
   if Item.Text_Set and then Length (Item.Text) > 0 then
      declare
         Valid : Boolean;
      begin
         Output.Put ("/Contents");
         Output.Put_Hex (Text_String (To_String (Item.Text), Valid));
      end;
   end if;
   Put_Frame_And_Colour;
   if Item.Look /= 0 then
      Output.Put ("/AP<</N");
      Put_Reference (Item.Look);
      Output.Put (">>");
   end if;
   if Item.Need then
      Output.Put ("/NeedAppearances true");
   end if;
   if Item.Repage /= 0 then
      Output.Put ("/Pages");
      Put_Reference (Item.Repage);
   end if;
   if Item.Layers_At /= 0 then
      Output.Put ("/OCProperties");
      Put_Reference (Item.Layers_At);
   end if;
   if Item.Sign_Field /= 0 then
      declare
         Old : constant Objects.Object := Objects.Get (Dict, "Fields");
      begin
         Output.Put ("/Fields[");
         if Objects.Kind (Old) = Objects.Array_Object then
            for I in 1 .. Objects.Length (Old) loop
               Output.Put (" ");
               Output.Put_Object (Objects.Element (Old, I));
            end loop;
         end if;
         Put_Reference (Item.Sign_Field);
         Output.Put ("]/SigFlags 3");
      end;
   end if;
   if Item.Form_Need or else Item.Form_Sign /= 0 then
      declare
         Form : constant Objects.Object := Objects.Get (Dict, "AcroForm");
      begin
         Output.Put ("/AcroForm");
         if Objects.Kind (Form) = Objects.Dictionary_Object then
            Put_Changed (Form, (Need => Item.Form_Need, Sign_Field => Item.Form_Sign, others => <>));
         else
            Output.Put ("<</Fields[");
            Put_Reference (Item.Form_Sign);
            Output.Put ("]/SigFlags 3>>");
         end if;
      end;
   end if;
   Output.Put (">>");
end Put_Changed;
