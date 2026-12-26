with Ada.Strings.Fixed;
with Pdflib.Geometry;

package body Pdflib.Internal.Object_Writer is

   use type Objects.Object_Kind;

   Digits_Of : constant String := "0123456789ABCDEF";

   procedure Put (Item : in out Output; Text : String) is
      Data : constant Byte_Array (1 .. Text'Length) :=
        [for I in 1 .. Text'Length => Character'Pos (Text (Text'First + I - 1))];
   begin
      Item.Put (Data);
   end Put;

   procedure Put (Item : in out Output; Data : Byte_Array) is
   begin
      if Item.Result = Success and then Data'Length > 0 then
         Item.Into.Append (Data, Item.Result);
      end if;
   end Put;

   procedure Put_Integer (Item : in out Output; Value : Long_Long_Integer) is
   begin
      Item.Put (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left));
   end Put_Integer;

   procedure Put_Real (Item : in out Output; Value : Long_Float) is
      Scale : constant := 100_000;
   begin
      if not Geometry.Is_Finite (Value) or else abs Value >= 1.0E12 then
         if Item.Result = Success then
            Item.Result := Invalid_Argument;
         end if;
         return;
      end if;
      declare
         Scaled : constant Long_Long_Integer :=
           Long_Long_Integer (Long_Float'Rounding (abs Value * Long_Float (Scale)));
         Whole : constant Long_Long_Integer := Scaled / Scale;
         Part : Long_Long_Integer := Scaled mod Scale;
         Places : Natural := 5;
      begin
         if Value < 0.0 and then Scaled /= 0 then
            Item.Put ("-");
         end if;
         Item.Put_Integer (Whole);
         if Part /= 0 then
            while Part mod 10 = 0 loop
               Part := Part / 10;
               Places := Places - 1;
            end loop;
            declare
               Text : constant String := Ada.Strings.Fixed.Trim (Part'Image, Ada.Strings.Left);
            begin
               Item.Put ("." & [1 .. Places - Text'Length => '0'] & Text);
            end;
         end if;
      end;
   end Put_Real;

   procedure Put_Name (Item : in out Output; Name : String) is
   begin
      Item.Put ("/");
      for C of Name loop
         if C in '!' .. '~' and then C not in '#' | '%' | '(' | ')' | '<' | '>' | '[' | ']' | '{' | '}' | '/' then
            Item.Put (String'(1 => C));
         else
            Item.Put ("#" & Digits_Of (Character'Pos (C) / 16 + 1) & Digits_Of (Character'Pos (C) mod 16 + 1));
         end if;
      end loop;
   end Put_Name;

   procedure Put_Clear_Hex (Item : in out Output; Data : Byte_Array) is
   begin
      Item.Put ("<");
      for B of Data loop
         Item.Put (Digits_Of (Natural (B) / 16 + 1) & Digits_Of (Natural (B) mod 16 + 1));
      end loop;
      Item.Put (">");
   end Put_Clear_Hex;

   --  Data as the output writes it: encrypted with Which inside an object of an encrypting output.
   procedure Seal
     (Item : in out Output; Which : Security.Method; Data : Byte_Array;
      Write : not null access procedure (Item : in out Output; Data : Byte_Array))
   is
      use type Security.Method;
      use type Objects.Object_Number;
   begin
      if Item.Guard = null or else Item.Number = 0 or else Which = Security.Identity then
         Write (Item, Data);
      elsif Which = Security.Unsupported then
         if Item.Result = Success then
            Item.Result := Unsupported_Feature;
         end if;
      elsif Item.Result = Success then
         declare
            Sealed : Byte_Array (1 .. Security.Sealed_Length (Which, Data'Length));
            Code : Status;
         begin
            Item.Guard.Encrypt (Item.Work.all, Which, Item.Number, Item.Generation, Data, Sealed, Code);
            if Code /= Success then
               Item.Result := Code;
               return;
            end if;
            Write (Item, Sealed);
         end;
      end if;
   end Seal;

   procedure Put_Hex (Item : in out Output; Data : Byte_Array) is
   begin
      Seal (Item, (if Item.Guard = null then Security.Identity else Item.Guard.String_Method), Data,
            Put_Clear_Hex'Access);
   end Put_Hex;

   procedure Put_Stream_Data (Item : in out Output; Data : Byte_Array) is
      procedure Put_Body (Item : in out Output; Data : Byte_Array) is
      begin
         Item.Put ("/Length ");
         Item.Put_Integer (Long_Long_Integer (Data'Length));
         Item.Put (">>" & ASCII.LF & "stream" & ASCII.LF);
         Item.Put (Data);
         Item.Put (ASCII.LF & "endstream");
      end Put_Body;
   begin
      Seal (Item, (if Item.Guard = null then Security.Identity else Item.Guard.Default_Stream_Method), Data,
            Put_Body'Access);
   end Put_Stream_Data;

   procedure Put_Stream_Data (Item : in out Output; Text : String) is
   begin
      Item.Put_Stream_Data (Byte_Array'[for C of Text => Character'Pos (C)]);
   end Put_Stream_Data;

   procedure Put_Object (Item : in out Output; Value : Objects.Object; Depth : Natural := 0) is
      Kind : constant Objects.Object_Kind := Objects.Kind (Value);
   begin
      if Depth > 64 or else Kind = Objects.Stream_Object then
         if Item.Result = Success then
            Item.Result := Invalid_Document;
         end if;
         return;
      end if;
      case Kind is
         when Objects.Null_Object => Item.Put ("null");
         when Objects.Boolean_Object => Item.Put (if Objects.Boolean_Value (Value) then "true" else "false");
         when Objects.Integer_Object => Item.Put_Integer (Objects.Integer_Value (Value));
         when Objects.Real_Object => Item.Put_Real (Objects.Real_Value (Value));
         when Objects.Name_Object => Item.Put_Name (Objects.Name_Text (Value));
         when Objects.String_Object => Item.Put_Hex (Objects.Bytes (Value));
         when Objects.Reference_Object =>
            declare
               Ref : constant Objects.Reference := Objects.Reference_Value (Value);
            begin
               Item.Put_Integer (Long_Long_Integer (Ref.Number));
               Item.Put (" ");
               Item.Put_Integer (Long_Long_Integer (Ref.Generation));
               Item.Put (" R");
            end;
         when Objects.Array_Object =>
            Item.Put ("[");
            for I in 1 .. Objects.Length (Value) loop
               Item.Put (if I > 1 then " " else "");
               Item.Put_Object (Objects.Element (Value, I), Depth + 1);
            end loop;
            Item.Put ("]");
         when Objects.Dictionary_Object =>
            Item.Put ("<<");
            for I in 1 .. Objects.Length (Value) loop
               Item.Put_Name (Objects.Key_At (Value, I));
               Item.Put (" ");
               Item.Put_Object (Objects.Value_At (Value, I), Depth + 1);
            end loop;
            Item.Put (">>");
         when Objects.Stream_Object => null;
      end case;
   end Put_Object;

end Pdflib.Internal.Object_Writer;
