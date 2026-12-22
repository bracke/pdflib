with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Page_Geometry;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;

package body Pdflib.Pages is

   use type Internal.Document_State.State_Access;

   function Count (Doc : Documents.Document) return Natural is
     (Internal.Page_Tree.Count (Internal.Document_State.Get (Doc).Pages));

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
      Internal.Document_State.Begin_Query (State, Op, null, Result, Page => Index);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
      begin
         Internal.Page_Geometry.Describe (Walk, Internal.Page_Tree.Element (State.Pages, Index), Index, Page, Result);
         Messages := Op.Messages.all;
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
