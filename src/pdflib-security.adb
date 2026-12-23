with Interfaces;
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

end Pdflib.Security;
