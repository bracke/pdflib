with Pdflib.Internal.Calculators;

separate (Pdflib.Testing.Test_Transparency)
procedure Calculator_Programs (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   package Calc renames Pdflib.Internal.Calculators;
   use type Calc.Outcome;

   function Bytes (Text : String) return Byte_Array is
     ([for K in Text'Range => Byte (Character'Pos (Text (K)))]);

   function Compiled (Text : String) return Calc.Outcome is
      Steps  : Calc.Step_Vectors.Vector;
      Result : Calc.Outcome;
   begin
      Calc.Compile (Bytes (Text), Steps, Result);
      Assert (Result = Calc.Compiled or else Steps.Is_Empty, "a refused program leaves no steps");
      return Result;
   end Compiled;

   --  Text run on Input gives Expected.
   procedure Gives (Text : String; Input, Expected : Calc.Value_Array) is
      Steps  : Calc.Step_Vectors.Vector;
      Result : Calc.Outcome;
      Output : Calc.Value_Array (Expected'Range);
      Valid  : Boolean;
   begin
      Calc.Compile (Bytes ("{" & Text & "}"), Steps, Result);
      Assert (Result = Calc.Compiled, "compiles: " & Text);
      Calc.Run (Steps, 1, Natural (Steps.Length), Input, Output, Valid);
      Assert (Valid, "runs: " & Text);
      for K in Expected'Range loop
         Assert (abs (Output (K) - Expected (K)) <= 1.0E-9 * Long_Float'Max (1.0, abs Expected (K)),
                 Text & " =" & Output (K)'Image & ", expected" & Expected (K)'Image);
      end loop;
   end Gives;

   procedure Gives (Text : String; Expected : Long_Float) is
   begin
      Gives (Text, [1 .. 0 => 0.0], [1 => Expected]);
   end Gives;

   --  A comparison or truth, told apart by its branches.
   procedure Holds (Text : String; Expected : Boolean) is
   begin
      Gives (Text & " {1} {0} ifelse", (if Expected then 1.0 else 0.0));
   end Holds;

   --  Text compiles, but its run on one input is a fault that gives zeros.
   procedure Faults (Text : String; Outputs : Positive := 1) is
      Steps  : Calc.Step_Vectors.Vector;
      Result : Calc.Outcome;
      Output : Calc.Value_Array (1 .. Outputs);
      Valid  : Boolean;
   begin
      Calc.Compile (Bytes ("{" & Text & "}"), Steps, Result);
      Assert (Result = Calc.Compiled, "compiles: " & Text);
      Calc.Run (Steps, 1, Natural (Steps.Length), [1 => 0.5], Output, Valid);
      Assert (not Valid and then (for all V of Output => V = 0.0), "a fault: " & Text);
   end Faults;

   type Unbounded_String_List is array (Positive range <>) of Unbounded_String;

   function Repeated (Text : String; Count : Natural) return String is
      Result : Unbounded_String;
   begin
      for K in 1 .. Count loop
         Append (Result, Text);
      end loop;
      return To_String (Result);
   end Repeated;
begin
   --  Numbers and comments.
   Gives ("-.5", -0.5);
   Gives ("+3. % a comment } {" & Character'Val (10) & " 1.5e2 add 25E-1 sub", 150.5);
   --  Arithmetic.
   Gives ("-3 abs", 3.0);
   Gives ("7 2 sub", 5.0);
   Gives ("3 4 mul", 12.0);
   Gives ("7 2 div", 3.5);
   Gives ("-7 2 idiv", -3.0);
   Gives ("-7 3 mod", -1.0);
   Gives ("7 -3 mod", 1.0);
   Gives ("4.5 neg", -4.5);
   Gives ("3.2 ceiling", 4.0);
   Gives ("-3.2 floor", -4.0);
   Gives ("-6.5 round", -6.0);
   Gives ("-3.9 truncate", -3.0);
   Gives ("9 sqrt", 3.0);
   Gives ("30 sin", 0.5);
   Gives ("-60 cos", 0.5);
   Gives ("1 1 atan", 45.0);
   Gives ("-1 0 atan", 270.0);
   Gives ("9 0.5 exp", 3.0);
   Gives ("-2 3 exp", -8.0);
   Gives ("100 log", 2.0);
   Gives ("10 ln", 2.302585092994046);
   Gives ("-47.8 cvi 10 idiv", -4.0);
   Gives ("3 cvr 2 div", 1.5);
   --  Undefined results are finite.
   Gives ("0 0 div", 0.0);
   Gives ("1 0 div", 1.0E30);
   Gives ("5 0 idiv 5 0 mod add", 0.0);
   Gives ("0 ln -1 log add -4 sqrt add 0 -1 exp add -8 0.5 exp add 0 0 atan add", 0.0);
   Gives ("10 400 exp 10 400 exp mul", 1.0E30);
   Gives ("2147483647 1 add", 2147483648.0);
   --  Comparisons, truths and bits.
   Holds ("1 1.0 eq", True);
   Holds ("1 2 ne", True);
   Holds ("true false eq", False);
   Holds ("2 1 gt 1 1 ge and 1 2 lt and 1 1 le and", True);
   Holds ("1 2 gt 2 1 lt or 1 2 ge or 2 1 le or", False);
   Holds ("true true xor", False);
   Holds ("false not", True);
   Gives ("12 10 and", 8.0);
   Gives ("12 10 or", 14.0);
   Gives ("12 10 xor", 6.0);
   Gives ("52 not", -53.0);
   Gives ("7 3 bitshift", 56.0);
   Gives ("142 -3 bitshift", 17.0);
   Gives ("1 31 bitshift", -2147483648.0);
   Gives ("1 32 bitshift", 0.0);
   --  Conditionals.
   Gives ("dup 0.5 lt {2 mul} if", [0.25], [0.5]);
   Gives ("dup 0.5 lt {2 mul} if", [0.75], [0.75]);
   Gives ("dup 0 gt {0.5 gt {3}{2}ifelse} {pop 1} ifelse 10 mul", [0.75], [30.0]);
   Gives ("dup 0 gt {0.5 gt {3}{2}ifelse} {pop 1} ifelse 10 mul", [0.25], [20.0]);
   Gives ("dup 0 gt {0.5 gt {3}{2}ifelse} {pop 1} ifelse 10 mul", [-1.0], [10.0]);
   --  Stack moves.
   Gives ("exch", [1.0, 2.0], [2.0, 1.0]);
   Gives ("dup", [1.0, 2.0], [1.0, 2.0, 2.0]);
   Gives ("pop", [1.0, 2.0], [1 => 1.0]);
   Gives ("2 copy", [1.0, 2.0, 3.0], [1.0, 2.0, 3.0, 2.0, 3.0]);
   Gives ("0 copy", [1.0, 2.0], [1.0, 2.0]);
   Gives ("1 index", [1.0, 2.0], [1.0, 2.0, 1.0]);
   Gives ("3 1 roll", [1.0, 2.0, 3.0], [3.0, 1.0, 2.0]);
   Gives ("3 -1 roll", [1.0, 2.0, 3.0], [2.0, 3.0, 1.0]);
   Gives ("3 5 roll", [1.0, 2.0, 3.0], [2.0, 3.0, 1.0]);
   --  Values under the results are ignored.
   Gives ("", [1.0, 2.0, 3.0], [2.0, 3.0]);
   --  What a common PDF printer writes for its black ink.
   Gives ("dup 0 mul exch dup 0 mul exch dup 0 mul exch 1 mul ", [0.75], [0.0, 0.0, 0.0, 0.75]);

   --  Faults.
   Faults ("pop");
   Faults ("pop pop");
   Faults ("add");
   Faults ("dup", 3);
   Faults ("true add");
   Faults ("true");
   Faults ("1 {2} if");
   Faults ("1 true eq");
   Faults ("1.5 not");
   Faults ("1.5 2 and");
   Faults ("1.5 2 idiv");
   Faults ("1.5 1 bitshift");
   Faults ("1 index");
   Faults ("-1 index");
   Faults ("3 copy");
   Faults ("-1 copy");
   Faults ("5 1 roll");
   Faults ("0.5 roll");
   Faults (Repeated ("1 ", Calc.Max_Stack));
   Faults ("1 1 1 1 1 1 1 " & Repeated ("8 copy ", 12));

   --  What is no program.
   for Text of Unbounded_String_List'
     (To_Unbounded_String (""), To_Unbounded_String ("1"), To_Unbounded_String ("{"),
      To_Unbounded_String ("{ 1"), To_Unbounded_String ("{ 1 } 2"), To_Unbounded_String ("}"),
      To_Unbounded_String ("{ {1} }"), To_Unbounded_String ("{ true {1} {2} if }"),
      To_Unbounded_String ("{ true {1} ifelse }"), To_Unbounded_String ("{ if }"),
      To_Unbounded_String ("{ ADD }"), To_Unbounded_String ("{ push_true }"), To_Unbounded_String ("{ jump }"),
      To_Unbounded_String ("{ 1 1 loop }"), To_Unbounded_String ("{ (a) run }"), To_Unbounded_String ("{ /x 1 def }"),
      To_Unbounded_String ("{ 1.2.3 }"), To_Unbounded_String ("{ 1e }"), To_Unbounded_String ("{ 1e+ }"),
      To_Unbounded_String ("{ - }"), To_Unbounded_String ("{ 16#FF }"),
      To_Unbounded_String ("{ " & Repeated ("1", 33) & " }"))
   loop
      Assert (Compiled (To_String (Text)) = Calc.Malformed, "no program: " & To_String (Text));
   end loop;

   --  Limits: at each one, and one beyond.
   Assert (Compiled ("{" & Repeated ("1 ", Calc.Max_Steps) & "}") = Calc.Compiled, "the most steps");
   Assert (Compiled ("{" & Repeated ("1 ", Calc.Max_Steps + 1) & "}") = Calc.Too_Large, "a step too many");
   Assert (Compiled ("{" & Repeated ("true {", Calc.Max_Depth - 1) & Repeated ("} if ", Calc.Max_Depth - 1) & "}")
           = Calc.Compiled, "the deepest nesting");
   Assert (Compiled ("{" & Repeated ("true {", Calc.Max_Depth) & Repeated ("} if ", Calc.Max_Depth) & "}")
           = Calc.Too_Large, "a block too deep");
   Assert (Compiled ("{" & Repeated (" ", Calc.Max_Text) & "}") = Calc.Too_Large, "a text too long");
end Calculator_Programs;
