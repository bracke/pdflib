separate (Pdflib.Internal.Appearances.Synthesize)
procedure Read_Border is
   BS : constant Objects.Object := Get (Dict, "BS");

   procedure Read_Dash (Item : Objects.Object) is
      Value : constant Objects.Object := Numbers (Item, 0, 16);
      Sum   : Long_Float := 0.0;
   begin
      Dash := To_Unbounded_String ("[");
      for K in 1 .. Objects.Length (Value) loop
         declare
            V : constant Long_Float := Number (Objects.Element (Value, K));
         begin
            if V < 0.0 then
               raise Malformed_Entry;
            end if;
            Sum := Sum + V;
            Append (Dash, Image (V) & " ");
         end;
      end loop;
      Append (Dash, "] 0 d");
      if Sum = 0.0 then
         Dash := Null_Unbounded_String;   --  all gaps zero: solid
      end if;
   end Read_Dash;
begin
   Width := 1.0;
   if Objects.Kind (BS) = Objects.Dictionary_Object then
      Width := Number_Entry (BS, "W", 1.0);
      declare
         S : constant Objects.Object := Get (BS, "S");
      begin
         if Objects.Kind (S) = Objects.Name_Object then
            declare
               Name : constant String := Objects.Name_Text (S);
            begin
               Style := (if Name in "S" | "D" | "B" | "I" | "U" then Name (Name'First) else 'S');
            end;
         elsif not Objects.Is_Null (S) then
            raise Malformed_Entry;
         end if;
      end;
      if Style = 'D' then
         if Objects.Is_Null (Get (BS, "D")) then
            Dash := To_Unbounded_String ("[3] 0 d");
         else
            Read_Dash (Objects.Get (BS, "D"));
         end if;
      end if;
   elsif not Objects.Is_Null (BS) then
      raise Malformed_Entry;
   else
      declare
         Border : constant Objects.Object := Get (Dict, "Border");
      begin
         if not Objects.Is_Null (Border) then
            if Objects.Kind (Border) /= Objects.Array_Object or else Objects.Length (Border) not in 3 .. 4 then
               raise Malformed_Entry;
            end if;
            Width := Number (Objects.Element (Border, 3));
            if Objects.Length (Border) = 4 then
               Style := 'D';
               Read_Dash (Objects.Element (Border, 4));
            end if;
         end if;
      end;
   end if;
   if Width < 0.0 then
      raise Malformed_Entry;
   end if;
end Read_Border;
