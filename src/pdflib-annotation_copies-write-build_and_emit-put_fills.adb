separate (Pdflib.Annotation_Copies.Write.Build_And_Emit)
procedure Put_Fills (Walk : in out Internal.Resolver.Traversal) is
   --  The terminal fields of the form whose names are wanted.
   procedure Find_Fields (Walk : in out Internal.Resolver.Traversal; Form : Objects.Object) is
      Visited : Number_Sets.Set;
      Default_DA : Unbounded_String;
      Default_Q : Natural := 0;

      type Inherited is record
         Kind, Flags, Opt, Max, DA, Q : Objects.Object;
      end record;

      function Text_Of (Item : Objects.Object) return String is
        (if Objects.Kind (Item) = Objects.String_Object
         then [for B of Objects.Bytes (Item) => Character'Val (B)] else "");

      procedure Node (Ref : Objects.Object; Prefix : String; Above : Inherited; Level : Positive);

      --  The terminal field Full found by name: its inherited entries resolved and its widgets.
      procedure Record_Field (Ref : Objects.Object; Full : Unbounded_String; Here : Inherited;
                              Widgets : Object_Vectors.Vector)
      is
         Item : Found_Field;
         Value : Objects.Object;
      begin
         Item.Ref := Ref;
         Item.Widgets := Widgets;
         Walk.Direct (Here.Kind, Item.Kind, Result);
         if Result = Success then
            Walk.Direct (Here.Flags, Value, Result);
            if Objects.Kind (Value) = Objects.Integer_Object and then Objects.Integer_Value (Value) >= 0 then
               Item.Flags := Objects.Integer_Value (Value) mod 2 ** 32;
            end if;
         end if;
         if Result = Success then
            Walk.Direct (Here.Opt, Item.Opt, Result);
         end if;
         if Result = Success then
            Walk.Direct (Here.Max, Value, Result);
            Item.Max := (if Objects.Kind (Value) = Objects.Integer_Object then Objects.Integer_Value (Value)
                         else 0);
         end if;
         if Result = Success then
            Walk.Direct (Here.DA, Value, Result);
            Item.DA := (if Objects.Kind (Value) = Objects.String_Object
                        then To_Unbounded_String (Text_Of (Value)) else Default_DA);
         end if;
         if Result = Success then
            Walk.Direct (Here.Q, Value, Result);
            Item.Q := (if Objects.Kind (Value) = Objects.Integer_Object
                         and then Objects.Integer_Value (Value) in 0 .. 2
                       then Natural (Objects.Integer_Value (Value)) else Default_Q);
         end if;
         Found (Full) := Item;
      end Record_Field;

      --  The kids of a field: widgets are kept, child fields walked.
      procedure Walk_Kids (Kids : Objects.Object; Full : Unbounded_String; Here : Inherited; Level : Positive;
                           Widgets : in out Object_Vectors.Vector; Children : in out Natural)
      is
         Kid : Objects.Object;
      begin
         for K in 1 .. Objects.Length (Kids) loop
            Walk.Direct (Objects.Element (Kids, K), Kid, Result);
            exit when Result /= Success;
            if Objects.Kind (Kid) = Objects.Dictionary_Object and then not Objects.Has_Key (Kid, "T")
              and then not Objects.Has_Key (Kid, "Kids")
            then
               Widgets.Append (Objects.Element (Kids, K));
            else
               Children := Children + 1;
               Node (Objects.Element (Kids, K), To_String (Full), Here, Level + 1);
               exit when Result /= Success;
            end if;
         end loop;
      end Walk_Kids;

      --  Whether a field object is new to the walk.
      function First_Visit (Ref : Objects.Object) return Boolean is
      begin
         if Objects.Kind (Ref) = Objects.Reference_Object then
            if Visited.Contains (Objects.Reference_Value (Ref).Number) then
               return False;
            end if;
            Visited.Insert (Objects.Reference_Value (Ref).Number);
         end if;
         return True;
      end First_Visit;

      procedure Node (Ref : Objects.Object; Prefix : String; Above : Inherited; Level : Positive) is
         Dict, Name, Kids : Objects.Object;
         Here : Inherited;
         Full : Unbounded_String := To_Unbounded_String (Prefix);
         Widgets : Object_Vectors.Vector;
         Children : Natural := 0;
         function Own (Key : String; Value : Objects.Object) return Objects.Object is
           (if Objects.Has_Key (Dict, Key) then Objects.Get (Dict, Key) else Value);
      begin
         if Level > Natural (Op.Profile.Outline_Depth) then
            Fail_With (Resource_Limit_Exceeded);
            return;
         elsif not First_Visit (Ref) then
            return;
         end if;
         Walk.Direct (Ref, Dict, Result);
         if Result /= Success or else Objects.Kind (Dict) /= Objects.Dictionary_Object then
            return;
         end if;
         Here := (Own ("FT", Above.Kind), Own ("Ff", Above.Flags), Own ("Opt", Above.Opt),
                  Own ("MaxLen", Above.Max), Own ("DA", Above.DA), Own ("Q", Above.Q));
         Walk.Direct (Objects.Get (Dict, "T"), Name, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Dict, "Kids"), Kids, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Name) = Objects.String_Object then
            Full := (if Length (Full) > 0 then Full & "." else Full)
              & UTF_8 (Metadata.Decode_Text (Objects.Bytes (Name)).Text);
         end if;
         if Objects.Kind (Kids) = Objects.Array_Object then
            Walk_Kids (Kids, Full, Here, Level, Widgets, Children);
         elsif Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Widget") then
            Widgets.Append (Ref);
         end if;
         if Result = Success and then Children = 0 and then Found.Contains (Full) then
            Record_Field (Ref, Full, Here, Widgets);
         end if;
      end Node;

      Fields, Value : Objects.Object;
   begin
      Walk.Direct (Objects.Get (Form, "DA"), Value, Result);
      if Result = Success and then Objects.Kind (Value) = Objects.String_Object then
         Default_DA := To_Unbounded_String (Text_Of (Value));
      end if;
      if Result = Success then
         Walk.Direct (Objects.Get (Form, "Q"), Value, Result);
      end if;
      if Result = Success and then Objects.Kind (Value) = Objects.Integer_Object
        and then Objects.Integer_Value (Value) in 0 .. 2
      then
         Default_Q := Natural (Objects.Integer_Value (Value));
      end if;
      if Result = Success then
         Walk.Direct (Objects.Get (Form, "Fields"), Fields, Result);
      end if;
      if Result = Success and then Objects.Kind (Fields) = Objects.Array_Object then
         for K in 1 .. Objects.Length (Fields) loop
            Node (Objects.Element (Fields, K), "", (others => Objects.Null_Value), 1);
            exit when Result /= Success;
         end loop;
      end if;
   end Find_Fields;

   --  The normal appearance state names of a widget.
   function Has_State (Walk : in out Internal.Resolver.Traversal; Widget : Objects.Object; Name : String)
      return Boolean
   is
      AP, Normal : Objects.Object;
   begin
      Walk.Direct (Objects.Get (Widget, "AP"), AP, Result);
      if Result = Success and then Objects.Kind (AP) = Objects.Dictionary_Object then
         Walk.Direct (Objects.Get (AP, "N"), Normal, Result);
         return Result = Success and then Objects.Kind (Normal) = Objects.Dictionary_Object
           and then Objects.Has_Key (Normal, Name);
      end if;
      return False;
   end Has_State;

   --  A new appearance for a text or choice widget, or a request to the reader to make one.
   --  The size of a widget's /Rect; False when it is unusable or the widget is turned by /MK /R.
   function Box_Of (Walk : in out Internal.Resolver.Traversal; Widget : Objects.Object;
                    Width, Height : out Long_Float) return Boolean
   is
      Rect, MK, Turn : Objects.Object;
      N : array (1 .. 4) of Long_Float := [others => 0.0];
   begin
      Width := 0.0;
      Height := 0.0;
      Walk.Direct (Objects.Get (Widget, "Rect"), Rect, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Widget, "MK"), MK, Result);
      end if;
      if Result = Success and then Objects.Kind (MK) = Objects.Dictionary_Object then
         Walk.Direct (Objects.Get (MK, "R"), Turn, Result);
      end if;
      if Result /= Success or else Objects.Kind (Rect) /= Objects.Array_Object or else Objects.Length (Rect) /= 4
      then
         return False;
      end if;
      for K in 1 .. 4 loop
         if Objects.Is_Number (Objects.Element (Rect, K)) then
            N (K) := Objects.Number_Value (Objects.Element (Rect, K));
         end if;
      end loop;
      Width := abs (N (3) - N (1));
      Height := abs (N (4) - N (2));
      return Geometry.Is_Finite (Width) and then Geometry.Is_Finite (Height)
        and then Width in 1.0 .. 14_400.0 and then Height in 1.0 .. 14_400.0
        and then not (Objects.Is_Number (Turn) and then Objects.Number_Value (Turn) /= 0.0);
   end Box_Of;

   --  A new appearance for a text or choice widget, or a request to the reader to make one.
   procedure Put_Text_Look
     (Walk : in out Internal.Resolver.Traversal; Ref : Objects.Reference; Widget : Objects.Object;
      Text : Wide_Wide_String; Field : Found_Field)
   is
      Item : Change := Change_Of (Ref);
      Width, Height : Long_Float;
   begin
      if not Box_Of (Walk, Widget, Width, Height) then
         if Result = Success then
            Item.Drop_Look := True;
            Lossy := True;
            Store (Ref, Item);
         end if;
         return;
      end if;
      declare
         Missing : Boolean;
         Content : constant String := Internal.Field_Text.Content
           (Text, To_String (Field.DA), Width, Height, Field.Q,
            (Field.Flags / Forms.Multiline_Flag) mod 2 = 1 and then Objects.Is_Name (Field.Kind, "Tx"),
            Missing);
      begin
         Lossy := Lossy or else Missing;
         if Font = 0 then
            Allocate (Font);
            Begin_Object (Font);
            Output.Put ("<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>");
            End_Object;
         end if;
         Allocate (Item.Look);
         Begin_Object (Item.Look);
         Output.Put ("<</Type/XObject/Subtype/Form/BBox[0 0 ");
         Output.Put_Real (Width);
         Output.Put (" ");
         Output.Put_Real (Height);
         Output.Put ("]/Resources<</Font<</Helv");
         Put_Reference (Font);
         Output.Put (">>>>/Length ");
         Output.Put_Integer (Long_Long_Integer (Content'Length));
         Output.Put (">>" & LF & "stream" & LF & Content & "endstream");
         End_Object;
         Store (Ref, Item);
      end;
   end Put_Text_Look;

   --  The display text of a choice value, or "" when it is not an option.
   function Display_Of (Walk : in out Internal.Resolver.Traversal; Opt : Objects.Object; Value : String;
                        Known : out Boolean) return Wide_Wide_String
   is
      Item, Export, Shown : Objects.Object;
   begin
      Known := False;
      if Objects.Kind (Opt) = Objects.Array_Object then
         for K in 1 .. Objects.Length (Opt) loop
            Walk.Direct (Objects.Element (Opt, K), Item, Result);
            exit when Result /= Success;
            Export := Item;
            Shown := Item;
            if Objects.Kind (Item) = Objects.Array_Object and then Objects.Length (Item) = 2 then
               Walk.Direct (Objects.Element (Item, 1), Export, Result);
               if Result = Success then
                  Walk.Direct (Objects.Element (Item, 2), Shown, Result);
               end if;
               exit when Result /= Success;
            end if;
            if Objects.Kind (Export) = Objects.String_Object
              and then UTF_8 (Metadata.Decode_Text (Objects.Bytes (Export)).Text) = Value
            then
               Known := True;
               return (if Objects.Kind (Shown) = Objects.String_Object
                       then Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String
                              (Metadata.Decode_Text (Objects.Bytes (Shown)).Text)
                       else Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Value));
            end if;
         end loop;
      end if;
      return Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Value);
   end Display_Of;

   --  The reference of an indirect object, or Unsupported_Feature.
   function Indirect (Item : Objects.Object; Ref : out Objects.Reference) return Boolean is
   begin
      if Objects.Kind (Item) /= Objects.Reference_Object then
         Fail_With (Unsupported_Feature);
         return False;
      end if;
      Ref := Objects.Reference_Value (Item);
      return True;
   end Indirect;

   procedure Fill_Button (Walk : in out Internal.Resolver.Traversal; F : Found_Field; Value : String) is
      Field_Ref, Widget_Ref : Objects.Reference;
      Widget : Objects.Object;
      Seen : Boolean := Value = "Off";
      Item : Change;
   begin
      if (F.Flags / Forms.Pushbutton_Flag) mod 2 = 1 or else Value'Length not in 1 .. 127
        or else (for some C of Value => Character'Pos (C) not in 33 .. 126)
      then
         Fail_With (Invalid_Argument);
         return;
      end if;
      for W of F.Widgets loop
         Walk.Direct (W, Widget, Result);
         exit when Result /= Success;
         Seen := Seen or else Has_State (Walk, Widget, Value);
      end loop;
      if not Seen then
         Fail_With (Invalid_Argument);
      end if;
      if Result /= Success or else not Indirect (F.Ref, Field_Ref) then
         return;
      end if;
      Item := Change_Of (Field_Ref);
      Item.Value_Kind := Name_Value;
      Item.Value := To_Unbounded_String (Value);
      Store (Field_Ref, Item);
      for W of F.Widgets loop
         Walk.Direct (W, Widget, Result);
         exit when Result /= Success or else not Indirect (W, Widget_Ref);
         Item := Change_Of (Widget_Ref);
         Item.State := To_Unbounded_String (if Has_State (Walk, Widget, Value) then Value else "Off");
         Store (Widget_Ref, Item);
      end loop;
   end Fill_Button;

   --  Whether a text or choice value may be written: no password, within /MaxLen, an option unless typed text
   --  is allowed.
   function Acceptable (F : Found_Field; Characters : Natural; Known : Boolean) return Boolean is
     (if Objects.Is_Name (F.Kind, "Tx")
      then (F.Flags / Forms.Password_Flag) mod 2 = 0
        and then (F.Max <= 0 or else Long_Long_Integer (Characters) <= F.Max)
      else Known or else (F.Flags / Forms.Edit_Flag) mod 2 = 1);

   procedure Fill_Text (Walk : in out Internal.Resolver.Traversal; F : Found_Field; Value : String) is
      Field_Ref, Widget_Ref : Objects.Reference;
      Widget : Objects.Object;
      Known : Boolean := True;
      Text : constant Wide_Wide_String := Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Value);
      Shown : constant Wide_Wide_String :=
        (if Objects.Is_Name (F.Kind, "Ch") then Display_Of (Walk, F.Opt, Value, Known) else Text);
      Valid : Boolean;
      Encoded : constant Byte_Array := Text_String (Value, Valid);
      Item : Change;
   begin
      if Result /= Success then
         return;
      elsif not Valid or else not Acceptable (F, Text'Length, Known) then
         Fail_With (Invalid_Argument);
         return;
      elsif not Indirect (F.Ref, Field_Ref) then
         return;
      end if;
      Item := Change_Of (Field_Ref);
      Item.Value_Kind := Text_Bytes;
      Item.Value := To_Unbounded_String ([for B of Encoded => Character'Val (B)]);
      Store (Field_Ref, Item);
      for W of F.Widgets loop
         Walk.Direct (W, Widget, Result);
         exit when Result /= Success or else not Indirect (W, Widget_Ref);
         Put_Text_Look (Walk, Widget_Ref, Widget, Shown, F);
         exit when Result /= Success or else Output.Result /= Success;
      end loop;
   end Fill_Text;

   --  Asks readers to rebuild appearances: /NeedAppearances on the form dictionary.
   procedure Ask_For_Appearances is
      Form : constant Objects.Object := Objects.Get (State.Catalog, "AcroForm");
      Ref : Objects.Reference;
      Item : Change;
   begin
      if Objects.Kind (Form) = Objects.Reference_Object then
         Ref := Objects.Reference_Value (Form);
         Item := Change_Of (Ref);
         Item.Need := True;
      else
         Ref := Objects.Reference_Value (Objects.Get (Trailer, "Root"));
         Item := Change_Of (Ref);
         Item.Form_Need := True;
      end if;
      Store (Ref, Item);
   end Ask_For_Appearances;

   Form : Objects.Object;
begin
   if Fills.Is_Empty then
      return;
   end if;
   Walk.Direct (Objects.Get (State.Catalog, "AcroForm"), Form, Result);
   if Result /= Success then
      return;
   elsif Objects.Kind (Form) /= Objects.Dictionary_Object then
      Result := Invalid_Argument;
      return;
   end if;
   for F of Fills loop
      Found.Insert (F.Name, (others => <>));
   end loop;
   Find_Fields (Walk, Form);
   for F of Fills loop
      exit when Result /= Success or else Output.Result /= Success;
      declare
         Item : constant Found_Field := Found (F.Name);
      begin
         if Objects.Is_Null (Item.Ref) or else Item.Flags mod 2 = 1 then
            Result := Invalid_Argument;
         elsif Objects.Is_Name (Item.Kind, "Btn") then
            Fill_Button (Walk, Item, To_String (F.Value));
         elsif Objects.Is_Name (Item.Kind, "Tx") or else Objects.Is_Name (Item.Kind, "Ch") then
            Fill_Text (Walk, Item, To_String (F.Value));
         else
            Result := Invalid_Argument;
         end if;
      end;
   end loop;
   if Result = Success and then Lossy then
      Ask_For_Appearances;
   end if;
end Put_Fills;
