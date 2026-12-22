with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;

package body Pdflib.Pages is

   use type Internal.Objects.Object_Kind;
   use type Internal.Document_State.State_Access;

   package Objects renames Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   Max_User_Unit : constant := 75_000.0;

   function Count (Doc : Documents.Document) return Natural is
     (Internal.Page_Tree.Count (Internal.Document_State.Get (Doc).Pages));

   --  Reads a rectangle; Valid is False (with no diagnostic) when it is not
   --  a 4-number array of finite, bounded values with positive area.
   procedure Read_Box
     (Walk   : in out Internal.Resolver.Traversal;
      Item   : Objects.Object;
      Box    : out Geometry.Rectangle;
      Valid  : out Boolean;
      Result : out Status)
   is
      Value     : Objects.Object;
      Numbers   : array (1 .. 4) of Long_Float := [others => 0.0];
      Magnitude : constant Long_Float := Long_Float (Walk.Op.Profile.Page_Coordinate_Magnitude);
   begin
      Box := (others => (0.0, 0.0));
      Valid := False;
      Walk.Direct (Item, Value, Result);
      if Result /= Success or else Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) /= 4
      then
         return;
      end if;
      for K in 1 .. 4 loop
         declare
            Element : Objects.Object;
         begin
            Walk.Direct (Objects.Element (Value, K), Element, Result);
            if Result /= Success or else not Objects.Is_Number (Element) then
               return;
            end if;
            Numbers (K) := Objects.Number_Value (Element);
            if not Geometry.Is_Finite (Numbers (K)) or else abs Numbers (K) > Magnitude then
               return;
            end if;
         end;
      end loop;
      Box := Geometry.Normalize (Numbers (1), Numbers (2), Numbers (3), Numbers (4));
      Valid := Geometry.Width (Box) > 0.0 and then Geometry.Height (Box) > 0.0;
   end Read_Box;

   procedure Get
     (Doc      : Documents.Document;
      Index    : Positive;
      Page     : out Page_Descriptor;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status)
   is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op    : aliased Internal.Budgets.Operation;
   begin
      Page := (others => <>);
      Messages.Clear;
      if Index > Count (Doc) then
         Result := Invalid_Argument;
         return;
      end if;
      Internal.Document_State.Begin_Query (State, Op, null, Result);
      if Result /= Success then
         return;
      end if;
      declare
         Walk    : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Data    : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Index);
         Valid   : Boolean;
         Empty   : Boolean;
         Media   : Geometry.Rectangle;
         Crop    : Geometry.Rectangle;
         Candidate : Geometry.Rectangle;
         Unit    : Long_Float := 1.0;
         Turn    : Page_Rotation := 0;

         procedure Fail (Id : Diag.Code) is
         begin
            Op.Fail (Id, Invalid_Document, Result, Long_Long_Integer (Data.Ref.Number));
         end Fail;
      begin
         --  MediaBox (required, inherited).
         Read_Box (Walk, Data.Media_Box, Media, Valid, Result);
         if Result /= Success then
            Messages := Op.Messages.all;
            return;
         end if;
         if not Valid then
            Fail (Diag.Page_Box_Invalid);
            Messages := Op.Messages.all;
            return;
         end if;
         Page.Boxes (Media_Box) := Media;
         --  CropBox: default MediaBox, clipped to it.
         Crop := Media;
         if not Objects.Is_Null (Data.Crop_Box) then
            Read_Box (Walk, Data.Crop_Box, Candidate, Valid, Result);
            if Result = Success and then Valid then
               Geometry.Intersect (Candidate, Media, Crop, Empty);
               Valid := not Empty;
            end if;
            if Result /= Success or else not Valid then
               if Result = Success then
                  Fail (Diag.Page_Box_Invalid);
               end if;
               Messages := Op.Messages.all;
               return;
            end if;
         end if;
         Page.Boxes (Crop_Box) := Crop;
         --  Bleed, Trim, Art: not inherited; default CropBox, clipped to MediaBox.
         for Kind in Bleed_Box .. Art_Box loop
            declare
               Key : constant String :=
                 (case Kind is
                     when Bleed_Box => "BleedBox",
                     when Trim_Box  => "TrimBox",
                     when others    => "ArtBox");
               Own : Geometry.Rectangle := Crop;
            begin
               if Objects.Has_Key (Data.Dictionary, Key) then
                  Read_Box (Walk, Objects.Get (Data.Dictionary, Key), Candidate, Valid, Result);
                  if Result /= Success then
                     Messages := Op.Messages.all;
                     return;
                  end if;
                  if Valid then
                     Geometry.Intersect (Candidate, Media, Own, Empty);
                     Valid := not Empty;
                  end if;
                  if not Valid then
                     Own := Crop;
                     Op.Messages.Add (Diag.Page_Box_Invalid, Diag.Warning, Long_Long_Integer (Data.Ref.Number));
                  end if;
               end if;
               Page.Boxes (Kind) := Own;
            end;
         end loop;
         --  Rotate (inherited): integer multiple of 90.
         if not Objects.Is_Null (Data.Rotate) then
            declare
               Value : Objects.Object;
            begin
               Walk.Direct (Data.Rotate, Value, Result);
               if Result /= Success then
                  Messages := Op.Messages.all;
                  return;
               end if;
               if Objects.Kind (Value) /= Objects.Integer_Object or else Objects.Integer_Value (Value) mod 90 /= 0 then
                  Fail (Diag.Page_Rotation_Invalid);
                  Messages := Op.Messages.all;
                  return;
               end if;
               Turn := Natural (Objects.Integer_Value (Value) mod 360);
            end;
         end if;
         --  UserUnit (page only).
         if Objects.Has_Key (Data.Dictionary, "UserUnit") then
            declare
               Value : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Data.Dictionary, "UserUnit"), Value, Result);
               if Result /= Success then
                  Messages := Op.Messages.all;
                  return;
               end if;
               if not Objects.Is_Number (Value) or else not Geometry.Is_Finite (Objects.Number_Value (Value))
                 or else Objects.Number_Value (Value) <= 0.0 or else Objects.Number_Value (Value) > Max_User_Unit
               then
                  Fail (Diag.Page_User_Unit_Invalid);
                  Messages := Op.Messages.all;
                  return;
               end if;
               Unit := Objects.Number_Value (Value);
            end;
         end if;
         declare
            U   : constant Long_Float := Unit;
            X0  : constant Long_Float := Crop.Lower_Left.X;
            Y0  : constant Long_Float := Crop.Lower_Left.Y;
            W   : constant Long_Float := U * Geometry.Width (Crop);
            H   : constant Long_Float := U * Geometry.Height (Crop);
            Max : constant Long_Float := Long_Float (Op.Profile.Page_Coordinate_Magnitude);
         begin
            if not Geometry.Is_Finite (W) or else not Geometry.Is_Finite (H) or else W > Max or else H > Max then
               Fail (Diag.Page_User_Unit_Invalid);
               Messages := Op.Messages.all;
               return;
            end if;
            Page.To_Canonical :=
              (case Turn is
                  when 0   => (A => U, B => 0.0, C => 0.0, D => U, E => -U * X0, F => -U * Y0),
                  when 90  => (A => 0.0, B => -U, C => U, D => 0.0, E => -U * Y0, F => W + U * X0),
                  when 180 => (A => -U, B => 0.0, C => 0.0, D => -U, E => W + U * X0, F => H + U * Y0),
                  when others => (A => 0.0, B => U, C => -U, D => 0.0, E => H + U * Y0, F => -U * X0));
            Geometry.Invert (Page.To_Canonical, Page.From_Canonical, Valid);
            if not Valid then
               Fail (Diag.Page_User_Unit_Invalid);
               Messages := Op.Messages.all;
               return;
            end if;
            if Turn in 90 | 270 then
               Page.Width := H;
               Page.Height := W;
            else
               Page.Width := W;
               Page.Height := H;
            end if;
         end;
         if Objects.Is_Null (Data.Resources) then
            Op.Messages.Add (Diag.Resource_Missing, Diag.Warning, Long_Long_Integer (Data.Ref.Number));
         end if;
         Page.Index := Index;
         Page.Rotation := Turn;
         Page.User_Unit := Unit;
         Messages := Op.Messages.all;
         Result := Success;
      end;
   end Get;

   procedure Get
     (Doc    : Documents.Document;
      Index  : Positive;
      Page   : out Page_Descriptor;
      Result : out Status)
   is
      Ignored : Diagnostics.Diagnostic_List;
   begin
      Get (Doc, Index, Page, Ignored, Result);
   end Get;

   function Device_Transform (Page : Page_Descriptor; DPI : Long_Float) return Geometry.Matrix is
      S : constant Long_Float := DPI / 72.0;
   begin
      return (A => S, B => 0.0, C => 0.0, D => -S, E => 0.0, F => Page.Height * S);
   end Device_Transform;

   procedure Pixel_Size
     (Page   : Page_Descriptor;
      DPI    : Long_Float;
      Width  : out Natural;
      Height : out Natural;
      Result : out Status)
   is
      --  Size points at DPI, rounded outward; False when not representable.
      --  The bound is checked by division first so nothing overflows.
      function Outward (Size : Long_Float; Count : out Natural) return Boolean is
         Scale   : constant Long_Float := DPI / 72.0;
         Value   : Long_Float;
         Nearest : Long_Float;
      begin
         Count := 0;
         if not Geometry.Is_Finite (Size) or else Size < 0.0
           or else (Size > 0.0 and then Scale > Long_Float (Natural'Last) / Size)
         then
            return False;
         end if;
         Value := Size * Scale;
         Nearest := Long_Float'Rounding (Value);
         if abs (Value - Nearest) <= 1.0E-9 * Long_Float'Max (1.0, Value) then
            Count := Natural (Nearest);
         else
            Count := Natural (Long_Float'Ceiling (Value));
         end if;
         return True;
      end Outward;
   begin
      Width := 0;
      Height := 0;
      if not Geometry.Is_Finite (DPI) or else DPI <= 0.0 then
         Result := Invalid_Argument;
         return;
      end if;
      if Outward (Page.Width, Width) and then Outward (Page.Height, Height) then
         Result := Success;
      else
         Width := 0;
         Height := 0;
         Result := Invalid_Argument;
      end if;
   end Pixel_Size;

end Pdflib.Pages;
