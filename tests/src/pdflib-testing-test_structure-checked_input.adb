with Ada.Streams;
with CryptoLib.Hashes;
with Pdflib.Cancellation;
with Pdflib.Inputs;

separate (Pdflib.Testing.Test_Structure)
procedure Checked_Input (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   function Large return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, Catalog);
      W.Object (2, Pages);
      W.Object (3, "(" & String'(1 .. 9000 => ' ') & ")");
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      return W.Bytes;
   end Large;
   Data : constant Byte_Array := Large;
   Expected : constant Documents.Source_Digest :=
     [for B of CryptoLib.Hashes.SHA256 ([for C of Data => Ada.Streams.Stream_Element (C)]) => Byte (B)];
   type Test_Reader is new Inputs.Reader with record
      Live : Boolean := True;
      Fail_Read : Boolean := False;
      Change_On_Read : Boolean := False;
      Size : Byte_Count := Data'Length;
   end record;
   overriding function Length (Item : Test_Reader) return Byte_Count is (Item.Size);
   overriding function Current (Item : Test_Reader) return Boolean is (Item.Live);
   overriding procedure Read_At
     (Item : in out Test_Reader; Offset : Byte_Count; Buffer : out Byte_Array; OK : out Boolean)
   is
      First : constant Positive := Data'First + Natural (Offset);
   begin
      Assert (Buffer'Length in 1 .. 65_536 and then First + Buffer'Length - 1 <= Data'Last, "read bounds");
      Buffer := Data (First .. First + Buffer'Length - 1);
      OK := Item.Live and then not Item.Fail_Read;
      if Item.Change_On_Read then
         Item.Live := False;
      end if;
   end Read_At;

   Source : aliased Test_Reader;
   Ctx : Contexts.Context;
   Doc : Documents.Document;
   R : Status;
   D : Documents.Source_Digest;
   Zero : constant Documents.Source_Digest := [others => 0];
   Stop : aliased Cancellation.Token;
   procedure Open is
   begin
      Doc.Open_Source (Source'Unchecked_Access, Ctx, R, Repair => False);
   end Open;
begin
   Doc.Fingerprint (D, R);
   Assert (R = Invalid_State and then D = Zero and then not Doc.Source_Current, "closed");
   Ctx.Create (Result => R);
   Assert (R = Success, "context");
   Source.Size := Limits.Default_Profile.Input_File_Bytes + 1;
   Open;
   Assert (R = Resource_Limit_Exceeded and then not Doc.Is_Open, "size limit");
   Source.Size := Data'Length;
   Source.Live := False;
   Open;
   Assert (R = IO_Error and then not Doc.Is_Open, "stale at open");
   Source.Live := True;
   Open;
   Assert (R = Success and then Doc.Source_Current, "open");
   Doc.Fingerprint (D, R);
   Assert (R = Success and then D = Expected, "digest");
   Cancellation.Request (Stop);
   Doc.Fingerprint (D, R, Stop'Unchecked_Access);
   Assert (R = Cancelled and then D = Zero, "cancel");
   Source.Fail_Read := True;
   Doc.Fingerprint (D, R);
   Assert (R = IO_Error and then D = Zero, "short read");
   Source.Fail_Read := False;
   Source.Change_On_Read := True;
   Doc.Fingerprint (D, R);
   Assert (R = IO_Error and then D = Zero and then not Doc.Source_Current, "change during read");
   Doc.Fingerprint (D, R);
   Assert (R = IO_Error and then D = Zero, "stale at query");
   Doc.Close;
   Doc.Open_Memory (Data, Ctx, R);
   Assert (R = Success and then Doc.Source_Current, "owned bytes");
   Doc.Fingerprint (D, R);
   Assert (R = Success and then D = Expected, "memory digest");
   Doc.Close;
   Doc.Open_File (Fixture_Dir & "/structure/minimal_classic.pdf", Ctx, R);
   Assert (R = Success and then not Doc.Source_Current, "untracked");
   Doc.Fingerprint (D, R);
   Assert (R = Invalid_State and then D = Zero, "untracked digest refused");
end Checked_Input;
