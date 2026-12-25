with Ada.Characters.Handling;
separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Blend_Mode (Value : Objects.Object) is
   --  The PDF name of a blend mode (ISO 32000-2 Tables 134 and 135): its
   --  identifier in mixed case without underscores (Color_Dodge: ColorDodge).
   function Pdf_Name (Mode : DC.Blend_Mode) return String is
      Image  : constant String := DC.Blend_Mode'Image (Mode);
      Text   : String (1 .. Image'Length);
      Last   : Natural := 0;
      Upper  : Boolean := True;
   begin
      for Ch of Image loop
         if Ch = '_' then
            Upper := True;
         else
            Last := Last + 1;
            Text (Last) := (if Upper then Ada.Characters.Handling.To_Upper (Ch)
                            else Ada.Characters.Handling.To_Lower (Ch));
            Upper := False;
         end if;
      end loop;
      return Text (1 .. Last);
   end Pdf_Name;

   function Mode_Of (Name : Objects.Object; Mode : out DC.Blend_Mode) return Boolean is
   begin
      Mode := DC.Normal;
      if Objects.Kind (Name) /= Objects.Name_Object then
         return False;
      end if;
      if Objects.Name_Text (Name) = "Compatible" then
         return True;
      end if;
      for M in DC.Blend_Mode loop
         if Objects.Name_Text (Name) = Pdf_Name (M) then
            Mode := M;
            return True;
         end if;
      end loop;
      return False;   --  unknown
   end Mode_Of;

   Mode : DC.Blend_Mode;
begin
   --  ISO 32000-2 8.4.5 Table 57 and 11.3.5: an array uses the first mode it
   --  recognises, Normal when none (silently, as the standard says). A single
   --  name the standard does not define is not covered; pdflib uses Normal too,
   --  as other readers do, and warns.
   C.GS.Blend := DC.Normal;
   if Objects.Kind (Value) = Objects.Array_Object then
      for K in 1 .. Objects.Length (Value) loop
         declare
            Element : Objects.Object;
         begin
            Walk.Direct (Objects.Element (Value, K), Element, Result);
            if Result /= Success then
               return;
            end if;
            if Mode_Of (Element, Mode) then
               C.GS.Blend := Mode;
               Result := Success;
               return;
            end if;
         end;
      end loop;
   elsif Mode_Of (Value, Mode) then
      C.GS.Blend := Mode;
      Result := Success;
      return;
   elsif Objects.Kind (Value) /= Objects.Name_Object then
      Fail (Diag.Resource_Invalid);
      return;
   else
      Op.Note (Diag.Resource_Invalid, Diag.Warning, Local_Offset);
   end if;
   Result := Success;
end Set_Blend_Mode;
