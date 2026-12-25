with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Name_Trees;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;
with Pdflib.Metadata;

package body Pdflib.Forms is

   use type Internal.Objects.Object_Kind;

   package Objects renames Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");


   function Length (List : Field_List) return Natural is (Natural (List.Fields.Length));

   function Element (List : Field_List; Index : Positive) return Field_Info is (List.Fields (Index));

   function Length (List : Widget_List) return Natural is (Natural (List.Widgets.Length));

   function Element (List : Widget_List; Index : Positive) return Widget_Info is (List.Widgets (Index));

   function Option (List : Widget_List; Index : Positive; Item : Positive) return Choice_Option is
     (List.Options (List.First (Index) + Item - 1));

   function Value_Item (List : Field_List; Index : Positive; Item : Positive) return Unbounded_Wide_Wide_String is
     (List.Items (List.First (Index) + Item - 1));

   function Latin_1 (Text : String) return Unbounded_Wide_Wide_String is
      Result : Unbounded_Wide_Wide_String;
   begin
      for C of Text loop
         Append (Result, Wide_Wide_Character'Val (Character'Pos (C)));
      end loop;
      return Result;
   end Latin_1;

   procedure Get_Fields
     (Doc      : Documents.Document;
      Form     : out Form_Info;
      Fields   : out Field_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op     : aliased Internal.Budgets.Operation;
      Budget : Internal.Name_Trees.Entry_Budget;
   begin
      Form := (others => <>);
      Fields := (others => <>);
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk    : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Root    : Objects.Object;
         Visited : Number_Sets.Set;

         --  Inherited attributes.
         type Inherited is record
            Kind     : Objects.Object;
            Flags    : Objects.Object;
            Value    : Objects.Object;
            Default  : Objects.Object;
         end record;

         function Own (Dict : Objects.Object; Key : String; Above : Objects.Object) return Objects.Object is
           (if Objects.Has_Key (Dict, Key) then Objects.Get (Dict, Key) else Above);

         --  Converts a value; list items go to Fields.Items.
         procedure Convert (Raw : Objects.Object; Password : Boolean; Value : out Field_Value) is
            Item : Objects.Object;
         begin
            Value := (others => <>);
            Walk.Direct (Raw, Item, Result);
            if Result /= Success or else Objects.Is_Null (Item) then
               return;
            end if;
            if Password then
               Value.Kind := Withheld;
            elsif Objects.Kind (Item) = Objects.String_Object then
               Value.Kind := Text_Value;
               Value.Text := Metadata.Decode_Text (Objects.Bytes (Item)).Text;
            elsif Objects.Kind (Item) = Objects.Name_Object then
               Value.Kind := Name_Value;
               Value.Text := Latin_1 (Objects.Name_Text (Item));
            elsif Objects.Kind (Item) = Objects.Array_Object then
               Value.Kind := List_Value;
               for K in 1 .. Objects.Length (Item) loop
                  declare
                     Element : Objects.Object;
                  begin
                     Walk.Direct (Objects.Element (Item, K), Element, Result);
                     if Result /= Success then
                        return;
                     end if;
                     if Objects.Kind (Element) = Objects.String_Object then
                        Fields.Items.Append (Metadata.Decode_Text (Objects.Bytes (Element)).Text);
                        Value.Items := Value.Items + 1;
                     elsif Objects.Kind (Element) = Objects.Name_Object then
                        Fields.Items.Append (Latin_1 (Objects.Name_Text (Element)));
                        Value.Items := Value.Items + 1;
                     end if;
                  end;
               end loop;
            else
               Value.Kind := Other_Value;
            end if;
         end Convert;

         --  The field type named by Kind.
         function Type_Of (Kind : Objects.Object) return Field_Kind is
           (if Objects.Is_Name (Kind, "Btn") then Button elsif Objects.Is_Name (Kind, "Tx") then Text
            elsif Objects.Is_Name (Kind, "Ch") then Choice
            elsif Objects.Is_Name (Kind, "Sig") then Signature else No_Type);

         --  Sets Info's flags and the flag booleans from the resolved /Ff value.
         procedure Set_Flags (Info : in out Field_Info; Flags : Objects.Object) is
         begin
            if Objects.Kind (Flags) = Objects.Integer_Object and then Objects.Integer_Value (Flags) >= 0 then
               Info.Flags := Objects.Integer_Value (Flags) mod 2 ** 32;
            end if;
            Info.Read_Only := Info.Flags mod 2 = 1;
            Info.Required := (Info.Flags / 2) mod 2 = 1;
            Info.No_Export := (Info.Flags / 4) mod 2 = 1;
            Info.Password := Info.Kind = Text and then (Info.Flags / Password_Flag) mod 2 = 1;
         end Set_Flags;

         --  Marks the indirect object Ref as visited; False (with a warning, Result Success) when it already was.
         function Enter (Ref : Objects.Object) return Boolean is
         begin
            if Objects.Kind (Ref) = Objects.Reference_Object then
               if Visited.Contains (Objects.Reference_Value (Ref).Number) then
                  Op.Messages.Add
                    (Diag.Object_Cycle, Diag.Warning, Long_Long_Integer (Objects.Reference_Value (Ref).Number));
                  Result := Success;
                  return False;
               end if;
               Visited.Insert (Objects.Reference_Value (Ref).Number);
            end if;
            return True;
         end Enter;

         --  Resolves the field dictionary's /T, field type, flags and /Kids into Name, Kind, Flags and Kids.
         procedure Resolve_Entries
           (Dict : Objects.Object; Here : Inherited; Name, Kind, Flags, Kids : out Objects.Object) is
         begin
            Walk.Direct (Objects.Get (Dict, "T"), Name, Result);
            if Result = Success then
               Walk.Direct (Here.Kind, Kind, Result);
            end if;
            if Result = Success then
               Walk.Direct (Here.Flags, Flags, Result);
            end if;
            if Result = Success then
               Walk.Direct (Objects.Get (Dict, "Kids"), Kids, Result);
            end if;
         end Resolve_Entries;

         --  Sets Info's value, signed state and default value from the inherited attributes Here.
         procedure Set_Values (Info : in out Field_Info; Here : Inherited) is
         begin
            Convert (Here.Value, Info.Password, Info.Value);
            if Result /= Success then
               return;
            end if;
            if Info.Kind = Signature then
               declare
                  Signature_Value : Objects.Object;
               begin
                  Walk.Direct (Here.Value, Signature_Value, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Info.Signed := Objects.Kind (Signature_Value) = Objects.Dictionary_Object;
               end;
            end if;
            --  Default values never carry list items here.
            declare
               Default : Field_Value;
               Before  : constant Natural := Natural (Fields.Items.Length);
            begin
               Convert (Here.Default, Info.Password, Default);
               if Result /= Success then
                  return;
               end if;
               Fields.Items.Set_Length (Ada.Containers.Count_Type (Before));
               Default.Items := 0;
               Info.Default_Value := Default;
            end;
         end Set_Values;

         procedure Field
           (Ref : Objects.Object; Parent : Natural; Level : Positive; Prefix : Unbounded_Wide_Wide_String;
            Above : Inherited)
         is
            Dict     : Objects.Object;
            Name     : Objects.Object;
            Kids     : Objects.Object;
            Info     : Field_Info;
            Here     : Inherited;
            Kind     : Objects.Object;
            Flags    : Objects.Object;
            Position : Positive;

            --  Walks the /Kids array: widget annotations count to this field, the rest are child fields.
            procedure Walk_Kids is
            begin
               for K in 1 .. Objects.Length (Kids) loop
                  declare
                     Kid : Objects.Object;
                  begin
                     Walk.Direct (Objects.Element (Kids, K), Kid, Result);
                     if Result /= Success then
                        return;
                     end if;
                     if Objects.Kind (Kid) = Objects.Dictionary_Object and then not Objects.Has_Key (Kid, "T")
                       and then not Objects.Has_Key (Kid, "Kids")
                     then
                        --  A widget annotation of this field.
                        Fields.Fields (Position).Widgets := Fields.Fields (Position).Widgets + 1;
                     else
                        Field (Objects.Element (Kids, K), Position, Level + 1, Info.Full_Name, Here);
                        if Result /= Success then
                           return;
                        end if;
                     end if;
                  end;
               end loop;
            end Walk_Kids;
         begin
            if Level > Natural (Op.Profile.Outline_Depth) then
               Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            if not Enter (Ref) then
               return;
            end if;
            Internal.Name_Trees.Count_Entry (Walk, Budget, Result);
            if Result = Success then
               Walk.Direct (Ref, Dict, Result);
            end if;
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Dict) /= Objects.Dictionary_Object then
               Op.Note (Diag.Object_Malformed, Diag.Warning);
               return;
            end if;
            Here := (Kind    => Own (Dict, "FT", Above.Kind),
                     Flags   => Own (Dict, "Ff", Above.Flags),
                     Value   => Own (Dict, "V", Above.Value),
                     Default => Own (Dict, "DV", Above.Default));
            Resolve_Entries (Dict, Here, Name, Kind, Flags, Kids);
            if Result /= Success then
               return;
            end if;
            Info.Parent := Parent;
            Info.Level := Level;
            Info.Full_Name := Prefix;
            if Objects.Kind (Name) = Objects.String_Object then
               Info.Partial_Name := Metadata.Decode_Text (Objects.Bytes (Name)).Text;
               if Length (Prefix) > 0 then
                  Append (Info.Full_Name, '.');
               end if;
               Append (Info.Full_Name, Info.Partial_Name);
            end if;
            Info.Kind := Type_Of (Kind);
            Set_Flags (Info, Flags);
            Fields.First.Append (Natural (Fields.Items.Length) + 1);
            Set_Values (Info, Here);
            if Result /= Success then
               return;
            end if;
            if Objects.Has_Key (Dict, "AA") then
               Op.Note (Diag.Active_Content_Present, Diag.Warning);
               Op.Messages.Flag (Diag.Active_Content_Ignored);
            end if;
            --  A field without kids is merged with its widget.
            if Objects.Kind (Kids) /= Objects.Array_Object then
               Info.Widgets := (if Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Widget") then 1 else 0);
            end if;
            Fields.Fields.Append (Info);
            Position := Natural (Fields.Fields.Length);
            if Objects.Kind (Kids) = Objects.Array_Object then
               Walk_Kids;
               if Result /= Success then
                  return;
               end if;
            end if;
            Result := Success;
         end Field;

         --  Reads /NeedAppearances, /SigFlags and the /Fields array of the form dictionary Root into Form and List.
         procedure Read_Form_Entries (List : out Objects.Object) is
            Flag : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Root, "NeedAppearances"), Flag, Result);
            if Result = Success then
               Form.Need_Appearances := Objects.Kind (Flag) = Objects.Boolean_Object
                 and then Objects.Boolean_Value (Flag);
               Walk.Direct (Objects.Get (Root, "SigFlags"), Flag, Result);
            end if;
            if Result = Success then
               if Objects.Kind (Flag) = Objects.Integer_Object and then Objects.Integer_Value (Flag) in 0 .. 3 then
                  Form.Signature_Flags := Natural (Objects.Integer_Value (Flag));
               end if;
               Walk.Direct (Objects.Get (Root, "Fields"), List, Result);
            end if;
         end Read_Form_Entries;

         List : Objects.Object;
      begin
         Walk.Direct (Objects.Get (State.Catalog, "AcroForm"), Root, Result);
         if Result /= Success or else Objects.Kind (Root) /= Objects.Dictionary_Object then
            if Result = Success and then not Objects.Is_Null (Root) then
               Op.Note (Diag.Object_Malformed, Diag.Warning);
            end if;
            Messages := Op.Messages.all;
            return;
         end if;
         Form.Present := True;
         Form.XFA := Objects.Has_Key (Root, "XFA");
         Form.Calculation_Order := Objects.Has_Key (Root, "CO");
         if Form.XFA then
            Op.Note (Diag.Active_Content_Present, Diag.Warning);
            Op.Messages.Flag (Diag.Active_Content_Ignored);
         end if;
         Read_Form_Entries (List);
         if Result = Success and then Objects.Kind (List) = Objects.Array_Object then
            for K in 1 .. Objects.Length (List) loop
               Field (Objects.Element (List, K), 0, 1, Null_Unbounded_Wide_Wide_String,
                      (others => Objects.Null_Value));
               exit when Result /= Success;
            end loop;
         end if;
         if Result /= Success then
            Fields := (others => <>);
         end if;
         Messages := Op.Messages.all;
      end;
   end Get_Fields;

   procedure Get_Widgets
     (Doc      : Documents.Document;
      Page     : Positive;
      Widgets  : out Widget_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null) is separate;

end Pdflib.Forms;
