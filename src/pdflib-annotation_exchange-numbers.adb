separate (Pdflib.Annotation_Exchange)
function Numbers (Text : String; Valid : out Boolean) return AC.Point_Vectors.Vector is
   Found : AC.Point_Vectors.Vector;
   Half : Long_Float := 0.0;
   Have_Half : Boolean := False;
   I : Natural := Text'First;

   --  One decimal number from I: a sign, digits with at most one point, and an exponent; at most 30 characters.
   procedure Scan (Value : out Long_Float; Good : out Boolean) is
      Start : constant Positive := I;
      Negative : Boolean := False;
      Whole : Long_Float := 0.0;
      Scale : Long_Float := 1.0;
      Seen_Digit, Seen_Point : Boolean := False;
      Exponent : Integer := 0;
   begin
      Value := 0.0;
      Good := False;
      if I <= Text'Last and then Text (I) in '+' | '-' then
         Negative := Text (I) = '-';
         I := I + 1;
      end if;
      while I <= Text'Last and then (Text (I) in '0' .. '9' or else (Text (I) = '.' and then not Seen_Point)) loop
         if I - Start > 30 then
            return;
         end if;
         if Text (I) = '.' then
            Seen_Point := True;
         else
            Seen_Digit := True;
            if Seen_Point then
               Scale := Scale / 10.0;
               Whole := Whole + Scale * Long_Float (Character'Pos (Text (I)) - Character'Pos ('0'));
            else
               Whole := Whole * 10.0 + Long_Float (Character'Pos (Text (I)) - Character'Pos ('0'));
            end if;
         end if;
         I := I + 1;
      end loop;
      if not Seen_Digit then
         return;
      end if;
      if I <= Text'Last and then Text (I) in 'e' | 'E' then
         declare
            Minus : Boolean := False;
            Count : Natural := 0;
         begin
            I := I + 1;
            if I <= Text'Last and then Text (I) in '+' | '-' then
               Minus := Text (I) = '-';
               I := I + 1;
            end if;
            while I <= Text'Last and then Text (I) in '0' .. '9' loop
               Count := Count + 1;
               if Count > 3 then
                  return;
               end if;
               Exponent := Exponent * 10 + Character'Pos (Text (I)) - Character'Pos ('0');
               I := I + 1;
            end loop;
            if Count = 0 or else Exponent > 30 then
               return;
            end if;
            Exponent := (if Minus then -Exponent else Exponent);
         end;
      end if;
      Value := (if Negative then -Whole else Whole) * 10.0 ** Exponent;
      Good := abs Value < 1.0E9;
   end Scan;

begin
   Valid := False;
   while I <= Text'Last loop
      if Text (I) in ' ' | ',' | ';' | ASCII.HT | ASCII.LF | ASCII.CR then
         I := I + 1;
      else
         declare
            Value : Long_Float;
            Good : Boolean;
         begin
            Scan (Value, Good);
            if not Good or else Natural (Found.Length) > AC.Max_Points * 4 then
               Found.Clear;
               return Found;
            end if;
            if Have_Half then
               Found.Append (Geometry.Point'(Half, Value));
            else
               Half := Value;
            end if;
            Have_Half := not Have_Half;
         end;
      end if;
   end loop;
   Valid := not Have_Half;
   if not Valid then
      Found.Clear;
   end if;
   return Found;
end Numbers;
