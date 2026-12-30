with Ada.Containers.Vectors;
with Ada.Characters.Handling;

separate (Pdflib.Annotation_Exchange)
procedure Read_XFDF
  (Data : Byte_Array; Raw : in out AC.Markup_Vectors.Vector; Skipped : in out Natural; Result : out Status)
is
   Text : constant String := [for B of Data => Character'Val (B)];
   I : Natural := Text'First;
   Max_Depth : constant := 64;
   Max_Attributes : constant := 64;

   type Attribute is record
      Name, Value : Unbounded_String;
   end record;
   package Attribute_Vectors is new Ada.Containers.Vectors (Positive, Attribute);

   type Event_Kind is (Start_Tag, Empty_Tag, End_Tag, Text_Event, Done, Bad, Not_UTF_8);

   function Starts (Word : String) return Boolean is
     (I + Word'Length - 1 <= Text'Last and then Text (I .. I + Word'Length - 1) = Word);

   --  Moves I past the next Word; False when there is none.
   function Skip_Past (Word : String) return Boolean is
   begin
      while I + Word'Length - 1 <= Text'Last loop
         if Text (I .. I + Word'Length - 1) = Word then
            I := I + Word'Length;
            return True;
         end if;
         I := I + 1;
      end loop;
      return False;
   end Skip_Past;

   --  An element or attribute name without its namespace prefix.
   function Local (Name : String) return String is
   begin
      for K in reverse Name'Range loop
         if Name (K) = ':' then
            return Name (K + 1 .. Name'Last);
         end if;
      end loop;
      return Name;
   end Local;

   --  S with XML's character and entity references replaced; Good is False for any other reference.
   function Decoded (S : String; Good : out Boolean) return String is
      Out_Text : Unbounded_String;
      K : Natural := S'First;
   begin
      Good := True;
      while K <= S'Last loop
         if S (K) = '&' then
            declare
               Stop : Natural := 0;
            begin
               for J in K + 1 .. Natural'Min (S'Last, K + 12) loop
                  if S (J) = ';' then
                     Stop := J;
                     exit;
                  end if;
               end loop;
               if Stop = 0 then
                  Good := False;
                  return "";
               end if;
               declare
                  Name : constant String := S (K + 1 .. Stop - 1);
                  Code : Natural := 0;
               begin
                  if Name = "lt" then
                     Append (Out_Text, '<');
                  elsif Name = "gt" then
                     Append (Out_Text, '>');
                  elsif Name = "amp" then
                     Append (Out_Text, '&');
                  elsif Name = "quot" then
                     Append (Out_Text, '"');
                  elsif Name = "apos" then
                     Append (Out_Text, ''');
                  elsif Name'Length >= 2 and then Name (Name'First) = '#' then
                     declare
                        Hex : constant Boolean := Name (Name'First + 1) in 'x' | 'X';
                        Base : constant Natural := (if Hex then 16 else 10);
                     begin
                        if Name'Length < (if Hex then 3 else 2) then
                           Good := False;
                           return "";
                        end if;
                        for C of Name (Name'First + (if Hex then 2 else 1) .. Name'Last) loop
                           declare
                              Digit : constant Integer :=
                                (case C is
                                    when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
                                    when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
                                    when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
                                    when others => 99);
                           begin
                              if Digit >= Base or else Code > 16#10_FFFF# then
                                 Good := False;
                                 return "";
                              end if;
                              Code := Code * Base + Digit;
                           end;
                        end loop;
                        if Code = 0 or else Code > 16#10_FFFF# or else Code in 16#D800# .. 16#DFFF# then
                           Good := False;
                           return "";
                        end if;
                        Append (Out_Text, UTF_8 (Code));
                     end;
                  else
                     Good := False;
                     return "";
                  end if;
               end;
               K := Stop + 1;
            end;
         else
            Append (Out_Text, S (K));
            K := K + 1;
         end if;
      end loop;
      return To_String (Out_Text);
   end Decoded;

   procedure Next
     (Kind : out Event_Kind; Name : out Unbounded_String; Attributes : out Attribute_Vectors.Vector;
      Content : out Unbounded_String)
   is
      Good : Boolean;
      function Is_Space (C : Character) return Boolean is (C in ' ' | ASCII.HT | ASCII.LF | ASCII.CR);
      procedure Skip_Space is
      begin
         while I <= Text'Last and then Is_Space (Text (I)) loop
            I := I + 1;
         end loop;
      end Skip_Space;
      function Name_Here return String is
         Start : constant Positive := I;
      begin
         while I <= Text'Last and then not Is_Space (Text (I)) and then Text (I) not in '/' | '>' | '=' | '<' loop
            I := I + 1;
         end loop;
         return Text (Start .. I - 1);
      end Name_Here;
   begin
      Name := Null_Unbounded_String;
      Content := Null_Unbounded_String;
      Attributes.Clear;
      loop
         if I > Text'Last then
            Kind := Done;
            return;
         elsif Text (I) /= '<' then
            declare
               Start : constant Positive := I;
            begin
               while I <= Text'Last and then Text (I) /= '<' loop
                  I := I + 1;
               end loop;
               Content := To_Unbounded_String (Decoded (Text (Start .. I - 1), Good));
               Kind := (if Good then Text_Event else Bad);
               return;
            end;
         elsif Starts ("<?") then
            declare
               Start : constant Positive := I;
            begin
               if not Skip_Past ("?>") then
                  Kind := Bad;
                  return;
               end if;
               declare
                  Declaration : constant String := Ada.Characters.Handling.To_Lower (Text (Start .. I - 1));
                  At_Encoding : Natural := 0;
               begin
                  for K in Declaration'First .. Declaration'Last - 8 loop
                     if Declaration (K .. K + 7) = "encoding" then
                        At_Encoding := K + 8;
                        exit;
                     end if;
                  end loop;
                  if At_Encoding > 0 then
                     declare
                        Rest : constant String := Declaration (At_Encoding .. Declaration'Last);
                        Value_Start : Natural := 0;
                     begin
                        for K in Rest'Range loop
                           if Rest (K) in '"' | ''' then
                              Value_Start := K + 1;
                              exit;
                           end if;
                        end loop;
                        if Value_Start = 0 or else Value_Start + 4 > Rest'Last
                          or else Rest (Value_Start .. Value_Start + 4) /= "utf-8"
                          or else Rest (Value_Start + 5) not in '"' | '''
                        then
                           Kind := Not_UTF_8;
                           return;
                        end if;
                     end;
                  end if;
               end;
            end;
         elsif Starts ("<!--") then
            if not Skip_Past ("-->") then
               Kind := Bad;
               return;
            end if;
         elsif Starts ("<![CDATA[") then
            declare
               Start : constant Positive := I + 9;
            begin
               if not Skip_Past ("]]>") then
                  Kind := Bad;
                  return;
               end if;
               Content := To_Unbounded_String (Text (Start .. I - 4));
               Kind := Text_Event;
               return;
            end;
         elsif Starts ("<!") then
            --  A document type without an internal subset: nothing in it defines entities this reads.
            declare
               Start : constant Positive := I;
            begin
               if not Skip_Past (">") or else (for some C of Text (Start .. I - 1) => C = '[') then
                  Kind := Bad;
                  return;
               end if;
            end;
         elsif Starts ("</") then
            I := I + 2;
            Name := To_Unbounded_String (Name_Here);
            Skip_Space;
            if I > Text'Last or else Text (I) /= '>' or else Length (Name) = 0 then
               Kind := Bad;
               return;
            end if;
            I := I + 1;
            Kind := End_Tag;
            return;
         else
            I := I + 1;
            Name := To_Unbounded_String (Name_Here);
            if Length (Name) = 0 then
               Kind := Bad;
               return;
            end if;
            loop
               Skip_Space;
               if I > Text'Last then
                  Kind := Bad;
                  return;
               elsif Starts ("/>") then
                  I := I + 2;
                  Kind := Empty_Tag;
                  return;
               elsif Text (I) = '>' then
                  I := I + 1;
                  Kind := Start_Tag;
                  return;
               end if;
               declare
                  Key : constant String := Name_Here;
               begin
                  Skip_Space;
                  if Key'Length = 0 or else I > Text'Last or else Text (I) /= '=' then
                     Kind := Bad;
                     return;
                  end if;
                  I := I + 1;
                  Skip_Space;
                  if I > Text'Last or else Text (I) not in '"' | ''' then
                     Kind := Bad;
                     return;
                  end if;
                  declare
                     Quote : constant Character := Text (I);
                     Start : constant Positive := I + 1;
                  begin
                     I := I + 1;
                     while I <= Text'Last and then Text (I) /= Quote loop
                        if Text (I) = '<' then
                           Kind := Bad;
                           return;
                        end if;
                        I := I + 1;
                     end loop;
                     if I > Text'Last or else Natural (Attributes.Length) >= Max_Attributes then
                        Kind := Bad;
                        return;
                     end if;
                     Attributes.Append (Attribute'(To_Unbounded_String (Local (Key)),
                                         To_Unbounded_String (Decoded (Text (Start .. I - 1), Good))));
                     I := I + 1;
                     if not Good then
                        Kind := Bad;
                        return;
                     end if;
                  end;
               end;
            end loop;
         end if;
      end loop;
   end Next;

   function Value_Of (Attributes : Attribute_Vectors.Vector; Key : String) return String is
   begin
      for A of Attributes loop
         if To_String (A.Name) = Key then
            return To_String (A.Value);
         end if;
      end loop;
      return "";
   end Value_Of;

   --  The annotation being read, its attributes kept for its end.
   Current : Markup;
   Active, Broken : Boolean := False;
   Head, Tail, Icon : Unbounded_String;
   Current_Depth, Annots_Depth, Skip_Depth, Depth : Natural := 0;
   In_Annots, Rooted : Boolean := False;
   Child, Collected : Unbounded_String;

   procedure Begin_Annotation (Kind : AC.Markup_Kind; Attributes : Attribute_Vectors.Vector) is
      Valid : Boolean;
      Page : constant AC.Point_Vectors.Vector := Numbers (Value_Of (Attributes, "page") & " 0", Valid);
      Rect : constant AC.Point_Vectors.Vector := Numbers (Value_Of (Attributes, "rect"), Valid);
      Colour : constant String := Value_Of (Attributes, "color");
      Opacity : constant AC.Point_Vectors.Vector := Numbers (Value_Of (Attributes, "opacity") & " 0", Valid);
      Width : constant AC.Point_Vectors.Vector := Numbers (Value_Of (Attributes, "width") & " 0", Valid);
   begin
      Current := (Kind => Kind, others => <>);
      Broken := False;
      Head := To_Unbounded_String (Value_Of (Attributes, "head"));
      Tail := To_Unbounded_String (Value_Of (Attributes, "tail"));
      Icon := To_Unbounded_String (Value_Of (Attributes, "icon"));
      if Natural (Page.Length) = 1 and then Page (1).X >= 0.0 and then Page (1).X < 1.0E6
        and then Page (1).X = Long_Float'Floor (Page (1).X)
      then
         Current.Page := Natural (Page (1).X) + 1;
      else
         Broken := True;
      end if;
      if Natural (Rect.Length) = 2 then
         Current.Box := ((Long_Float'Min (Rect (1).X, Rect (2).X), Long_Float'Min (Rect (1).Y, Rect (2).Y)),
                         (Long_Float'Max (Rect (1).X, Rect (2).X), Long_Float'Max (Rect (1).Y, Rect (2).Y)));
         Current.Anchor := ((Rect (1).X + Rect (2).X) / 2.0, (Rect (1).Y + Rect (2).Y) / 2.0);
      elsif Kind not in AC.Highlight | AC.Line then
         Broken := True;
      end if;
      if Colour'Length = 7 and then Colour (Colour'First) = '#' then
         declare
            function Part (K : Natural) return Long_Float is
               Value : Natural := 0;
            begin
               for C of Colour (Colour'First + 1 + 2 * K .. Colour'First + 2 + 2 * K) loop
                  Value := Value * 16 + (case C is
                                            when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
                                            when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
                                            when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
                                            when others => 0);
               end loop;
               return Long_Float (Value) / 255.0;
            end Part;
         begin
            Current.Colour := (Part (0), Part (1), Part (2));
         end;
      end if;
      if Natural (Width.Length) = 1 then
         Current.Line_Width := Width_Of (Width (1).X);
      end if;
      Current.Name := To_Unbounded_String (Value_Of (Attributes, "name"));
      Current.Modified := Modified_Of (Value_Of (Attributes, "date"));
      case Kind is
         when AC.Highlight =>
            declare
               Points : constant AC.Point_Vectors.Vector := Numbers (Value_Of (Attributes, "coords"), Valid);
            begin
               if not Valid or else Points.Is_Empty or else Natural (Points.Length) mod 4 /= 0 then
                  Broken := True;
               else
                  for Q in 0 .. Natural (Points.Length) / 4 - 1 loop
                     declare
                        Quad : AC.Quad;
                     begin
                        for K in Quad_Order'Range loop
                           Quad (Quad_Order (K)) := Points (4 * Q + K);
                        end loop;
                        Current.Quads.Append (Quad);
                     end;
                  end loop;
               end if;
            end;
         when AC.Ink =>
            Current.Marker := Natural (Opacity.Length) = 1 and then Opacity (1).X < 0.99;
         when AC.Line =>
            declare
               Start : constant AC.Point_Vectors.Vector := Numbers (Value_Of (Attributes, "start"), Valid);
               Stop : constant AC.Point_Vectors.Vector := Numbers (Value_Of (Attributes, "end"), Valid);
            begin
               if Natural (Start.Length) = 1 and then Natural (Stop.Length) = 1 then
                  Current.Anchor := Start (1);
                  Current.Line_End := Stop (1);
               else
                  Broken := True;
               end if;
            end;
         when others => null;
      end case;
   end Begin_Annotation;

   procedure End_Annotation is
   begin
      if Broken then
         Skipped := Skipped + 1;
         return;
      end if;
      case Current.Kind is
         when AC.Stamp => Finish_Stamp (Current, To_String (Icon));
         when AC.Line => Finish_Line (Current, To_String (Head), To_String (Tail));
         when others => null;
      end case;
      Raw.Append (Current);
   end End_Annotation;

   procedure End_Child (Name : String) is
      Valid : Boolean;
   begin
      if Name = "contents" then
         Current.Contents := Collected;
      elsif Name = "gesture" and then Current.Kind = AC.Ink then
         declare
            Points : constant AC.Point_Vectors.Vector := Numbers (To_String (Collected), Valid);
         begin
            if Valid and then Natural (Current.Strokes.Length) < AC.Max_Strokes then
               Current.Strokes.Append (Points);
            else
               Broken := True;
            end if;
         end;
      elsif Name = "vertices" and then Current.Kind = AC.Polygon then
         declare
            Points : constant AC.Point_Vectors.Vector := Numbers (To_String (Collected), Valid);
         begin
            if Valid then
               Current.Strokes.Clear;
               Current.Strokes.Append (Points);
            else
               Broken := True;
            end if;
         end;
      elsif Name = "defaultappearance" then
         Current.Font_Size := DA_Size (To_String (Collected));
      end if;
   end End_Child;

   Kind : Event_Kind;
   Name : Unbounded_String;
   Attributes : Attribute_Vectors.Vector;
   Content : Unbounded_String;
begin
   Result := Invalid_Document;
   if not Is_UTF_8 (Text) then
      return;
   end if;
   loop
      Next (Kind, Name, Attributes, Content);
      case Kind is
         when Done =>
            exit;
         when Bad =>
            return;
         when Not_UTF_8 =>
            Result := Unsupported_Feature;
            return;
         when Text_Event =>
            if Active and then Length (Child) > 0 then
               Append (Collected, Content);
            end if;
         when Start_Tag | Empty_Tag =>
            declare
               N : constant String := Local (To_String (Name));
            begin
               Depth := Depth + 1;
               if Depth > Max_Depth then
                  return;
               elsif Depth = 1 then
                  if N /= "xfdf" then
                     return;
                  end if;
                  Rooted := True;
               elsif Skip_Depth > 0 then
                  null;
               elsif not In_Annots then
                  if N = "annots" then
                     In_Annots := True;
                     Annots_Depth := Depth;
                  end if;
               elsif not Active and then Depth = Annots_Depth + 1 then
                  declare
                     K : AC.Markup_Kind;
                     Found : Boolean;
                  begin
                     Kind_Of (N, K, Found);
                     if Found then
                        Begin_Annotation (K, Attributes);
                        Active := True;
                        Current_Depth := Depth;
                     else
                        Skipped := Skipped + 1;
                        Skip_Depth := Depth;
                     end if;
                  end;
               elsif Active and then N in "contents" | "gesture" | "vertices" | "defaultappearance" then
                  Child := To_Unbounded_String (N);
                  Collected := Null_Unbounded_String;
               end if;
            end;
            if Kind = Empty_Tag then
               --  As its own end tag.
               if Skip_Depth = Depth then
                  Skip_Depth := 0;
               elsif Active and then Depth = Current_Depth then
                  End_Annotation;
                  Active := False;
               elsif Active and then Length (Child) > 0 then
                  End_Child (To_String (Child));
                  Child := Null_Unbounded_String;
               end if;
               Depth := Depth - 1;
            end if;
         when End_Tag =>
            declare
               N : constant String := Local (To_String (Name));
            begin
               if Depth = 0 then
                  return;
               elsif Skip_Depth > 0 then
                  if Depth = Skip_Depth then
                     Skip_Depth := 0;
                  end if;
               elsif Active and then Length (Child) > 0 and then N = To_String (Child) then
                  End_Child (N);
                  Child := Null_Unbounded_String;
               elsif Active and then Depth = Current_Depth then
                  End_Annotation;
                  Active := False;
               elsif In_Annots and then Depth = Annots_Depth then
                  In_Annots := False;
               end if;
               Depth := Depth - 1;
            end;
      end case;
   end loop;
   if Rooted and then Depth = 0 then
      Result := Success;
   end if;
end Read_XFDF;
