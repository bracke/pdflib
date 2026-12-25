separate (Pdflib.Testing.Test_Transparency)
procedure Cubic_Functions (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   function Byte (Value : Natural) return Character is (Character'Val (Value));

   --  A grey axial ramp over 100 pixels whose type 0 function has Samples.
   function Sampled_Ramp (Dict, Samples : String) return Byte_Array is
     (Ramp ("5 0 R", Objects => [Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /BitsPerSample 8 " & Dict,
                                     Samples)]));

   Wave : constant String := Byte (0) & Byte (255) & Byte (0) & Byte (255) & Byte (0);

   --  A 40 x 1 page filled with a DeviceN colour of N colourants, every tint 0.5.
   --  Its type 0 tint transform to DeviceGray has 4 samples 0, 128, 128, 0 along
   --  the first input and 2 equal ones along each other, so the first input lands
   --  at e = 1.5, between samples 1 and 2.
   function Tint_Page (N : Positive; Order : String) return Byte_Array is
      Names   : Unbounded_String;
      Domain  : Unbounded_String;
      Size    : Unbounded_String := To_Unbounded_String ("4");
      Tints   : Unbounded_String := To_Unbounded_String ("0.5");
      Samples : Unbounded_String;
   begin
      for K in 1 .. N loop
         Append (Names, " /C" & Character'Val (Character'Pos ('0') + K));
         Append (Domain, " 0 1");
         if K > 1 then
            Append (Size, " 2");
            Append (Tints, " 0.5");
         end if;
      end loop;
      for Rest in 1 .. 2 ** (N - 1) loop
         pragma Unreferenced (Rest);
         Append (Samples, Byte (0) & Byte (128) & Byte (128) & Byte (0));
      end loop;
      return File ("/CS cs " & To_String (Tints) & " scn 0 0 40 1 re f", 40, 1,
                   "/ColorSpace << /CS [/DeviceN [" & To_String (Names) & "] /DeviceGray 5 0 R] >>",
                   [Str ("/FunctionType 0 /Domain [" & To_String (Domain) & "] /Range [0 1] /Size ["
                         & To_String (Size) & "] /BitsPerSample 8 " & Order, To_String (Samples))]);
   end Tint_Page;
begin
   --  D37-01: /Order 3 is a Catmull-Rom spline through the samples (end samples
   --  repeated outward); t = (x + 0.5) / 100, e = 4 t.
   Draw (Sampled_Ramp ("/Size [5] /Order 3", Wave), S, "cubic");
   Check_Grey (S, 5, 0, 49, 1, "cubic at e 0.22");
   Check_Grey (S, 12, 0, 143, 1, "cubic at e 0.5");
   Check_Grey (S, 20, 0, 237, 1, "cubic at e 0.82");
   Check_Grey (S, 37, 0, 128, 1, "cubic at e 1.5");
   Check_Grey (S, 95, 0, 37, 1, "cubic at e 3.82");
   Draw (Sampled_Ramp ("/Size [5] /Order 1", Wave), S, "linear for comparison");
   Check_Grey (S, 12, 0, 128, 1, "linear at e 0.5");
   --  Fewer than 4 samples: Order 3 is ignored (ISO 32000-2 7.10.2).
   Draw (Sampled_Ramp ("/Size [3] /Order 3", Byte (0) & Byte (255) & Byte (0)), S, "cubic, 3 samples");
   Check_Grey (S, 25, 0, 130, 1, "3 samples interpolate linearly");
   Draw (Sampled_Ramp ("/Size [2] /Order 3", Byte (0) & Byte (255)), S, "cubic, 2 samples");
   Check_Grey (S, 49, 0, 126, 1, "2 samples interpolate linearly");
   --  Several inputs: cubic in each dimension up to Max_Cubic_Inputs inputs (4 samples
   --  0, 128, 128, 0 at e 1.5: cubic 144, linear 128), linear beyond.
   Draw (Tint_Page (4, "/Order 3 /Encode [0 3 0 1 0 1 0 1]"), S, "4 inputs cubic");
   Check_Grey (S, 20, 0, 144, 1, "4 inputs: cubic");
   Draw (Tint_Page (4, "/Order 1 /Encode [0 3 0 1 0 1 0 1]"), S, "4 inputs linear");
   Check_Grey (S, 20, 0, 128, 1, "4 inputs: linear");
   Draw (Tint_Page (5, "/Order 3 /Encode [0 3 0 1 0 1 0 1 0 1]"), S, "5 inputs");
   Check_Grey (S, 20, 0, 128, 1, "5 inputs: linear");
end Cubic_Functions;
