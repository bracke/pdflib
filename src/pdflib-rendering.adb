with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Optional_Content_States;
with Pdflib.Internal.Render_Engine;
with Pdflib.Internal.Scan;

package body Pdflib.Rendering is

   package DD renames Pdflib.Internal.Display_Data;
   package Engine renames Pdflib.Internal.Render_Engine;

   use type DD.Snapshot_Access;
   use type Engine.Transfer_Map_Access;

   procedure Free_Bytes is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   ---------------------------------------------------------------------
   --  Surfaces

   function Is_Empty (Item : Surface) return Boolean is (Item.Data = null);
   function Width (Item : Surface) return Natural is (if Item.Data = null then 0 else Item.Region.Width);
   function Height (Item : Surface) return Natural is (if Item.Data = null then 0 else Item.Region.Height);
   function Stride (Item : Surface) return Natural is
     (if Item.Data = null then 0 else Item.Region.Width * Bytes_Per_Pixel (Item.Format));
   function Format (Item : Surface) return Pixel_Format is (Item.Format);
   function Area (Item : Surface) return Pixel_Rectangle is (Item.Region);

   function Pixel (Item : Surface; X, Y : Natural) return Pixel_Value is
      Base : constant Natural := Item.Data'First + Y * Stride (Item) + X * Bytes_Per_Pixel (Item.Format);
   begin
      if Item.Format = RGB8 then
         return (Item.Data (Base), Item.Data (Base + 1), Item.Data (Base + 2), 255);
      else
         return (Item.Data (Base), Item.Data (Base + 1), Item.Data (Base + 2), Item.Data (Base + 3));
      end if;
   end Pixel;

   function Bytes (Item : Surface) return Byte_Array is
     (if Item.Data = null then [1 .. 0 => 0] else Item.Data.all);

   procedure Clear (Item : in out Surface) is
   begin
      Free_Bytes (Item.Data);
      Item.Pool.Release_All;
      Item.Region := (others => <>);
   end Clear;

   overriding procedure Finalize (Item : in out Surface) is
   begin
      Clear (Item);
   end Finalize;

   ---------------------------------------------------------------------
   --  Transforms

   function Page_Transform (List : Display_Lists.Display_List; DPI : Long_Float) return Geometry.Matrix is
      S : constant Long_Float := DPI / 72.0;
   begin
      return (A => S, B => 0.0, C => 0.0, D => -S, E => 0.0, F => List.Page_Height * S);
   end Page_Transform;

   --  Size points at Scale pixels per point, rounded outward.
   function Outward (Size, Scale : Long_Float; Count : out Natural) return Boolean is
      Value   : Long_Float;
      Nearest : Long_Float;
   begin
      Count := 0;
      if not Geometry.Is_Finite (Size) or else not Geometry.Is_Finite (Scale) or else Size < 0.0 or else Scale <= 0.0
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

   procedure Page_Region
     (List   : Display_Lists.Display_List;
      DPI    : Long_Float;
      Region : out Pixel_Rectangle;
      Result : out Status)
   is
      W, H : Natural;
   begin
      Region := (others => <>);
      --  'Valid is False for an infinity or a NaN (Is_Finite would fail its
      --  own parameter's validity check instead).
      if not DPI'Valid or else DPI <= 0.0
        or else not Outward (List.Page_Width, DPI / 72.0, W) or else not Outward (List.Page_Height, DPI / 72.0, H)
      then
         Result := Invalid_Argument;
         return;
      end if;
      Region := (0, 0, W, H);
      Result := Success;
   end Page_Region;

   ---------------------------------------------------------------------
   --  Core: validated region -> quantized bytes in scratch

   Grid_Of : constant array (Antialiasing) of Internal.Scan.Grid_Size :=
     [Aliased_1x1 => 1, Grid_2x2 => 2, Grid_4x4 => 4, Grid_8x8 => 8];

   --  Validates the region and options against the snapshot's profile.
   function Check
     (Data : DD.Snapshot; Region : Pixel_Rectangle; Options : Render_Options) return Status is
   begin
      if Region.Width = 0 or else Region.Height = 0
        or else (Options.Format = RGB8 and then Options.Background = Transparent)
        or else not Options.Optional_Content.Zoom'Valid or else Options.Optional_Content.Zoom < 0.0
      then
         return Invalid_Argument;
      end if;
      if Long_Long_Integer (Region.X) + Long_Long_Integer (Region.Width) > Long_Long_Integer (Integer'Last)
        or else Long_Long_Integer (Region.Y) + Long_Long_Integer (Region.Height) > Long_Long_Integer (Integer'Last)
      then
         return Invalid_Argument;
      end if;
      if Region.Width > Natural (Data.Profile.Output_Width) or else Region.Height > Natural (Data.Profile.Output_Height)
        or else Long_Long_Integer (Region.Width) * Long_Long_Integer (Region.Height)
                > Long_Long_Integer (Data.Profile.Output_Pixels)
      then
         return Resource_Limit_Exceeded;
      end if;
      return Success;
   end Check;

   --  Converts premultiplied sRGB working pixels to Profile's device RGB.
   procedure To_Device (Band : in out Engine.Float_Array; Profile : Colour_Profiles.Output_Profile) is
      function Unit (V : Float) return Colour_Profiles.Component is
        (Long_Float (Float'Max (0.0, Float'Min (1.0, V))));
   begin
      for K in 0 .. Band'Length / 4 - 1 loop
         declare
            At_Pixel : constant Natural := Band'First + 4 * K;
            A        : constant Float := Band (At_Pixel + 3);
         begin
            if A > 0.0 then
               declare
                  R : Colour_Profiles.Component := Unit (Band (At_Pixel) / A);
                  G : Colour_Profiles.Component := Unit (Band (At_Pixel + 1) / A);
                  B : Colour_Profiles.Component := Unit (Band (At_Pixel + 2) / A);
               begin
                  Colour_Profiles.Convert (Profile, R, G, B);
                  Band (At_Pixel) := Float (R) * A;
                  Band (At_Pixel + 1) := Float (G) * A;
                  Band (At_Pixel + 2) := Float (B) * A;
               end;
            end if;
         end;
      end loop;
   end To_Device;

   --  Most cells of one band: the float working buffer of a render is at
   --  most Band_Cells * 16 bytes (16 MiB), whatever the output size.
   Band_Cells : constant := 1_048_576;

   --  Whether every coefficient of the matrix is finite ('Valid is False for an infinity or a NaN).
   function Finite (Device : Geometry.Matrix) return Boolean is
     (Device.A'Valid and then Device.B'Valid and then Device.C'Valid and then Device.D'Valid
      and then Device.E'Valid and then Device.F'Valid);

   --  The background the page is composed over.
   --  Renders one band, on ink plates when the page overprints and the options simulate it (SPECIFICATION D33).
   procedure Execute_Band
     (Data    : DD.Snapshot;
      Device  : Geometry.Matrix;
      Area    : Internal.Scan.Region;
      Options : Render_Options;
      Back    : Engine.Colour;
      Band    : in out Engine.Float_Array;
      Map     : Engine.Transfer_Map_Access;
      Shown   : Internal.Optional_Content_States.Flags_Access;
      Op      : in out Internal.Budgets.Operation;
      Result  : out Status) is
   begin
      if DD.Uses_Plates (Data, Options.Simulate_Overprint) then
         Engine.Execute_Plates (Data, Device, Area, Grid_Of (Options.Samples), Back, Band, Map, Shown, Op, Result,
                                Overprint => Options.Simulate_Overprint);
      else
         Engine.Execute (Data, Device, Area, Grid_Of (Options.Samples), Back, Band, Map, Shown, Op, Result,
                         Overprint => Options.Simulate_Overprint);
      end if;
   end Execute_Band;

   --  The usage settings of a render under Device: a zoom of 0.0 is the
   --  device pixels per canonical unit (SPECIFICATION D34).
   function Settings_For (Options : Render_Options; Device : Geometry.Matrix)
     return Pdflib.Optional_Content.Usage_Settings is
      use Ada.Numerics.Long_Elementary_Functions;
      Item : Pdflib.Optional_Content.Usage_Settings := Options.Optional_Content;
   begin
      if Item.Zoom = 0.0 then
         Item.Zoom := Sqrt (abs (Device.A * Device.D - Device.B * Device.C));
         if not Item.Zoom'Valid then
            Item.Zoom := Long_Float'Last;   --  the determinant overflowed
         end if;
      end if;
      return Item;
   end Settings_For;

   function Background_Of (Options : Render_Options) return Engine.Colour is
     (case Options.Background is
         when Opaque_White => (1.0, 1.0, 1.0, 1.0),
         when Transparent => (0.0, 0.0, 0.0, 0.0),
         when Opaque_Colour =>
           (Float (Options.Background_Red), Float (Options.Background_Green),
            Float (Options.Background_Blue), 1.0));

   --  Working bytes per cell of a band: four Float values, and the transfer
   --  map's entry when the page sets transfer functions.
   function Cell_Bytes (Data : DD.Snapshot) return Byte_Count is (if Data.Transfers.Is_Empty then 16 else 20);

   --  The transfer map of a band of Cells pixels, or null when the page sets no transfer function.
   function New_Map (Data : DD.Snapshot; Cells : Positive) return Engine.Transfer_Map_Access is
     (if Data.Transfers.Is_Empty then null else new Engine.Transfer_Map (0 .. Cells - 1));

   --  A rendered band to the output device: conversion to the output profile,
   --  then transfer functions, which act on the output device's components
   --  after compositing and conversion (ISO 32000-2 10.5, 11.7.5.2).
   procedure Finish_Band
     (Data    : DD.Snapshot;
      Band    : in out Engine.Float_Array;
      Map     : Engine.Transfer_Map_Access;
      Options : Render_Options;
      Op      : in out Internal.Budgets.Operation;
      Result  : out Status) is
   begin
      Result := Success;
      if Colour_Profiles.Is_Set (Options.Output) then
         To_Device (Band, Options.Output);
         Result := Op.Poll;
         if Result /= Success then
            return;
         end if;
      end if;
      if Map /= null then
         Engine.Apply_Transfers (Data, Map.all, Band);
      end if;
   end Finish_Band;

   --  Renders Region into Output (Height rows of Width * bpp bytes, packed),
   --  in horizontal bands of whole rows. A band is exactly a Render_Tile
   --  region, and tiles equal the whole render (P07-05, P14-04), so the
   --  output does not depend on the band height.
   procedure Compose
     (Data     : DD.Snapshot;
      Device   : Geometry.Matrix;
      Region   : Pixel_Rectangle;
      Options  : Render_Options;
      Cancel   : Cancellation.Token_Access;
      Output   : out Byte_Array_Access;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status)
   is
      Op     : Internal.Budgets.Operation;
      Cells  : constant Long_Long_Integer := Long_Long_Integer (Region.Width) * Long_Long_Integer (Region.Height);
      Bpp    : constant Positive := Bytes_Per_Pixel (Options.Format);
      Floats : Engine.Float_Access;
      Map    : Engine.Transfer_Map_Access;   --  only when the page sets transfer functions
      Back   : Engine.Colour;
      Shown  : Internal.Optional_Content_States.Flags_Access;   --  conditions of optional content that hold
   begin
      Output := null;
      Messages.Clear;
      --  'Valid is False for an infinity or a NaN; a non-finite caller value
      --  is an argument error, never a failed validity check further in.
      if not Finite (Device) then
         Messages.Add (Diagnostics.Invalid_Argument_Value, Diagnostics.Error);
         Result := Invalid_Argument;
         return;
      end if;
      Result := Check (Data, Region, Options);
      if Result /= Success then
         return;
      end if;
      Op.Start (Data.Session, Data.Profile, Cancel, Result => Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      Op.Set_Page (Data.Page_Index);
      Result := Op.Poll;   --  a token cancelled before the call is honoured at once
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      Back := Background_Of (Options);
      declare
         Band_Rows  : constant Positive :=
           Positive'Max (1, Natural'Min (Region.Height, Band_Cells / Natural'Max (1, Region.Width)));
         Band_Bytes : constant Byte_Count := Byte_Count (Region.Width) * Byte_Count (Band_Rows) * Cell_Bytes (Data);

         function Quantize (V : Float) return Byte is
           (Byte (Float'Rounding (Float'Max (0.0, Float'Min (1.0, V)) * 255.0)));

         Row : Natural := 0;
      begin
         Op.Reserve_Work (Byte_Count (Cells) * Byte_Count (Bpp) + Band_Bytes
                          + Internal.Optional_Content_States.Work_Bytes (Data.Layers), Result);
         if Result /= Success then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            Messages := Op.Messages.all;
            return;
         end if;
         Internal.Optional_Content_States.Evaluate
           (Data.Layers, Settings_For (Options, Device),
            Internal.Optional_Content_States.Event_Of (Options.Optional_Content.Event, Data.Built_Event), Shown);
         Output := new Byte_Array (1 .. Natural (Cells) * Bpp);
         Floats := new Engine.Float_Array (0 .. Region.Width * Band_Rows * 4 - 1);
         Map := New_Map (Data, Region.Width * Band_Rows);
         while Row < Region.Height loop
            declare
               Rows : constant Positive := Natural'Min (Band_Rows, Region.Height - Row);
               Band : Engine.Float_Array renames Floats (0 .. Region.Width * Rows * 4 - 1);
            begin
               Execute_Band
                 (Data, Device, (X0 => Region.X, Y0 => Region.Y + Row, Width => Region.Width, Height => Rows),
                  Options, Back, Band, Map, Shown, Op, Result);
               exit when Result /= Success;
               Finish_Band (Data, Band, Map, Options, Op, Result);
               exit when Result /= Success;
               for K in 0 .. Region.Width * Rows - 1 loop
                  for C in 0 .. Bpp - 1 loop
                     Output (1 + (Row * Region.Width + K) * Bpp + C) := Quantize (Band (4 * K + C));
                  end loop;
               end loop;
               Row := Row + Rows;
            end;
         end loop;
         if Result = Success and then not Data.Complete then
            Op.Messages.Flag (Diagnostics.Unsupported_Visible_Content);
            Result := Incomplete_Rendering;
         end if;
         if Result not in Success | Incomplete_Rendering then
            Free_Bytes (Output);
         end if;
      end;
      Engine.Free (Floats);
      Engine.Free (Map);
      Internal.Optional_Content_States.Free (Shown);
      Messages := Op.Messages.all;
   end Compose;

   procedure Into_Surface
     (List     : Display_Lists.Display_List;
      Device   : Geometry.Matrix;
      Region   : Pixel_Rectangle;
      Target   : in out Surface;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Render_Options;
      Cancel   : Cancellation.Token_Access)
   is
      Data   : constant DD.Snapshot_Access := DD.Get (List);
      Output : Byte_Array_Access;
   begin
      Clear (Target);
      Compose (Data.all, Device, Region, Options, Cancel, Output, Messages, Result);
      if Output = null then
         return;
      end if;
      declare
         Status_After : Status;
      begin
         Target.Pool.Bind (Data.Session, Data.Profile.Total_Live_Bytes);
         Target.Pool.Reserve (Byte_Count (Output'Length), Status_After);
         if Status_After /= Success then
            Free_Bytes (Output);
            Target.Pool.Release_All;
            Messages.Add (Diagnostics.Limit_Exceeded, Diagnostics.Error);
            Result := Resource_Limit_Exceeded;
            return;
         end if;
      end;
      Target.Data := Output;
      Target.Region := Region;
      Target.Format := Options.Format;
   end Into_Surface;

   procedure Render
     (List     : Display_Lists.Display_List;
      DPI      : Long_Float;
      Target   : in out Surface;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Render_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null)
   is
      Region : Pixel_Rectangle;
   begin
      Clear (Target);
      Messages.Clear;
      if not DPI'Valid or else DPI <= 0.0 then
         Result := Invalid_Argument;
         return;
      end if;
      Page_Region (List, DPI, Region, Result);
      if Result /= Success then
         return;
      end if;
      Into_Surface (List, Page_Transform (List, DPI), Region, Target, Messages, Result, Options, Cancel);
   end Render;

   procedure Render_Tile
     (List     : Display_Lists.Display_List;
      Device   : Geometry.Matrix;
      Region   : Pixel_Rectangle;
      Target   : in out Surface;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Render_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null)
   is
   begin
      Into_Surface (List, Device, Region, Target, Messages, Result, Options, Cancel);
   end Render_Tile;

   procedure Render_Into
     (List     : Display_Lists.Display_List;
      Device   : Geometry.Matrix;
      Region   : Pixel_Rectangle;
      Buffer   : in out Byte_Array;
      Stride   : Positive;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Render_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null)
   is
      Row_Bytes : constant Long_Long_Integer :=
        Long_Long_Integer (Region.Width) * Long_Long_Integer (Bytes_Per_Pixel (Options.Format));
      Output    : Byte_Array_Access;
   begin
      Messages.Clear;
      --  Everything about the caller buffer is checked before rendering.
      if Region.Width = 0 or else Region.Height = 0 or else Long_Long_Integer (Stride) < Row_Bytes
        or else (Long_Long_Integer (Region.Height) - 1) * Long_Long_Integer (Stride) + Row_Bytes
                > Long_Long_Integer (Buffer'Length)
      then
         Messages.Add (Diagnostics.Invalid_Argument_Value, Diagnostics.Error);
         Result := Invalid_Argument;
         return;
      end if;
      Compose (DD.Get (List).all, Device, Region, Options, Cancel, Output, Messages, Result);
      if Output = null then
         return;
      end if;
      for Row in 0 .. Region.Height - 1 loop
         declare
            From : constant Natural := 1 + Row * Natural (Row_Bytes);
            To   : constant Natural := Buffer'First + Row * Stride;
         begin
            Buffer (To .. To + Natural (Row_Bytes) - 1) := Output (From .. From + Natural (Row_Bytes) - 1);
         end;
      end loop;
      Free_Bytes (Output);
   end Render_Into;

   procedure Thumbnail
     (List       : Display_Lists.Display_List;
      Max_Width  : Positive;
      Max_Height : Positive;
      Target     : in out Surface;
      Messages   : out Diagnostics.Diagnostic_List;
      Result     : out Status;
      Options    : Render_Options := Default_Options;
      Cancel     : Cancellation.Token_Access := null)
   is
      W     : constant Long_Float := List.Page_Width;
      H     : constant Long_Float := List.Page_Height;
      Scale : Long_Float;
      Px_W  : Natural;
      Px_H  : Natural;
   begin
      Clear (Target);
      Messages.Clear;
      if not (W > 0.0) or else not (H > 0.0) then
         Result := Invalid_Argument;
         return;
      end if;
      Scale := Long_Float'Min (Long_Float (Max_Width) / W, Long_Float (Max_Height) / H);
      if not Outward (W, Scale, Px_W) or else not Outward (H, Scale, Px_H) then
         Result := Invalid_Argument;
         return;
      end if;
      Px_W := Natural'Max (1, Natural'Min (Px_W, Max_Width));
      Px_H := Natural'Max (1, Natural'Min (Px_H, Max_Height));
      Into_Surface
        (List, (A => Scale, B => 0.0, C => 0.0, D => -Scale, E => 0.0, F => H * Scale), (0, 0, Px_W, Px_H),
         Target, Messages, Result, Options, Cancel);
   end Thumbnail;

end Pdflib.Rendering;
