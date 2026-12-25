separate (Pdflib.Internal.Content.Compile_Page)
procedure Open_Mark (Properties : Objects.Object) is
   M     : Mark := (Language => Current_Language, others => <>);
   Value : Objects.Object;

   --  The language of the sequence: its structure element's, then its own /Lang.
   procedure Mark_Language is
   begin
      if M.Marked_Id >= 0 and then Objects.Kind (Struct_Parents) = Objects.Array_Object then
         declare
            Found    : Boolean;
            Language : Font_Substitutes.Language_Choice;
         begin
            Structure_Language (M.Marked_Id, Found, Language);
            if Result /= Success then
               return;
            end if;
            if Found then
               M.Language := Language;
            end if;
         end;
      end if;
      --  /Lang matters only to the choice of a CJK substitute.
      if Font_Substitutes.Has_CJK (Substitutes) and then Objects.Has_Key (Properties, "Lang") then
         Walk.Direct (Objects.Get (Properties, "Lang"), Value, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Value) = Objects.String_Object then
            declare
               Valid    : Boolean;
               Language : Font_Substitutes.Language_Choice;
            begin
               Font_Substitutes.Decode_Language (Objects.Bytes (Value), Valid, Language);
               if Valid then
                  M.Language := Language;
               end if;
            end;
         end if;
      end if;
   end Mark_Language;

   --  /ActualText: the span the sequence begins, unless one is open.
   procedure Mark_Span is
   begin
      Walk.Direct (Objects.Get (Properties, "ActualText"), Value, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Value) = Objects.String_Object
        and then not (for some Open of C.Marks => Open.Span /= 0)
      then
         declare
            Text : constant Metadata.Text_Value := Metadata.Decode_Text (Objects.Bytes (Value));
            Wide : constant Wide_Wide_String :=
              Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Text.Text);
         begin
            Reserve (DD.Span_Bytes + DD.Scalar_Bytes * Byte_Count (Wide'Length));
            if Result /= Success then
               return;
            end if;
            Target.Spans.Append
              (DD.Span'(Text_First => Natural (Target.Scalars.Length) + 1,
                        Text_Count => Wide'Length,
                        Valid      => Text.Valid,
                        Before     => Natural (Target.Clusters.Length),
                        Hidden     => C.Hidden_At > 0,
                        Condition  => C.Condition,
                        In_Program => not C.Sub.Is_Empty or else C.In_Glyph > 0));
            for Ch of Wide loop
               Target.Scalars.Append (Wide_Wide_Character'Pos (Ch));
            end loop;
            M.Span := Natural (Target.Spans.Length);
         end;
      elsif Objects.Kind (Value) not in Objects.String_Object | Objects.Null_Object then
         Op.Note (Diag.Object_Malformed, Diag.Warning, Local_Offset);
      end if;
   end Mark_Span;
begin
   Result := Success;
   if Objects.Kind (Properties) = Objects.Dictionary_Object then
      Walk.Direct (Objects.Get (Properties, "MCID"), Value, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Value) = Objects.Integer_Object and then Objects.Integer_Value (Value) in 0 .. 2 ** 31 - 1
      then
         M.Marked_Id := Integer (Objects.Integer_Value (Value));
      end if;
      Mark_Language;
      if Result /= Success then
         return;
      end if;
      Mark_Span;
      if Result /= Success then
         return;
      end if;
   end if;
   C.Marks.Append (M);
end Open_Mark;
