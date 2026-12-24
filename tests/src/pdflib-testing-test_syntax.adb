with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Parser;
with Pdflib.Internal.Sources;
with Pdflib.Limits;
with Pdflib.Internal.Test_Support;

package body Pdflib.Testing.Test_Syntax is
   use AUnit.Assertions;
   use Pdflib.Internal.Test_Support;
   use type Pdflib.Internal.Lexer.Token_Kind;
   use type Pdflib.Internal.Objects.Object_Kind;
   use type Pdflib.Internal.Objects.Object;
   use type Pdflib.Internal.Objects.Object_Number;

   package Lex renames Pdflib.Internal.Lexer;
   package Obj renames Pdflib.Internal.Objects;
   package Parser renames Pdflib.Internal.Parser;
   package Diag renames Pdflib.Diagnostics;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P02 source, lexer, objects");
   end Name;

   LF : constant Character := Character'Val (10);
   CR : constant Character := Character'Val (13);

   --  Renders all tokens of a lexer as a canonical string, for comparison.
   function Token_Dump (Env : in out Environment) return String is
      Current : Lex.Token;
      R       : Status;
      Result  : String (1 .. 4_096);
      Last    : Natural := 0;

      procedure Put (S : String) is
      begin
         Result (Last + 1 .. Last + S'Length) := S;
         Last := Last + S'Length;
      end Put;
   begin
      loop
         Env.Lex.Next (Current, R);
         if R /= Success then
            Put ("ERR:" & R'Image);
            exit;
         end if;
         exit when Current.Kind = Lex.End_Of_Input;
         case Current.Kind is
            when Lex.Integer_Token => Put ("I" & Current.Integer'Image);
            when Lex.Real_Token => Put ("R" & Long_Long_Integer (Current.Real * 1000.0)'Image);
            when Lex.Name_Token => Put ("N[" & To_String (Env.Lex.Text) & "]");
            when Lex.String_Token => Put ("S[" & To_String (Env.Lex.Text) & "]");
            when Lex.Hex_String_Token => Put ("H[" & To_String (Env.Lex.Text) & "]");
            when Lex.Keyword_Token => Put ("K[" & To_String (Env.Lex.Text) & "]");
            when others => Put (Current.Kind'Image);
         end case;
         Put (";");
      end loop;
      return Result (1 .. Last);
   end Token_Dump;

   Sample : constant String :=
     "%PDF comment" & CR & LF
     & "<< /Type /Ex#41mple /A#20B 12 /N -3.5 /P .25 /Q +7 /R 4. >>" & LF
     & "(nested (paren) \(esc\) \n\r\t\b\f \\ \101\60\0603 line\" & CR & LF & "cont)" & CR
     & "(eol" & CR & LF & "crlf" & CR & "cr" & LF & "lf)"
     & "<48 65 6C 6c 6F7>"
     & "[1 2 R] % trailing comment" & LF & "true false null obj endobj";

   procedure File_And_Memory_Lex_Identically (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Memory_Env : Environment;
      File_Env   : Environment;
      R          : Status;
      Path       : constant String := Artifact_Dir & "/lexer sample ünïcødé.pdf";
   begin
      Setup (Memory_Env, Sample);
      Write_File (Path, Sample);
      Start (File_Env);
      File_Env.Source.Open_File (Path, Limits.Default_Profile.Input_File_Bytes, R);
      Assert (R = Success, "open file with non-ASCII UTF-8 name");
      File_Env.Lex.Initialize
        (File_Env.Source'Unchecked_Access, File_Env.Op'Unchecked_Access, 0, File_Env.Source.Length);
      declare
         From_Memory : constant String := Token_Dump (Memory_Env);
         From_File   : constant String := Token_Dump (File_Env);
         Expected    : constant String :=
           "DICTIONARY_OPEN;N[Type];N[ExAmple];N[A B];I 12;N[N];R-3500;N[P];R 250;N[Q];I 7;N[R];R 4000;"
           & "DICTIONARY_CLOSE;S[nested (paren) (esc) " & LF & CR & Character'Val (9) & Character'Val (8)
           & Character'Val (12) & " \ A003 linecont];S[eol" & LF & "crlf" & LF & "cr" & LF & "lf];"
           & "H[Hellop];ARRAY_OPEN;I 1;I 2;K[R];ARRAY_CLOSE;K[true];K[false];K[null];K[obj];K[endobj];";
      begin
         Assert (From_Memory = From_File, "file and memory sources lex differently");
         Assert (From_Memory = Expected, "token stream: " & From_Memory);
      end;
      Assert (File_Env.Source.Read_Count >= 1, "file read in chunks");
   end File_And_Memory_Lex_Identically;

   --  Parses Text as one object; returns status.
   function Parse (Text : String; Item : out Obj.Object; Profile : Limits.Limit_Profile := Limits.Default_Profile)
                   return Status
   is
      Env     : Environment;
      R       : Status;
      Charged : Byte_Count;
   begin
      Setup (Env, Text, Profile);
      Parser.Parse_Object (Env.Lex, Env.Op, Item, Charged, R);
      return R;
   end Parse;

   procedure Numbers_Are_Exact (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item : Obj.Object;
   begin
      Assert (Parse ("9223372036854775807", Item) = Success
              and then Obj.Integer_Value (Item) = Long_Long_Integer'Last, "max integer exact");
      Assert (Parse ("-9223372036854775807", Item) = Success
              and then Obj.Integer_Value (Item) = -Long_Long_Integer'Last, "negative integer exact");
      Assert (Parse ("9223372036854775808", Item) = Invalid_Document, "integer overflow accepted");
      Assert (Parse ("1e5", Item) = Invalid_Document, "exponent accepted");
      Assert (Parse ("1,5", Item) = Invalid_Document, "comma accepted");
      Assert (Parse ("--5", Item) = Invalid_Document, "double sign accepted");
      Assert (Parse ("1.2.3", Item) = Invalid_Document, "two periods accepted");
      Assert (Parse (".", Item) = Invalid_Document, "lone period accepted");
      Assert (Parse ("-.002", Item) = Success and then abs (Obj.Real_Value (Item) + 0.002) < 1.0E-12, "-.002");
      Assert (Parse ("0.1", Item) = Success and then Obj.Real_Value (Item) = 0.1, "0.1 decimal rounding");
      declare
         P : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         P.Numeric_Token_Bytes := 4;
         Assert (Parse ("12345", Item, P) = Resource_Limit_Exceeded, "numeric token limit");
      end;
   end Numbers_Are_Exact;

   procedure Malformed_Objects_Rejected (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item : Obj.Object;
   begin
      Assert (Parse ("<< /A 1 /A 2 >>", Item) = Invalid_Document, "duplicate key accepted");
      Assert (Parse ("<< /A >>", Item) = Invalid_Document, "missing value accepted");
      Assert (Parse ("<< 1 2 >>", Item) = Invalid_Document, "non-name key accepted");
      Assert (Parse ("<< /A 1", Item) = Invalid_Document, "unterminated dictionary accepted");
      Assert (Parse ("[1 2", Item) = Invalid_Document, "unterminated array accepted");
      Assert (Parse ("(abc", Item) = Invalid_Document, "unterminated string accepted");
      Assert (Parse ("<4G>", Item) = Invalid_Document, "invalid hex digit accepted");
      Assert (Parse ("/A#4", Item) = Invalid_Document, "short name escape accepted");
      Assert (Parse ("/A#00", Item) = Invalid_Document, "null byte in name accepted");
      Assert (Parse ("0 0 R", Item) = Invalid_Document, "object number 0 accepted");
      Assert (Parse ("5 70000 R", Item) = Invalid_Document, "generation overflow accepted");
      Assert (Parse ("8388608 0 R", Item) = Invalid_Document, "object number above limit accepted");
      Assert (Parse (")", Item) = Invalid_Document, "stray close paren accepted");
      Assert (Parse ("frobnicate", Item) = Invalid_Document, "unknown keyword as object accepted");
      Assert (Parse ("{", Item) = Invalid_Document, "brace accepted as object");
      Assert (Parse ("12 0 R", Item) = Success and then Obj.Kind (Item) = Obj.Reference_Object
              and then Obj.Reference_Value (Item).Number = 12, "valid reference");
      Assert (Parse ("12 0", Item) = Success and then Obj.Kind (Item) = Obj.Integer_Object
              and then Obj.Integer_Value (Item) = 12, "integer followed by integer is not a reference");
      Assert (Parse ("<< /A null >>", Item) = Success and then Obj.Has_Key (Item, "A")
              and then Obj.Is_Null (Obj.Get (Item, "A")) and then not Obj.Has_Key (Item, "B"),
              "explicit null distinct from missing key");
   end Malformed_Objects_Rejected;

   procedure Token_And_Depth_Limits (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item : Obj.Object;
      P    : Limits.Limit_Profile := Limits.Default_Profile;
      Deep : constant String (1 .. 70) := [others => '['];
   begin
      Assert (Parse (Deep, Item) = Resource_Limit_Exceeded, "nesting limit not enforced");
      P.Token_Bytes := 8;
      Assert (Parse ("(123456789)", Item, P) = Resource_Limit_Exceeded, "token limit on strings");
      Assert (Parse ("/ABCDEFGHIJ", Item, P) = Resource_Limit_Exceeded, "token limit on names");
      P := Limits.Default_Profile;
      P.Container_Entries := 3;
      Assert (Parse ("[1 2 3]", Item, P) = Success, "container at limit");
      Assert (Parse ("[1 2 3 4]", Item, P) = Resource_Limit_Exceeded, "array entries limit");
      Assert (Parse ("<< /A 1 /B 2 /C 3 /D 4 >>", Item, P) = Resource_Limit_Exceeded, "dictionary entries limit");
   end Token_And_Depth_Limits;

   procedure Dictionary_Semantics (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item  : Obj.Object;
      Other : Obj.Object;
   begin
      Assert (Parse ("<< /Z 1 /A [ (x) <78> /n ] /M << /K true >> >>", Item) = Success, "parse");
      Assert (Obj.Length (Item) = 3 and then Obj.Key_At (Item, 1) = "A" and then Obj.Key_At (Item, 3) = "Z",
              "deterministic key order");
      Assert (Obj.Kind (Obj.Get (Item, "A")) = Obj.Array_Object and then Obj.Length (Obj.Get (Item, "A")) = 3,
              "array value");
      Assert (Obj.Is_Hex (Obj.Element (Obj.Get (Item, "A"), 2)), "hex marker kept");
      Assert (Obj.Boolean_Value (Obj.Get (Obj.Get (Item, "M"), "K")), "nested dictionary");
      Assert (Parse ("<< /A [ (x) <78> /n ] /M << /K true >> /Z 1 >>", Other) = Success, "parse other");
      Assert (Item = Other, "structural equality independent of key order");
   end Dictionary_Semantics;

   --  Parses an indirect object at offset 0 of Text.
   function Parse_Indirect (Text : String; Item : out Obj.Object; Number : Obj.Object_Number := 1) return Status is
      Env     : Environment;
      R       : Status;
      Charged : Byte_Count;
      None    : Parser.No_Indirect_Lengths;
   begin
      Setup (Env, Text);
      Parser.Parse_Indirect (Env.Lex, Env.Op, (Number, 0), None, Item, Charged, R);
      return R;
   end Parse_Indirect;

   procedure Stream_Framing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item    : Obj.Object;
      --  The data contains bytes spelling endstream and endobj; /Length must win.
      Payload : constant String := "AB" & LF & "endstream" & LF & "endobj" & CR & LF & "Z";
      Good    : constant String :=
        "1 0 obj << /Length" & Payload'Length'Image & " >> stream" & CR & LF & Payload & LF & "endstream endobj";
   begin
      Assert (Parse_Indirect (Good, Item) = Success, "valid stream");
      Assert (Obj.Kind (Item) = Obj.Stream_Object, "kind");
      Assert (Obj.Stream_Offset (Item) = Byte_Count (Good'Length - Payload'Length - 17), "data offset");
      Assert (Obj.Stream_Length (Item) = Byte_Count (Payload'Length), "length honoured despite endstream bytes");
      Assert (Parse_Indirect ("1 0 obj << /Length 2 >> stream" & LF & "AB" & "endstream endobj", Item) = Success,
              "no EOL before endstream");
      Assert (Parse_Indirect ("1 0 obj << /Length 2 >> stream" & CR & "AB" & LF & "endstream endobj", Item)
              = Invalid_Document, "CR alone after stream keyword accepted");
      Assert (Parse_Indirect ("1 0 obj << /Length 2 >> stream AB" & LF & "endstream endobj", Item)
              = Invalid_Document, "space after stream keyword accepted");
      Assert (Parse_Indirect ("1 0 obj << /Length 4 >> stream" & LF & "AB" & LF & "endstream endobj", Item)
              = Invalid_Document, "length too long accepted");
      Assert (Parse_Indirect ("1 0 obj << /Length 1 >> stream" & LF & "AB" & LF & "endstream endobj", Item)
              = Invalid_Document, "length too short accepted");
      Assert (Parse_Indirect ("1 0 obj << /Length 999 >> stream" & LF & "AB" & LF & "endstream endobj", Item)
              = Invalid_Document, "length past end accepted");
      Assert (Parse_Indirect ("1 0 obj << /Length -1 >> stream" & LF & "AB" & LF & "endstream endobj", Item)
              = Invalid_Document, "negative length accepted");
      Assert (Parse_Indirect ("1 0 obj << >> stream" & LF & "AB" & LF & "endstream endobj", Item)
              = Invalid_Document, "missing length accepted");
      Assert (Parse_Indirect ("1 0 obj << /Length 2 >> stream" & LF & "AB" & LF & "endstream", Item)
              = Invalid_Document, "missing endobj accepted");
      Assert (Parse_Indirect ("1 0 obj << /Length 5 0 R >> stream" & LF & "AB" & LF & "endstream endobj", Item)
              = Invalid_Document, "unresolvable indirect length accepted");
      Assert (Parse_Indirect ("1 0 obj << /Length 2 /F (ext.dat) >> stream" & LF & "AB" & LF
                              & "endstream endobj", Item) = Unsupported_Feature, "external stream not rejected");
      Assert (Parse_Indirect ("1 0 obj 42 endobj", Item) = Success and then Obj.Integer_Value (Item) = 42,
              "plain indirect object");
      Assert (Parse_Indirect ("2 0 obj 42 endobj", Item) = Invalid_Document, "header number mismatch accepted");
      Assert (Parse_Indirect ("1 1 obj 42 endobj", Item) = Invalid_Document, "header generation mismatch accepted");
      Assert (Parse_Indirect ("1 0 obj 42", Item) = Invalid_Document, "missing endobj accepted");
      Assert (Parse_Indirect ("1 0 obj [1] stream" & LF & "endstream endobj", Item) = Invalid_Document,
              "stream with non-dictionary accepted");
   end Stream_Framing;

   --  Stream framing with the repair option and a ceiling on encoded bytes.
   procedure Stream_Framing_Repair (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      function Frame (Text : String; Item : out Obj.Object; Repair : Boolean := True;
                      Encoded : Byte_Count := Limits.Default_Profile.Encoded_Stream_Bytes) return Status
      is
         Env     : Environment;
         R       : Status;
         Charged : Byte_Count;
         None    : Parser.No_Indirect_Lengths;
      begin
         Setup (Env, Text, (Limits.Default_Profile with delta Encoded_Stream_Bytes => Encoded));
         Parser.Parse_Indirect (Env.Lex, Env.Op, (1, 0), None, Item, Charged, R, Repair => Repair);
         return R;
      end Frame;

      Item : Obj.Object;
   begin
      Assert (Frame ("1 0 obj << /Length 2 >> stream" & LF & "AB" & CR & LF & "endstream endobj", Item, False)
              = Success and then Obj.Stream_Length (Item) = 2, "CR LF before endstream");
      --  Repair finds endstream and drops the EOL before it: CR LF, LF or CR alone.
      Assert (Frame ("1 0 obj << /Length 9 >> stream" & LF & "AB" & CR & LF & "endstream endobj", Item) = Success
              and then Obj.Stream_Length (Item) = 2, "repair: CR LF");
      Assert (Frame ("1 0 obj << /Length 9 >> stream" & LF & "ABC" & CR & "endstream endobj", Item) = Success
              and then Obj.Stream_Length (Item) = 3, "repair: CR");
      Assert (Frame ("1 0 obj << /Length -1 >> stream" & LF & "AB" & LF & "endstream endobj", Item) = Success
              and then Obj.Stream_Length (Item) = 2, "repair: negative Length");
      --  Encoded_Stream_Bytes bounds both a declared and a scanned length.
      Assert (Frame ("1 0 obj << /Length 2 >> stream" & LF & "AB" & LF & "endstream endobj", Item, False, 1)
              = Resource_Limit_Exceeded, "declared length over the ceiling");
      Assert (Frame ("1 0 obj << /Length -1 >> stream" & LF & "ABC" & LF & "endstream endobj", Item, True, 2)
              = Resource_Limit_Exceeded, "scanned length over the ceiling");
      Assert (Frame ("1 0 obj << /Length -1 >> stream" & LF & [1 .. 40 => 'A'] & LF & "endstream endobj", Item,
                     True, 2) = Resource_Limit_Exceeded, "no endstream within the ceiling");
   end Stream_Framing_Repair;

   procedure Cleanup_After_Failure (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Env     : Environment;
      Item    : Obj.Object;
      Charged : Byte_Count;
      R       : Status;
   begin
      Setup (Env, "<< /A (aaaa) /B [ (b) (c) << /D /E >> ] /A 1 >>");
      declare
         Before : constant Byte_Count := Env.Context.Live_Bytes;
      begin
         Parser.Parse_Object (Env.Lex, Env.Op, Item, Charged, R);
         Assert (R = Invalid_Document and then Charged = 0, "failed parse reports charge");
         Assert (Env.Context.Live_Bytes = Before, "failed parse leaked work bytes");
         Assert (Env.Op.Messages.Contains (Diag.Duplicate_Key), "duplicate-key diagnostic");
         Assert (Env.Op.Messages.Primary_Failure.Offset = 40, "diagnostic offset of duplicate key");
      end;
      --  Memory source accounting and release.
      declare
         Before : constant Byte_Count := Env.Context.Live_Bytes;
         Extra  : Internal.Sources.Source;
         Big    : constant Byte_Array (1 .. 10_000) := [others => 32];
      begin
         Extra.Open_Memory (Big, Env.Pool, Limits.Default_Profile.Memory_Source_Bytes, R);
         Assert (R = Success and then Env.Context.Live_Bytes = Before + 10_000, "memory copy charged");
         Env.Pool.Release (10_000);
      end;
      declare
         Small_Pool : Internal.Budgets.Pool;
         Extra      : Internal.Sources.Source;
         Big        : constant Byte_Array (1 .. 1_000) := [others => 32];
      begin
         Small_Pool.Bind (Env.Context.Session, 999);
         Extra.Open_Memory (Big, Small_Pool, 1_000_000, R);
         Assert (R = Resource_Limit_Exceeded and then not Extra.Is_Open, "budget checked before allocation");
         Extra.Open_Memory (Big, Small_Pool, 100, R);
         Assert (R = Resource_Limit_Exceeded, "memory source byte limit");
      end;
      --  Missing file and file larger than limit.
      declare
         Missing : Internal.Sources.Source;
      begin
         Missing.Open_File (Artifact_Dir & "/does-not-exist.pdf", 1_000, R);
         Assert (R = IO_Error and then not Missing.Is_Open, "missing file");
         Write_File (Artifact_Dir & "/ten.bin", "0123456789");
         Missing.Open_File (Artifact_Dir & "/ten.bin", 9, R);
         Assert (R = Resource_Limit_Exceeded and then not Missing.Is_Open, "file above Input_File_Bytes");
         Missing.Open_File (Artifact_Dir & "/ten.bin", 10, R);
         Assert (R = Success, "file at limit");
         declare
            Buffer : Byte_Array (1 .. 4);
         begin
            Missing.Read_At (7, Buffer, R);
            Assert (R = Invalid_Argument, "read past end accepted");
            Missing.Read_At (6, Buffer, R);
            Assert (R = Success and then To_String (Buffer) = "6789", "read at end");
            Missing.Read_At (Byte_Count'Last - 1, Buffer, R);
            Assert (R = Invalid_Argument, "overflowing offset accepted");
            --  Known length change of an open file is detected.
            Write_File (Artifact_Dir & "/ten.bin", "0123456789AB");
            Missing.Read_At (0, Buffer, R);
            Assert (R = IO_Error, "length change not detected");
         end;
      end;
   end Cleanup_After_Failure;

   --  P02-05: every truncation and single-byte mutation of a sample yields a
   --  status, never an escaping exception.
   procedure Malformed_Vectors_Bounded (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Base : constant String :=
        "1 0 obj << /Length 4 /K [1 2.5 (s\)) <4a> /N#41 3 0 R] /D << /E true >> >> stream" & LF
        & "ABCD" & LF & "endstream endobj";
      Statuses : Natural := 0;
   begin
      for Cut in 0 .. Base'Length loop
         declare
            Item : Obj.Object;
            R    : constant Status := Parse_Indirect (Base (Base'First .. Base'First + Cut - 1), Item);
         begin
            Assert (R in Success | Invalid_Document | Resource_Limit_Exceeded, "unexpected status");
            Statuses := Statuses + 1;
         end;
      end loop;
      for Position in Base'Range loop
         for Replacement of String'("()<>[]{}/%#\" & LF & CR & " 0") loop
            declare
               Mutated : String := Base;
               Item    : Obj.Object;
            begin
               Mutated (Position) := Replacement;
               declare
                  R : constant Status := Parse_Indirect (Mutated, Item);
               begin
                  Assert (R in Success | Invalid_Document | Resource_Limit_Exceeded | Unsupported_Feature,
                          "unexpected status");
               end;
            end;
         end loop;
      end loop;
      Assert (Statuses = Base'Length + 1, "all truncations ran");
   end Malformed_Vectors_Bounded;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, File_And_Memory_Lex_Identically'Access, "P02-01 file and memory lex identically");
      Register_Routine (T, Numbers_Are_Exact'Access, "P02-02 exact numbers and numeric limits");
      Register_Routine (T, Malformed_Objects_Rejected'Access, "P02-02 malformed objects rejected");
      Register_Routine (T, Token_And_Depth_Limits'Access, "P02-02 token, depth and entry limits");
      Register_Routine (T, Dictionary_Semantics'Access, "P02-02 dictionary semantics");
      Register_Routine (T, Stream_Framing'Access, "P02-03 stream framing by length");
      Register_Routine (T, Stream_Framing_Repair'Access,
                        "P02-03 stream framing: repair scan, EOLs and encoded ceiling");
      Register_Routine (T, Cleanup_After_Failure'Access, "P02-04 cleanup, accounting and file source");
      Register_Routine (T, Malformed_Vectors_Bounded'Access, "P02-05 malformed vectors bounded");
   end Register_Tests;

end Pdflib.Testing.Test_Syntax;
