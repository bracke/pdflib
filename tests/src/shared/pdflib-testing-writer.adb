with Ada.Strings.Fixed;

package body Pdflib.Testing.Writer is

   use Ada.Strings.Unbounded;

   LF : constant Character := Character'Val (10);
   CR : constant Character := Character'Val (13);

   function Img (Value : Long_Long_Integer) return String is
      S : constant String := Long_Long_Integer'Image (Value);
   begin
      return (if S (S'First) = ' ' then S (S'First + 1 .. S'Last) else S);
   end Img;

   function Pad (Value : Natural; Width : Positive := 10) return String is
      S : constant String := Img (Long_Long_Integer (Value));
   begin
      return [1 .. Width - S'Length => '0'] & S;
   end Pad;

   procedure Raw (W : in out Writer; Text : String) is
   begin
      Append (W.Data, Text);
   end Raw;

   function Position (W : Writer) return Natural is (Length (W.Data));

   procedure Header (W : in out Writer; Version : String := "1.7") is
   begin
      Raw (W, "%PDF-" & Version & LF & "%" & Character'Val (16#E2#) & Character'Val (16#E3#)
           & Character'Val (16#CF#) & Character'Val (16#D3#) & LF);
   end Header;

   procedure Record_Entry (W : in out Writer; Number : Natural; Value : Entry_Value) is
   begin
      W.Pending.Include (Number, Value);
      W.All_Seen.Include (Number, Value);
   end Record_Entry;

   procedure Mark_Free (W : in out Writer; Number : Natural; Generation : Natural := 0) is
   begin
      Record_Entry (W, Number, (What => Free, Generation => Generation, others => 0));
   end Mark_Free;

   procedure Mark_Offset (W : in out Writer; Number : Positive; Offset : Natural; Generation : Natural := 0) is
   begin
      Record_Entry (W, Number, (What => In_Use, Offset => Offset, Generation => Generation, others => 0));
   end Mark_Offset;

   procedure Mark_Compressed (W : in out Writer; Number : Positive; Container : Positive; Index : Natural) is
   begin
      Record_Entry (W, Number, (What => Compressed, Container => Container, Index => Index, others => 0));
   end Mark_Compressed;

   procedure Object (W : in out Writer; Number : Positive; Body_Text : String; Generation : Natural := 0) is
   begin
      Mark_Offset (W, Number, Position (W), Generation);
      Raw (W, Img (Long_Long_Integer (Number)) & " " & Img (Long_Long_Integer (Generation)) & " obj" & LF
           & Body_Text & LF & "endobj" & LF);
   end Object;

   procedure Stream (W : in out Writer; Number : Positive; Dict : String; Data : String; Generation : Natural := 0)
   is
   begin
      Object (W, Number, "<< " & Dict & " /Length " & Img (Long_Long_Integer (Data'Length)) & " >>" & LF
              & "stream" & LF & Data & LF & "endstream", Generation);
   end Stream;

   procedure Object_Stream (W : in out Writer; Number : Positive; First_Member : Positive; Members : Member_List) is
      Head : Unbounded_String;
      Body_Text : Unbounded_String;
   begin
      for K in Members'Range loop
         Append (Head, Img (Long_Long_Integer (First_Member + K - Members'First)) & " "
                 & Img (Long_Long_Integer (Length (Body_Text))) & " ");
         Append (Body_Text, Members (K).all & " ");
      end loop;
      Stream (W, Number, "/Type /ObjStm /N " & Img (Long_Long_Integer (Members'Length)) & " /First "
              & Img (Long_Long_Integer (Length (Head))), To_String (Head) & To_String (Body_Text));
      for K in Members'Range loop
         Mark_Compressed (W, First_Member + K - Members'First, Number, K - Members'First);
      end loop;
   end Object_Stream;

   procedure Trailer_Tail (W : in out Writer; Offset : Natural) is
   begin
      Raw (W, "startxref" & LF & Img (Long_Long_Integer (Offset)) & LF & "%%EOF" & LF);
   end Trailer_Tail;

   procedure Classic_Xref (W : in out Writer; Trailer : String; With_Eof : Boolean := True) is
      use Entry_Maps;
      Start : constant Natural := Position (W);
      C     : Cursor;
   begin
      if W.Sections = 0 and then not W.Pending.Contains (0) then
         W.Pending.Include (0, (What => Free, Generation => 65_535, others => 0));
      end if;
      Raw (W, "xref" & LF);
      C := W.Pending.First;
      while Has_Element (C) loop
         declare
            First : constant Natural := Key (C);
            Run   : Natural := 1;
            D     : Cursor := Next (C);
         begin
            while Has_Element (D) and then Key (D) = First + Run loop
               Run := Run + 1;
               D := Next (D);
            end loop;
            Raw (W, Img (Long_Long_Integer (First)) & " " & Img (Long_Long_Integer (Run)) & LF);
            for K in 1 .. Run loop
               declare
                  V : constant Entry_Value := Element (C);
               begin
                  case V.What is
                     when In_Use =>
                        Raw (W, Pad (V.Offset) & " " & Pad (V.Generation, 5) & " n" & CR & LF);
                     when Free | Compressed =>
                        Raw (W, Pad (0) & " " & Pad (V.Generation, 5) & " f" & CR & LF);
                  end case;
               end;
               C := Next (C);
            end loop;
         end;
      end loop;
      Raw (W, "trailer" & LF & Trailer & LF);
      W.Pending.Clear;
      W.Sections := W.Sections + 1;
      W.Last := Start;
      if With_Eof then
         Trailer_Tail (W, Start);
      end if;
   end Classic_Xref;

   procedure Stream_Xref
     (W : in out Writer; Number : Positive; Extra : String; Width_1 : Natural := 1; Width_2 : Natural := 4;
      Width_3 : Natural := 2; With_Eof : Boolean := True; Include_Zero : Boolean := True)
   is
      use Entry_Maps;
      Start : constant Natural := Position (W);
      Rows  : Unbounded_String;
      Index : Unbounded_String;
      C     : Cursor;

      function Field (Value : Natural; Width : Natural) return String is
         Result : String (1 .. Width);
         V      : Natural := Value;
      begin
         for K in reverse Result'Range loop
            Result (K) := Character'Val (V mod 256);
            V := V / 256;
         end loop;
         return Result;
      end Field;
   begin
      Mark_Offset (W, Number, Start);
      if Include_Zero and then W.Sections = 0 and then not W.Pending.Contains (0) then
         W.Pending.Include (0, (What => Free, Generation => 65_535, others => 0));
      end if;
      C := W.Pending.First;
      while Has_Element (C) loop
         declare
            First : constant Natural := Key (C);
            Run   : Natural := 1;
            D     : Cursor := Next (C);
         begin
            while Has_Element (D) and then Key (D) = First + Run loop
               Run := Run + 1;
               D := Next (D);
            end loop;
            Append (Index, Img (Long_Long_Integer (First)) & " " & Img (Long_Long_Integer (Run)) & " ");
            for K in 1 .. Run loop
               declare
                  V : constant Entry_Value := Element (C);
               begin
                  case V.What is
                     when Free =>
                        Append (Rows, Field (0, Width_1) & Field (0, Width_2) & Field (V.Generation, Width_3));
                     when In_Use =>
                        Append (Rows, Field (1, Width_1) & Field (V.Offset, Width_2) & Field (V.Generation, Width_3));
                     when Compressed =>
                        Append (Rows, Field (2, Width_1) & Field (V.Container, Width_2) & Field (V.Index, Width_3));
                  end case;
               end;
               C := Next (C);
            end loop;
         end;
      end loop;
      W.Pending.Clear;
      declare
         Size : constant Natural := (if W.All_Seen.Is_Empty then 1 else W.All_Seen.Last_Key + 1);
      begin
         Raw (W, Img (Long_Long_Integer (Number)) & " 0 obj" & LF & "<< /Type /XRef /Size "
              & Img (Long_Long_Integer (Size)) & " /W [" & Img (Long_Long_Integer (Width_1)) & " "
              & Img (Long_Long_Integer (Width_2)) & " " & Img (Long_Long_Integer (Width_3)) & "] /Index ["
              & To_String (Index) & "] " & Extra & " /Length " & Img (Long_Long_Integer (Length (Rows))) & " >>"
              & LF & "stream" & LF & To_String (Rows) & LF & "endstream" & LF & "endobj" & LF);
      end;
      W.Sections := W.Sections + 1;
      W.Last := Start;
      if With_Eof then
         Trailer_Tail (W, Start);
      end if;
   end Stream_Xref;

   function Last_Xref (W : Writer) return Natural is (W.Last);

   function Offset_Of (W : Writer; Number : Positive) return Natural is (W.All_Seen.Element (Number).Offset);

   procedure Drop_Pending (W : in out Writer) is
   begin
      W.Pending.Clear;
   end Drop_Pending;

   function Text (W : Writer) return String is (To_String (W.Data));

   function Bytes (W : Writer) return Byte_Array is
      S      : constant String := Text (W);
      Result : Byte_Array (1 .. S'Length);
   begin
      for K in S'Range loop
         Result (K - S'First + 1) := Character'Pos (S (K));
      end loop;
      return Result;
   end Bytes;

   procedure Patch (W : in out Writer; From : String; To : String) is
      S   : constant String := Text (W);
      Pos : constant Natural := Ada.Strings.Fixed.Index (S, From);
   begin
      if Pos = 0 then
         raise Program_Error with "patch target not found: " & From;
      end if;
      Replace_Slice (W.Data, Pos, Pos + From'Length - 1, To);
   end Patch;

end Pdflib.Testing.Writer;
