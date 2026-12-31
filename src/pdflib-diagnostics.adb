with Ada.Characters.Handling;

package body Pdflib.Diagnostics is

   function Identifier (Value : Code) return String is
      Image : constant String := Ada.Characters.Handling.To_Lower (Code'Image (Value));
      Group : constant String :=
        (case Value is
            when No_Code .. Internal_Consistency => "general",
            when Source_Open_Failed .. Source_Too_Large => "source",
            when Header_Missing .. External_Stream_Rejected => "syntax",
            when Filter_Unknown .. Filter_Trailing_Data => "filter",
            when Catalog_Invalid .. Feature_Unsupported => "content",
            when Font_Invalid .. Transparency_Unsupported => "graphics",
            when Text_Unmapped .. Optional_Content_Unsupported => "navigation",
            when Active_Content_Present .. Signature_Present => "active",
            when Xref_Reconstructed .. Duplicate_Key_Repaired => "repair");
   begin
      return "pdf." & Group & "." & Image;
   end Identifier;

   procedure Set_Capacity (List : in out Diagnostic_List; Capacity : Positive) is
   begin
      List.Capacity := Capacity;
   end Set_Capacity;

   procedure Add (List : in out Diagnostic_List; Item : Diagnostic) is
   begin
      if Item.Level = Error and then not List.Has_Error then
         List.Has_Error := True;
         List.Primary := Item;
      end if;
      if Natural (List.Items.Length) < List.Capacity then
         List.Items.Append (Item);
      else
         List.Suppressed := (if List.Suppressed = Natural'Last then Natural'Last else List.Suppressed + 1);
      end if;
   end Add;

   procedure Add
     (List   : in out Diagnostic_List;
      Id     : Code;
      Level  : Severity;
      Offset : Long_Long_Integer := No_Value)
   is
      Item : Diagnostic;
   begin
      Item.Id := Id;
      Item.Level := Level;
      Item.Offset := Offset;
      List.Add (Item);
   end Add;

   procedure Flag (List : in out Diagnostic_List; Which : Quality_Flag) is
   begin
      List.Flags (Which) := True;
   end Flag;

   function Length (List : Diagnostic_List) return Natural is (Natural (List.Items.Length));

   function Element (List : Diagnostic_List; Index : Positive) return Diagnostic is (List.Items (Index));

   function Suppressed (List : Diagnostic_List) return Natural is (List.Suppressed);

   function Has_Error (List : Diagnostic_List) return Boolean is (List.Has_Error);

   function Primary_Failure (List : Diagnostic_List) return Diagnostic is
     (if List.Has_Error then List.Primary else (others => <>));

   function Contains (List : Diagnostic_List; Id : Code) return Boolean is
   begin
      for Item of List.Items loop
         if Item.Id = Id then
            return True;
         end if;
      end loop;
      return List.Has_Error and then List.Primary.Id = Id;
   end Contains;

   function Flags (List : Diagnostic_List) return Quality_Flags is (List.Flags);

   procedure Clear (List : in out Diagnostic_List) is
   begin
      List.Items.Clear;
      List.Suppressed := 0;
      List.Has_Error := False;
      List.Primary := (others => <>);
      List.Flags := No_Flags;
   end Clear;

   procedure Append (Target : in out Diagnostic_List; Source : Diagnostic_List) is
   begin
      for Item of Source.Items loop
         Target.Add (Item);
      end loop;
      if Source.Has_Error and then not Target.Has_Error then
         Target.Has_Error := True;
         Target.Primary := Source.Primary;
      end if;
      for F in Quality_Flag loop
         if Source.Flags (F) then
            Target.Flags (F) := True;
         end if;
      end loop;
      Target.Suppressed :=
        (if Natural'Last - Target.Suppressed < Source.Suppressed then Natural'Last
         else Target.Suppressed + Source.Suppressed);
   end Append;

end Pdflib.Diagnostics;
