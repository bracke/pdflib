with Pdflib.Diagnostics;
with Pdflib.Geometry;
with Pdflib.Internal.Objects;

package body Pdflib.Internal.Page_Geometry is

   use type Objects.Object_Kind;
   use Pdflib.Pages;

   package Diag renames Pdflib.Diagnostics;

   Max_User_Unit : constant := 75_000.0;

   --  Reads a rectangle; Valid is False (with no diagnostic) when it is not
   --  a 4-number array of finite values with positive area. A finite value
   --  beyond the profile's Page_Coordinate_Magnitude is a limit, not a
   --  malformed box: Result is then Resource_Limit_Exceeded.
   procedure Read_Box
     (Walk   : in out Resolver.Traversal;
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
            if not Geometry.Is_Finite (Numbers (K)) then
               return;
            elsif abs Numbers (K) > Magnitude then
               Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
         end;
      end loop;
      Box := Geometry.Normalize (Numbers (1), Numbers (2), Numbers (3), Numbers (4));
      Valid := Geometry.Width (Box) > 0.0 and then Geometry.Height (Box) > 0.0;
   end Read_Box;

   procedure Describe
     (Walk   : in out Resolver.Traversal;
      Data   : Page_Tree.Page_Entry;
      Index  : Positive;
      Page   : out Pages.Page_Descriptor;
      Result : out Status)
   is
      Valid   : Boolean;
      Empty   : Boolean;
      Media   : Geometry.Rectangle;
      Crop    : Geometry.Rectangle;
      Candidate : Geometry.Rectangle;
      Unit    : Long_Float := 1.0;
      Turn    : Page_Rotation := 0;
      Ok      : Boolean;

      procedure Fail (Id : Diag.Code) is
      begin
         Walk.Op.Fail (Id, Invalid_Document, Result, Object => Long_Long_Integer (Data.Ref.Number),
                       Generation => Long_Long_Integer (Data.Ref.Generation));
      end Fail;

      --  Reads the required, inherited MediaBox into Media.
      procedure Read_Media (Continue : out Boolean) is
      begin
         Continue := False;
         Read_Box (Walk, Data.Media_Box, Media, Valid, Result);
         if Result /= Success then
            return;
         end if;
         if not Valid then
            Fail (Diag.Page_Box_Invalid);
            return;
         end if;
         Page.Boxes (Media_Box) := Media;
         Continue := True;
      end Read_Media;

      --  Reads the CropBox into Crop: default MediaBox, clipped to it.
      procedure Read_Crop (Continue : out Boolean) is
      begin
         Continue := False;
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
               return;
            end if;
         end if;
         Page.Boxes (Crop_Box) := Crop;
         Continue := True;
      end Read_Crop;

      --  Reads Bleed, Trim and Art boxes: not inherited; default CropBox, clipped to MediaBox.
      procedure Read_Other_Boxes (Continue : out Boolean) is
      begin
         Continue := False;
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
                     return;
                  end if;
                  if Valid then
                     Geometry.Intersect (Candidate, Media, Own, Empty);
                     Valid := not Empty;
                  end if;
                  if not Valid then
                     Own := Crop;
                     Walk.Op.Note (Diag.Page_Box_Invalid, Diag.Warning,
                                   Object => Long_Long_Integer (Data.Ref.Number),
                                   Generation => Long_Long_Integer (Data.Ref.Generation));
                  end if;
               end if;
               Page.Boxes (Kind) := Own;
            end;
         end loop;
         Continue := True;
      end Read_Other_Boxes;

      --  Reads the inherited Rotate entry into Turn: an integer multiple of 90.
      procedure Read_Rotate (Continue : out Boolean) is
      begin
         Continue := False;
         if not Objects.Is_Null (Data.Rotate) then
            declare
               Value : Objects.Object;
            begin
               Walk.Direct (Data.Rotate, Value, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Value) /= Objects.Integer_Object or else Objects.Integer_Value (Value) mod 90 /= 0
               then
                  Fail (Diag.Page_Rotation_Invalid);
                  return;
               end if;
               Turn := Natural (Objects.Integer_Value (Value) mod 360);
            end;
         end if;
         Continue := True;
      end Read_Rotate;

      --  Reads the page-only UserUnit entry into Unit.
      procedure Read_User_Unit (Continue : out Boolean) is
      begin
         Continue := False;
         if Objects.Has_Key (Data.Dictionary, "UserUnit") then
            declare
               Value : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Data.Dictionary, "UserUnit"), Value, Result);
               if Result /= Success then
                  return;
               end if;
               if not Objects.Is_Number (Value) or else not Geometry.Is_Finite (Objects.Number_Value (Value))
                 or else Objects.Number_Value (Value) <= 0.0 or else Objects.Number_Value (Value) > Max_User_Unit
               then
                  Fail (Diag.Page_User_Unit_Invalid);
                  return;
               end if;
               Unit := Objects.Number_Value (Value);
            end;
         end if;
         Continue := True;
      end Read_User_Unit;

      --  Computes the canonical transforms and the rotated page size from Crop, Unit and Turn.
      procedure Set_Transform (Continue : out Boolean) is
         U   : constant Long_Float := Unit;
         X0  : constant Long_Float := Crop.Lower_Left.X;
         Y0  : constant Long_Float := Crop.Lower_Left.Y;
         W   : constant Long_Float := U * Geometry.Width (Crop);
         H   : constant Long_Float := U * Geometry.Height (Crop);
         Max : constant Long_Float := Long_Float (Walk.Op.Profile.Page_Coordinate_Magnitude);
      begin
         Continue := False;
         if not Geometry.Is_Finite (W) or else not Geometry.Is_Finite (H) then
            Fail (Diag.Page_User_Unit_Invalid);
            return;
         elsif W > Max or else H > Max then
            --  A valid page larger than the profile allows.
            Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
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
            return;
         end if;
         if Turn in 90 | 270 then
            Page.Width := H;
            Page.Height := W;
         else
            Page.Width := W;
            Page.Height := H;
         end if;
         Continue := True;
      end Set_Transform;
   begin
      Page := (others => <>);
      Read_Media (Ok);
      if not Ok then
         return;
      end if;
      Read_Crop (Ok);
      if not Ok then
         return;
      end if;
      Read_Other_Boxes (Ok);
      if not Ok then
         return;
      end if;
      Read_Rotate (Ok);
      if not Ok then
         return;
      end if;
      Read_User_Unit (Ok);
      if not Ok then
         return;
      end if;
      Set_Transform (Ok);
      if not Ok then
         return;
      end if;
      if Objects.Is_Null (Data.Resources) then
         Walk.Op.Note (Diag.Resource_Missing, Diag.Warning, Object => Long_Long_Integer (Data.Ref.Number),
                       Generation => Long_Long_Integer (Data.Ref.Generation));
      end if;
      Page.Index := Index;
      Page.Rotation := Turn;
      Page.User_Unit := Unit;
      Page.Index := Index;
      Page.Rotation := Turn;
      Page.User_Unit := Unit;
      Result := Success;
   end Describe;

end Pdflib.Internal.Page_Geometry;
