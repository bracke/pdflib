with Ada.Containers.Vectors;

--  @summary
--  Calculator programs: the arithmetic of PDF functions of type 4 (SPECIFICATION D66).
--
--  @description
--  A type 4 function is a formula written with the 42 operators of ISO
--  32000-2 table 42: arithmetic, comparisons, a conditional and stack
--  moves. Compile turns its text once into a list of steps from that closed
--  table; any other word is refused. There is nothing else in the language:
--  no names, no definitions, no strings, no files and no loops, so a program
--  can only compute numbers from its inputs.
--
--  Every step only jumps forwards, so Run ends after at most as many steps
--  as the program has (Max_Steps). It works on a stack of Max_Stack values;
--  too few or too many of them, or a value of the wrong kind, ends the run
--  as a fault. Arithmetic never raises: results are kept within
--  +/- Largest, and an undefined one (a logarithm of 0, 0 / 0) is 0.
package Pdflib.Internal.Calculators is

   --  Most steps of one program, blocks and their jumps included.
   Max_Steps : constant := 4_096;
   --  Most values on the stack (the limit ISO 32000-2 annex C names).
   Max_Stack : constant := 100;
   --  Most blocks inside one another.
   Max_Depth : constant := 32;
   --  Longest program text in bytes.
   Max_Text  : constant := 65_536;
   --  The largest magnitude a value has.
   Largest   : constant := 1.0E30;

   type Value_Array is array (Positive range <>) of Long_Float;

   --  Push_*, Jump and Jump_Unless are the compiler's own; the rest are the operators.
   type Operator is
     (Push_Integer, Push_Real, Push_True, Push_False, Jump, Jump_Unless,
      Op_Abs, Op_Add, Op_Atan, Op_Ceiling, Op_Cos, Op_Cvi, Op_Cvr, Op_Div, Op_Exp, Op_Floor, Op_Idiv, Op_Ln, Op_Log,
      Op_Mod, Op_Mul, Op_Neg, Op_Round, Op_Sin, Op_Sqrt, Op_Sub, Op_Truncate,
      Op_And, Op_Bitshift, Op_Eq, Op_Ge, Op_Gt, Op_Le, Op_Lt, Op_Ne, Op_Not, Op_Or, Op_Xor,
      Op_Copy, Op_Dup, Op_Exch, Op_Index, Op_Pop, Op_Roll);

   --  One step of a compiled program.
   type Step is record
      Code   : Operator := Op_Pop;
      Number : Long_Float := 0.0;   --  the pushed number
      Target : Positive := 1;       --  the step a jump goes to, counted from the program's first
   end record;

   package Step_Vectors is new Ada.Containers.Vectors (Positive, Step);

   --  What became of a compilation.
   --  @enum Compiled The program was appended.
   --  @enum Malformed The text is no calculator program.
   --  @enum Too_Large The text, its steps or its nesting pass a limit above.
   type Outcome is (Compiled, Malformed, Too_Large);

   --  Compiles a program, { ... }, and appends its steps.
   --  @param Text The program's text.
   --  @param Steps Receives the steps; only what was there before counts unless Result is Compiled.
   --  @param Result What became of it.
   procedure Compile (Text : Byte_Array; Steps : in out Step_Vectors.Vector; Result : out Outcome);

   --  Runs the program of the steps First .. Last.
   --  @param Steps The steps Compile appended to.
   --  @param First The program's first step.
   --  @param Last The program's last step, First - 1 for an empty program.
   --  @param Input The values on the stack at the start, the last one on top.
   --  @param Output The topmost values at the end, the top one last; zeros after a fault.
   --  @param Valid Whether the program ran without a fault and left enough numbers.
   procedure Run
     (Steps  : Step_Vectors.Vector;
      First  : Positive;
      Last   : Natural;
      Input  : Value_Array;
      Output : out Value_Array;
      Valid  : out Boolean)
   with Pre => Last <= Natural (Steps.Length) and then Input'Length <= Max_Stack;

end Pdflib.Internal.Calculators;
