with Ada.Containers.Indefinite_Vectors;

package body Pdflib.Internal.File_Audit is

   package Path_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);

   --  Whether the audit records; read without a lock on every open.
   Armed : Boolean := False
   with Atomic;

   protected Store is
      procedure Clear;
      procedure Add (Path : String);
      function Length return Natural;
      function Element (Index : Positive) return String;
      function Dropped return Boolean;
   private
      Paths    : Path_Vectors.Vector;
      Overflow : Boolean := False;
   end Store;

   protected body Store is
      procedure Clear is
      begin
         Paths.Clear;
         Overflow := False;
      end Clear;

      procedure Add (Path : String) is
      begin
         if Natural (Paths.Length) < Max_Paths then
            Paths.Append (Path);
         else
            Overflow := True;
         end if;
      end Add;

      function Length return Natural is (Natural (Paths.Length));

      function Element (Index : Positive) return String is (Paths (Index));

      function Dropped return Boolean is (Overflow);
   end Store;

   procedure Arm is
   begin
      Store.Clear;
      Armed := True;
   end Arm;

   procedure Disarm is
   begin
      Armed := False;
   end Disarm;

   procedure Record_Open (Path : String) is
   begin
      if Armed then
         Store.Add (Path);
      end if;
   end Record_Open;

   function Count return Natural is (Store.Length);

   function Path (Index : Positive) return String is (Store.Element (Index));

   function Overflowed return Boolean is (Store.Dropped);

end Pdflib.Internal.File_Audit;
