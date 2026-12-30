with Ada.Containers.Ordered_Maps;
with Pdflib.Internal.Document_State;

package body Pdflib.Page_Copies.Compactions is

   use type Internal.Objects.Object_Kind;
   use type Internal.Objects.Object_Number;
   use type Internal.Document_State.State_Access;
   use type Internal.Byte_Array_Access;

   package Objects renames Internal.Objects;

   --  An image a page draws, and the coarsest it is drawn anywhere, in pixels per inch: the pixels
   --  that use needs are what may not be lost.
   type Drawn is record
      Ref      : Objects.Reference;
      Coarsest : Long_Float := 0.0;
   end record;

   package Drawn_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Drawn);

   function To_Bytes (Text : String) return Byte_Array is
     (Byte_Array'[for C of Text => Byte (Character'Pos (C))]);

   --  Whether Dict's /Filter is absent or names only filters among Allowed, each written between spaces.
   function Filters_Among (Dict : Objects.Object; Allowed : String) return Boolean is
      Filter : constant Objects.Object := Objects.Get (Dict, "Filter");
      function Fits (Item : Objects.Object) return Boolean is
        (Objects.Kind (Item) = Objects.Name_Object
         and then (for some K in Allowed'First .. Allowed'Last - Objects.Name_Text (Item)'Length - 1 =>
                     Allowed (K .. K + Objects.Name_Text (Item)'Length + 1) = " " & Objects.Name_Text (Item) & " "));
   begin
      case Objects.Kind (Filter) is
         when Objects.Null_Object =>
            return True;
         when Objects.Name_Object =>
            return Fits (Filter);
         when Objects.Array_Object =>
            return (for all I in 1 .. Objects.Length (Filter) => Fits (Objects.Element (Filter, I)));
         when others =>
            return False;
      end case;
   end Filters_Among;

   --  Dict without the keys named in Dropped, each written between spaces, with Added after it.
   function Rebuilt (Dict : Objects.Object; Dropped : String; Added : Objects.Object) return Objects.Object is
      Builder : Objects.Dictionary_Builder;
      Fresh   : Boolean;
      Made    : Objects.Object;
   begin
      for I in 1 .. Objects.Length (Dict) loop
         declare
            Key : constant String := Objects.Key_At (Dict, I);
         begin
            if (for all K in Dropped'First .. Dropped'Last - Key'Length - 1 =>
                  Dropped (K .. K + Key'Length + 1) /= " " & Key & " ")
            then
               Builder.Insert (Key, Objects.Value_At (Dict, I), Fresh);
            end if;
         end;
      end loop;
      for I in 1 .. Objects.Length (Added) loop
         Builder.Insert (Objects.Key_At (Added, I), Objects.Value_At (Added, I), Fresh);
      end loop;
      Builder.Finish (Made);
      return Made;
   end Rebuilt;

   procedure Write
     (Doc      : Documents.Document;
      Settings : Options;
      Emit     : not null access procedure (Data : Byte_Array);
      Result   : out Status;
      Done     : out Report;
      Cancel   : Cancellation.Token_Access := null;
      Protect  : access constant Security.Protection := null) is separate;

end Pdflib.Page_Copies.Compactions;
