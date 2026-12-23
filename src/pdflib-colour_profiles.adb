with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with System.Atomic_Operations.Integer_Arithmetic;
with Pdflib.Internal.ICC;

package body Pdflib.Colour_Profiles is

   package ICC renames Internal.ICC;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   Max_Profile_Bytes : constant := 16 * 1_048_576;
   Max_Table_Entries : constant := 4_000_000;

   procedure Free is new Ada.Unchecked_Deallocation (Shared, Shared_Access);

   package Counting is new System.Atomic_Operations.Integer_Arithmetic (Use_Count);

   overriding procedure Adjust (Item : in out Output_Profile) is
   begin
      if Item.Data /= null then
         Counting.Atomic_Add (Item.Data.Uses, 1);
      end if;
   end Adjust;

   overriding procedure Finalize (Item : in out Output_Profile) is
   begin
      if Item.Data /= null then
         --  The handle that takes the count from 1 to 0 is the last one.
         if Counting.Atomic_Fetch_And_Subtract (Item.Data.Uses, 1) = 1 then
            Free (Item.Data);
         end if;
         Item.Data := null;
      end if;
   end Finalize;

   function Is_Set (Item : Output_Profile) return Boolean is (Item.Data /= null);

   function Intent (Item : Output_Profile) return Rendering_Intent is (Item.Data.Intent);

   --  sRGB to XYZ relative to D50: the inverse of the conversion that colour
   --  through a profile takes to sRGB (Bradford from D50 to D65, then the
   --  sRGB matrix), so an sRGB output profile gives the pixels back.
   type Matrix is array (1 .. 9) of Long_Float;
   type Triple is array (1 .. 3) of Long_Float;

   function Apply (M : Matrix; V : Triple) return Triple is
     ([M (1) * V (1) + M (2) * V (2) + M (3) * V (3),
       M (4) * V (1) + M (5) * V (2) + M (6) * V (3),
       M (7) * V (1) + M (8) * V (2) + M (9) * V (3)]);

   function Inverse (M : Matrix) return Matrix is
      A : constant Long_Float := M (5) * M (9) - M (6) * M (8);
      B : constant Long_Float := M (6) * M (7) - M (4) * M (9);
      C : constant Long_Float := M (4) * M (8) - M (5) * M (7);
      D : constant Long_Float := M (1) * A + M (2) * B + M (3) * C;
   begin
      return [A / D, (M (3) * M (8) - M (2) * M (9)) / D, (M (2) * M (6) - M (3) * M (5)) / D,
              B / D, (M (1) * M (9) - M (3) * M (7)) / D, (M (3) * M (4) - M (1) * M (6)) / D,
              C / D, (M (2) * M (7) - M (1) * M (8)) / D, (M (1) * M (5) - M (2) * M (4)) / D];
   end Inverse;

   --  The constants of Colour_Spaces.XYZ_To_RGB.
   MB   : constant Matrix := [0.8951, 0.2664, -0.1614, -0.7502, 1.7135, 0.0367, 0.0389, -0.0685, 1.0296];
   MBI  : constant Matrix :=
     [0.9869929, -0.1470543, 0.1599627, 0.4323053, 0.5183603, 0.0492912, -0.0085287, 0.0400428, 0.9684867];
   SRGB : constant Matrix :=
     [3.2404542, -1.5371385, -0.4985314, -0.9692660, 1.8760108, 0.0415560, 0.0556434, -0.2040259, 1.0572252];
   D65  : constant Triple := [0.95047, 1.0, 1.08883];
   From_SRGB : constant Matrix := Inverse (SRGB);
   From_MBI  : constant Matrix := Inverse (MBI);
   From_MB   : constant Matrix := Inverse (MB);

   function SRGB_To_XYZ (Encoded : Triple) return ICC.XYZ is
      function Decode (V : Long_Float) return Long_Float is
        (if V <= 0.04045 then V / 12.92 else Math."**" ((V + 0.055) / 1.055, 2.4));
      D50         : constant Triple := [ICC.D50 (1), ICC.D50 (2), ICC.D50 (3)];
      Source_Cone : constant Triple := Apply (MB, D65);
      Target_Cone : constant Triple := Apply (MB, D50);
      Linear      : constant Triple := [Decode (Encoded (1)), Decode (Encoded (2)), Decode (Encoded (3))];
      Cone        : Triple := Apply (From_MBI, Apply (From_SRGB, Linear));
      Result      : Triple;
   begin
      for K in 1 .. 3 loop
         Cone (K) := Cone (K) * Target_Cone (K) / Source_Cone (K);
      end loop;
      Result := Apply (From_MB, Cone);
      return [Result (1), Result (2), Result (3)];
   end SRGB_To_XYZ;

   procedure Load
     (Data   : Byte_Array;
      Intent : Rendering_Intent;
      Item   : out Output_Profile;
      Result : out Status)
   is
      use type ICC.Outcome;
      Profile : ICC.Output_Profile;
      Outcome : ICC.Outcome;
      Which   : constant ICC.Intent := ICC.Intent'Val (Rendering_Intent'Pos (Intent));
      Step    : constant Long_Float := 1.0 / Long_Float (Grid_Points - 1);
   begin
      Item := No_Profile;
      if Data'Length > Max_Profile_Bytes then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      ICC.Parse_Output (Data, Max_Table_Entries, Profile, Outcome);
      case Outcome is
         when ICC.Usable    => null;
         when ICC.Malformed => Result := Invalid_Argument;
         when ICC.Unsupported | ICC.Mismatch => Result := Unsupported_Feature;
         when ICC.Too_Large => Result := Resource_Limit_Exceeded;
      end case;
      if Outcome /= ICC.Usable then
         return;
      end if;
      Item.Data := new Shared;
      Item.Data.Intent := Intent;
      for R in 0 .. Grid_Points - 1 loop
         for G in 0 .. Grid_Points - 1 loop
            for B in 0 .. Grid_Points - 1 loop
               declare
                  Device : constant ICC.RGB :=
                    ICC.From_XYZ (Profile,
                                  SRGB_To_XYZ ([Long_Float (R) * Step, Long_Float (G) * Step, Long_Float (B) * Step]),
                                  Which);
                  At_Point : constant Natural := 3 * ((R * Grid_Points + G) * Grid_Points + B);
               begin
                  for K in 1 .. 3 loop
                     Item.Data.Table (At_Point + K - 1) :=
                       Float (Long_Float'Max (0.0, Long_Float'Min (1.0, Device (K))));
                  end loop;
               end;
            end loop;
         end loop;
      end loop;
      Result := Success;
   end Load;

   procedure Convert (Item : Output_Profile; Red, Green, Blue : in out Component) is
      Last : constant Natural := Grid_Points - 1;
      Low  : array (1 .. 3) of Natural;
      Part : array (1 .. 3) of Long_Float;
      Out_Value : Triple := [others => 0.0];
      Input : constant Triple := [Red, Green, Blue];
   begin
      if Item.Data = null then
         return;
      end if;
      for K in 1 .. 3 loop
         declare
            Position : constant Long_Float := Input (K) * Long_Float (Last);
         begin
            Low (K) := Natural'Min (Natural (Long_Float'Floor (Position)), Last - 1);
            Part (K) := Position - Long_Float (Low (K));
         end;
      end loop;
      for Corner in 0 .. 7 loop
         declare
            Up     : constant array (1 .. 3) of Natural := [Corner / 4 mod 2, Corner / 2 mod 2, Corner mod 2];
            Weight : Long_Float := 1.0;
            Point  : Natural;
         begin
            for K in 1 .. 3 loop
               Weight := Weight * (if Up (K) = 1 then Part (K) else 1.0 - Part (K));
            end loop;
            if Weight /= 0.0 then
               Point := 3 * (((Low (1) + Up (1)) * Grid_Points + Low (2) + Up (2)) * Grid_Points + Low (3) + Up (3));
               for K in 1 .. 3 loop
                  Out_Value (K) := Out_Value (K) + Weight * Long_Float (Item.Data.Table (Point + K - 1));
               end loop;
            end if;
         end;
      end loop;
      Red := Long_Float'Max (0.0, Long_Float'Min (1.0, Out_Value (1)));
      Green := Long_Float'Max (0.0, Long_Float'Min (1.0, Out_Value (2)));
      Blue := Long_Float'Max (0.0, Long_Float'Min (1.0, Out_Value (3)));
   end Convert;

end Pdflib.Colour_Profiles;
