with Ada.Unchecked_Deallocation;
with CryptoLib.Secure_Wipe;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Security;
with Pdflib.Internal.Sources;

package body Pdflib.Security is

   use type Interfaces.Unsigned_32;

   package Inner renames Pdflib.Internal.Security;

   function To_Cipher (Which : Inner.Method) return Cipher is
     (case Which is
         when Inner.RC4     => RC4,
         when Inner.AES_128 => AES_128,
         when Inner.AES_256 => AES_256,
         when others        => None);

   function Info (Doc : Documents.Document) return Security_Info is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Guard : constant not null access Inner.Handler := Internal.Sources.Security (State.Store.Source);
   begin
      if not Guard.Active then
         return (others => <>);
      end if;
      declare
         P     : constant Interfaces.Unsigned_32 := Guard.Permission_Bits;
         Rev   : constant Natural := Guard.Revision;
         function Bit (N : Positive) return Boolean is ((P and Interfaces.Shift_Left (1, N - 1)) /= 0);
         Print  : constant Boolean := Bit (3);
         Modify : constant Boolean := Bit (4);
         Copy   : constant Boolean := Bit (5);
         Notes  : constant Boolean := Bit (6);
      begin
         return
           (Encrypted          => True,
            Revision           => Rev,
            Strings            => To_Cipher (Guard.String_Method),
            Streams            => To_Cipher (Guard.Default_Stream_Method),
            Key_Bits           => Guard.Key_Bits,
            Owner_Access       => Guard.Owner_Access,
            Metadata_Encrypted => Guard.Metadata_Encrypted,
            Allowed            =>
              (Print                     => Print,
               Print_High_Quality        => (if Rev >= 3 then Print and then Bit (12) else Print),
               Modify                    => Modify,
               Copy                      => Copy,
               Annotate                  => Notes,
               Fill_Forms                => (if Rev >= 3 then Bit (9) or else Notes else Notes),
               Extract_For_Accessibility => (if Rev >= 3 then Bit (10) or else Copy else Copy),
               Assemble                  => (if Rev >= 3 then Bit (11) or else Modify else Modify)));
      end;
   end Info;

   procedure Free is new Ada.Unchecked_Deallocation (String, Password_Access);

   --  Wipes and frees a password.
   procedure Drop (Item : in out Password_Access) is
   begin
      if Item /= null then
         if Item'Length > 0 then
            CryptoLib.Secure_Wipe.Wipe (Item.all'Address, Item'Length);
         end if;
         Free (Item);
      end if;
   end Drop;

   function Is_Set (Item : Protection) return Boolean is (Item.Set);

   procedure Protect
     (Item           : in out Protection;
      User_Password  : String;
      Owner_Password : String;
      Allowed        : Permissions := (others => True))
   is
   begin
      Clear (Item);
      Item.User := new String'(User_Password);
      Item.Owner := new String'(Owner_Password);
      Item.Granted := Allowed;
      Item.Set := True;
   end Protect;

   procedure Clear (Item : in out Protection) is
   begin
      Drop (Item.User);
      Drop (Item.Owner);
      Item.Granted := (others => True);
      Item.Set := False;
   end Clear;

   function User_Password (Item : Protection) return String is
     (if Item.Set then Item.User.all else "");

   function Owner_Password (Item : Protection) return String is
     (if Item.Set then Item.Owner.all else "");

   function Allowed (Item : Protection) return Permissions is
     (if Item.Set then Item.Granted else (others => True));

   function Permission_Flags (Allowed : Permissions) return Interfaces.Unsigned_32 is
      Bits : Interfaces.Unsigned_32 := 0;
      procedure Bit (On : Boolean; N : Positive) is
      begin
         if On then
            Bits := Bits or Interfaces.Shift_Left (1, N - 1);
         end if;
      end Bit;
   begin
      Bit (Allowed.Print, 3);
      Bit (Allowed.Modify, 4);
      Bit (Allowed.Copy, 5);
      Bit (Allowed.Annotate, 6);
      Bit (Allowed.Fill_Forms, 9);
      Bit (Allowed.Extract_For_Accessibility, 10);
      Bit (Allowed.Assemble, 11);
      Bit (Allowed.Print and then Allowed.Print_High_Quality, 12);
      return Bits;
   end Permission_Flags;

   overriding procedure Finalize (Item : in out Protection) is
   begin
      Clear (Item);
   end Finalize;

end Pdflib.Security;
