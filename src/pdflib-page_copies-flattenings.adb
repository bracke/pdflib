with Ada.Strings.Unbounded;
with Pdflib.Internal.Appearances;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Deflate_Output;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Pages;

package body Pdflib.Page_Copies.Flattenings is

   use Ada.Strings.Unbounded;
   use type Internal.Objects.Object_Kind;
   use type Internal.Objects.Object_Number;
   use type Internal.Document_State.State_Access;

   package Objects renames Internal.Objects;

   function To_Bytes (Text : String) return Byte_Array is
     (Byte_Array'[for C of Text => Byte (Character'Pos (C))]);

   function Name (Text : String) return Objects.Object is (Objects.Make_Name (To_Bytes (Text)));

   --  X with at most four decimals, as content streams write numbers.
   function Num (X : Long_Float) return String is
      R : constant Long_Long_Integer := Long_Long_Integer (X * 10_000.0);
      A : constant Long_Long_Integer := abs R;
      I : constant String := Long_Long_Integer'Image (A / 10_000);
      F : constant String := Long_Long_Integer'Image (10_000 + A mod 10_000);
   begin
      return (if R < 0 then "-" else "") & I (I'First + 1 .. I'Last) & "." & F (F'First + 2 .. F'Last);
   end Num;

   --  The numbers of a rectangle (four) or a matrix (six).
   type Coefficients is array (1 .. 6) of Long_Float;

   --  Standard annotation subtypes, for which Invisible does not apply (ISO 32000-2 12.5.3).
   function Standard_Kind (Name : String) return Boolean is
     (Name in "Text" | "Link" | "FreeText" | "Line" | "Square" | "Circle" | "Polygon" | "PolyLine"
        | "Highlight" | "Underline" | "Squiggly" | "StrikeOut" | "Caret" | "Stamp" | "Ink" | "Popup"
        | "FileAttachment" | "Sound" | "Movie" | "Screen" | "Widget" | "PrinterMark" | "TrapNet"
        | "Watermark" | "3D" | "Redact" | "Projection" | "RichMedia");

   --  Whether X can be written: finite and of a size a page uses.
   function Usable (X : Long_Float) return Boolean is (X'Valid and then abs X <= 1.0E7);

   procedure Write
     (Doc     : Documents.Document;
      Emit    : not null access procedure (Data : Byte_Array);
      Result  : out Status;
      Done    : out Report;
      Cancel  : Cancellation.Token_Access := null;
      Protect : access constant Security.Protection := null)
   is
      State     : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Replacing : Replacement_Maps.Map;
      Next_New  : Objects.Object_Number := Objects.Max_Object_Number;
      --  The stream "q" that every changed page's content begins with, once made.
      Head      : Objects.Object_Number := 0;
      Drawn_Count : Natural := 0;

      --  A new object's number, or 0 (and Result set) when the numbers run into the source's.
      function Allocate (Walk : Internal.Resolver.Traversal) return Objects.Object_Number is
      begin
         if Next_New <= Objects.Object_Number (Internal.Resolver.Index (Walk.Owner).Count) + 2 then
            Result := Resource_Limit_Exceeded;
            return 0;
         end if;
         Next_New := Next_New - 1;
         return Next_New + 1;
      end Allocate;

      --  A new stream object Number holding Data compressed, with the entries of Dict.
      procedure Put_Stream (Number : Objects.Object_Number; Data : Byte_Array; Dict : Objects.Object) is
         Packed  : Internal.Byte_Array_Access;
         Builder : Objects.Dictionary_Builder;
         Value   : Objects.Object;
         Fresh   : Boolean;
      begin
         Internal.Deflate_Output.Compress (Data, Packed, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Dict) = Objects.Dictionary_Object then
            for I in 1 .. Objects.Length (Dict) loop
               Builder.Insert (Objects.Key_At (Dict, I), Objects.Value_At (Dict, I), Fresh);
            end loop;
         end if;
         Builder.Insert ("Filter", Name ("FlateDecode"), Fresh);
         Builder.Finish (Value);
         Replacing.Include (Number, (Value => Value, Is_Stream => True, Data => Byte_Holders.To_Holder (Packed.all)));
         Internal.Deflate_Output.Free (Packed);
      end Put_Stream;

      --  The page Page with its annotations other than links drawn into its content and taken off.
      procedure Flatten_Page (Page : Positive) is
         Op    : aliased Internal.Budgets.Operation;
         Entry_Value : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
         Annots : Objects.Object;
         Kept   : Objects.Array_Builder;
         Kept_Count : Natural := 0;
         Removed : Natural := 0;
         --  The resource names of the drawn appearances, and the operators that draw them.
         Names  : Objects.Dictionary_Builder;
         Named  : Natural := 0;
         Draws  : Unbounded_String;
         --  The optional content of the annotation being drawn (null for none), and the page's new /Properties
         --  entries that name the optional content of the drawn annotations.
         Current_OC : Objects.Object := Objects.Null_Value;
         Properties : Objects.Dictionary_Builder;
         Marked_Count : Natural := 0;
      begin
         Internal.Document_State.Begin_Query (State, Op, Cancel, Result, Page => Page);
         if Result /= Success then
            return;
         end if;
         declare
            Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);

            --  Entry Key of Dict, resolved; null when absent or on failure.
            function Entry_Of (Dict : Objects.Object; Key : String) return Objects.Object is
               Item : Objects.Object := Objects.Null_Value;
            begin
               if Result = Success and then Objects.Kind (Dict) in Objects.Dictionary_Object | Objects.Stream_Object
               then
                  Walk.Direct (Objects.Get ((if Objects.Kind (Dict) = Objects.Stream_Object
                                             then Objects.Stream_Dictionary (Dict) else Dict), Key), Item, Result);
               end if;
               return (if Result = Success then Item else Objects.Null_Value);
            end Entry_Of;

            --  The N numbers of the array Item, or False.
            generic
               N : Positive;
            procedure Numbers_Of (Item : Objects.Object; Into : out Coefficients; Valid : out Boolean);

            procedure Numbers_Of (Item : Objects.Object; Into : out Coefficients; Valid : out Boolean)
            is
            begin
               Into := [others => 0.0];
               Valid := Objects.Kind (Item) = Objects.Array_Object and then Objects.Length (Item) = N
                 and then (for all K in 1 .. N => Objects.Is_Number (Objects.Element (Item, K)));
               for K in 1 .. (if Valid then N else 0) loop
                  Into (K) := Objects.Number_Value (Objects.Element (Item, K));
                  Valid := Valid and then Usable (Into (K));
               end loop;
            end Numbers_Of;
            procedure Four is new Numbers_Of (4);
            procedure Six is new Numbers_Of (6);

            --  The normal appearance of the annotation Dict, selected by /AS from a state dictionary, as the page
            --  is drawn: a stream; null with Synthesized when the annotation has none, so one is made from its
            --  entries; else null, nothing being drawn.
            procedure Appearance (Dict : Objects.Object; Form : out Objects.Object; Synthesized : out Boolean) is
               Normal : constant Objects.Object := Entry_Of (Entry_Of (Dict, "AP"), "N");
               State_Name : constant Objects.Object := Entry_Of (Dict, "AS");
            begin
               Form := Objects.Null_Value;
               Synthesized := False;
               if Objects.Kind (Normal) = Objects.Stream_Object then
                  Form := Normal;
               elsif Objects.Kind (Normal) = Objects.Dictionary_Object then
                  if Objects.Kind (State_Name) = Objects.Name_Object then
                     declare
                        Chosen : constant Objects.Object := Entry_Of (Normal, Objects.Name_Text (State_Name));
                     begin
                        if Objects.Kind (Chosen) = Objects.Stream_Object then
                           Form := Chosen;
                        end if;
                     end;
                  end if;
               else
                  Synthesized := Result = Success;
               end if;
            end Appearance;

            --  Draws the form XObject Number with the transformation Placement ("" for none), inside the
            --  annotation's optional content when it has one.
            procedure Place (Number : Objects.Object_Number; Placement : String) is
               Fresh : Boolean;
               Label : constant String := "PdflibFlat" & Ada.Strings.Unbounded.To_String
                 (Ada.Strings.Unbounded.Trim (To_Unbounded_String (Natural'Image (Named + 1)), Ada.Strings.Both));
               Draw_Text : constant String := "q " & Placement & "/" & Label & " Do Q" & ASCII.LF;
            begin
               Named := Named + 1;
               Names.Insert (Label, Objects.Make_Reference ((Number, 0)), Fresh);
               if Objects.Is_Null (Current_OC) then
                  Append (Draws, Draw_Text);
               else
                  declare
                     Tag : constant String := "PdflibOC" & Ada.Strings.Unbounded.To_String
                       (Ada.Strings.Unbounded.Trim (To_Unbounded_String (Natural'Image (Marked_Count + 1)),
                                                    Ada.Strings.Both));
                  begin
                     Marked_Count := Marked_Count + 1;
                     Properties.Insert (Tag, Current_OC, Fresh);
                     Append (Draws, "/OC /" & Tag & " BDC " & Draw_Text & "EMC" & ASCII.LF);
                  end;
               end if;
               Drawn_Count := Drawn_Count + 1;
            end Place;

            --  Draws the appearance pdflib makes from the annotation Dict's own entries (SPECIFICATION D18, D21),
            --  which is in default user space.
            procedure Draw_Synthesized (Dict : Objects.Object; Kind_Name : Objects.Object) is
               Content : Unbounded_String;
               Resources : Objects.Object;
               Kind : Internal.Appearances.Outcome;
               Builder : Objects.Dictionary_Builder;
               Copy : Objects.Object;
               Fresh : Boolean;
               Number : Objects.Object_Number;
               Box : Objects.Array_Builder;
               Reach : constant Long_Float := Long_Float (Internal.Budgets.Profile (Op).Page_Coordinate_Magnitude);
               use type Internal.Appearances.Outcome;
            begin
               Internal.Appearances.Synthesize
                 (Walk, Dict, (if Objects.Kind (Kind_Name) = Objects.Name_Object then Objects.Name_Text (Kind_Name)
                               else ""),
                  State.Catalog, Natural (Internal.Budgets.Profile (Op).Path_Segments), Reach, Content, Resources,
                  Kind, Result);
               if Result /= Success then
                  return;
               elsif Kind = Internal.Appearances.Too_Large then
                  Result := Resource_Limit_Exceeded;
                  return;
               elsif Kind /= Internal.Appearances.Drawn then
                  return;   --  nothing to draw, or nothing pdflib can draw
               end if;
               Number := Allocate (Walk);
               if Number = 0 then
                  return;
               end if;
               Builder.Insert ("Type", Name ("XObject"), Fresh);
               Builder.Insert ("Subtype", Name ("Form"), Fresh);
               --  The whole of default user space that a page may use.
               Box.Append (Objects.Make_Real (-Reach));
               Box.Append (Objects.Make_Real (-Reach));
               Box.Append (Objects.Make_Real (Reach));
               Box.Append (Objects.Make_Real (Reach));
               Box.Finish (Copy);
               Builder.Insert ("BBox", Copy, Fresh);
               if Objects.Kind (Resources) = Objects.Dictionary_Object then
                  Builder.Insert ("Resources", Resources, Fresh);
               end if;
               Builder.Finish (Copy);
               Put_Stream (Number, To_Bytes (To_String (Content)), Copy);
               if Result = Success then
                  Place (Number, "");
               end if;
            end Draw_Synthesized;

            --  Draws the appearance Form of an annotation whose rectangle is Rect_Value (ISO 32000-2 12.5.5).
            procedure Draw (Form : Objects.Object; Rect_Value : Objects.Object) is
               Dict : constant Objects.Object := Objects.Stream_Dictionary (Form);
               R, B, M : Coefficients;
               Has_Rect, Has_Box, Has_Matrix : Boolean;
               Data : Internal.Byte_Buffers.Owned;
            begin
               Four (Rect_Value, R, Has_Rect);
               Four (Entry_Of (Form, "BBox"), B, Has_Box);
               Six (Entry_Of (Form, "Matrix"), M, Has_Matrix);
               if Result /= Success or else not Has_Rect or else not Has_Box then
                  return;
               end if;
               if not Has_Matrix then
                  M := [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
               end if;
               declare
                  --  The bounding box's corners through the form's matrix, and the box around them.
                  function X (U, V : Long_Float) return Long_Float is (M (1) * U + M (3) * V + M (5));
                  function Y (U, V : Long_Float) return Long_Float is (M (2) * U + M (4) * V + M (6));
                  XS : constant array (1 .. 4) of Long_Float :=
                    [X (B (1), B (2)), X (B (3), B (2)), X (B (1), B (4)), X (B (3), B (4))];
                  YS : constant array (1 .. 4) of Long_Float :=
                    [Y (B (1), B (2)), Y (B (3), B (2)), Y (B (1), B (4)), Y (B (3), B (4))];
                  X0 : constant Long_Float := Long_Float'Min (Long_Float'Min (XS (1), XS (2)),
                                                              Long_Float'Min (XS (3), XS (4)));
                  X1 : constant Long_Float := Long_Float'Max (Long_Float'Max (XS (1), XS (2)),
                                                              Long_Float'Max (XS (3), XS (4)));
                  Y0 : constant Long_Float := Long_Float'Min (Long_Float'Min (YS (1), YS (2)),
                                                              Long_Float'Min (YS (3), YS (4)));
                  Y1 : constant Long_Float := Long_Float'Max (Long_Float'Max (YS (1), YS (2)),
                                                              Long_Float'Max (YS (3), YS (4)));
                  Left   : constant Long_Float := Long_Float'Min (R (1), R (3));
                  Bottom : constant Long_Float := Long_Float'Min (R (2), R (4));
                  Width  : constant Long_Float := abs (R (3) - R (1));
                  Height : constant Long_Float := abs (R (4) - R (2));
               begin
                  if X1 - X0 < 1.0E-6 or else Y1 - Y0 < 1.0E-6 or else Width < 1.0E-6 or else Height < 1.0E-6 then
                     return;   --  nothing to see
                  end if;
                  Internal.Filters.Decode_Stream (Op, State.Store.Source.all, Form, Data, Result);
                  if Result /= Success then
                     Internal.Byte_Buffers.Free (Data);
                     return;
                  end if;
                  declare
                     Number  : constant Objects.Object_Number := Allocate (Walk);
                     Builder : Objects.Dictionary_Builder;
                     Copy    : Objects.Object;
                     Fresh   : Boolean;
                     SX : constant Long_Float := Width / (X1 - X0);
                     SY : constant Long_Float := Height / (Y1 - Y0);

                     procedure Copy_Key (Key : String) is
                     begin
                        if Objects.Has_Key (Dict, Key) then
                           Builder.Insert (Key, Objects.Get (Dict, Key), Fresh);
                        end if;
                     end Copy_Key;
                  begin
                     if Number = 0 then
                        Internal.Byte_Buffers.Free (Data);
                        return;
                     end if;
                     --  A form XObject of its own, whatever /Type and /Subtype the appearance has.
                     Builder.Insert ("Type", Name ("XObject"), Fresh);
                     Builder.Insert ("Subtype", Name ("Form"), Fresh);
                     Copy_Key ("BBox");
                     Copy_Key ("Matrix");
                     Copy_Key ("Resources");
                     Copy_Key ("Group");
                     Builder.Finish (Copy);
                     Put_Stream (Number, Internal.Byte_Buffers.Data (Data) (1 .. Internal.Byte_Buffers.Length (Data)),
                                 Copy);
                     Internal.Byte_Buffers.Free (Data);
                     if Result /= Success then
                        return;
                     end if;
                     Place (Number, Num (SX) & " 0 0 " & Num (SY) & " " & Num (Left - SX * X0) & " "
                            & Num (Bottom - SY * Y0) & " cm ");
                  end;
               end;
            end Draw;

            --  The annotation K of Annots: kept when a link, else drawn when it can be and taken off.
            procedure One (K : Positive) is
               Dict    : Objects.Object;
               Kind_Name : Objects.Object;
               Flags   : Objects.Object;
               F       : Long_Long_Integer := 0;
            begin
               Walk.Direct (Objects.Element (Annots, K), Dict, Result);
               if Result /= Success then
                  return;
               elsif Objects.Kind (Dict) /= Objects.Dictionary_Object then
                  return;   --  not an annotation: dropped
               end if;
               Kind_Name := Entry_Of (Dict, "Subtype");
               if Objects.Is_Name (Kind_Name, "Link") then
                  Kept.Append (Objects.Element (Annots, K));
                  Kept_Count := Kept_Count + 1;
                  return;
               end if;
               Removed := Removed + 1;
               Done.Annotations := Done.Annotations + 1;
               if Objects.Is_Name (Kind_Name, "Widget") then
                  Done.Fields := Done.Fields + 1;
               end if;
               Flags := Entry_Of (Dict, "F");
               if Objects.Kind (Flags) = Objects.Integer_Object then
                  F := Objects.Integer_Value (Flags);
               end if;
               --  Drawn as the page shows it: not a pop-up, Hidden (flag 2), NoView (32), or Invisible (1) of a
               --  subtype pdflib does not know.
               if not Objects.Is_Name (Kind_Name, "Popup") and then F mod 4 < 2 and then (F / 32) mod 2 = 0
                 and then not (F mod 2 = 1 and then not (Objects.Kind (Kind_Name) = Objects.Name_Object
                                                         and then Standard_Kind (Objects.Name_Text (Kind_Name))))
               then
                  declare
                     Form : Objects.Object;
                     Synthesized : Boolean;
                  begin
                     Current_OC := Objects.Get (Dict, "OC");
                     Appearance (Dict, Form, Synthesized);
                     if Objects.Kind (Form) = Objects.Stream_Object then
                        Draw (Form, Entry_Of (Dict, "Rect"));
                     elsif Synthesized then
                        Draw_Synthesized (Dict, Kind_Name);
                     end if;
                     Current_OC := Objects.Null_Value;
                  end;
               end if;
            end One;

            --  The page dictionary again, its content followed by the drawn appearances.
            procedure Replace_Page is
               Dict      : constant Objects.Object := Entry_Value.Dictionary;
               Contents  : Objects.Object;
               Parts     : Objects.Array_Builder;
               Builder   : Objects.Dictionary_Builder;
               Value     : Objects.Object;
               Fresh     : Boolean;
               Tail      : Objects.Object_Number;
               Empty     : constant Objects.Object := Objects.Null_Value;
            begin
               if Head = 0 then
                  Head := Allocate (Walk);
                  if Result = Success then
                     Put_Stream (Head, To_Bytes ("q" & ASCII.LF), Empty);
                  end if;
               end if;
               Tail := (if Result = Success then Allocate (Walk) else 0);
               if Result = Success then
                  Put_Stream (Tail, To_Bytes (ASCII.LF & "Q" & ASCII.LF & To_String (Draws)), Empty);
               end if;
               if Result = Success then
                  Walk.Direct (Objects.Get (Dict, "Contents"), Contents, Result);
               end if;
               if Result /= Success then
                  return;
               end if;
               Parts.Append (Objects.Make_Reference ((Head, 0)));
               if Objects.Kind (Contents) = Objects.Array_Object then
                  for I in 1 .. Objects.Length (Contents) loop
                     Parts.Append (Objects.Element (Contents, I));
                  end loop;
               elsif Objects.Kind (Contents) = Objects.Stream_Object then
                  Parts.Append (Objects.Get (Dict, "Contents"));
               end if;
               Parts.Append (Objects.Make_Reference ((Tail, 0)));
               for I in 1 .. Objects.Length (Dict) loop
                  if Objects.Key_At (Dict, I) not in "Contents" | "Resources" | "Annots" then
                     Builder.Insert (Objects.Key_At (Dict, I), Objects.Value_At (Dict, I), Fresh);
                  end if;
               end loop;
               Parts.Finish (Value);
               Builder.Insert ("Contents", Value, Fresh);
               declare
                  Res, XObjects, Inner, Outer : Objects.Object;
                  Res_Builder : Objects.Dictionary_Builder;
               begin
                  Walk.Direct (Entry_Value.Resources, Res, Result);
                  if Result = Success and then Objects.Kind (Res) = Objects.Dictionary_Object then
                     Walk.Direct (Objects.Get (Res, "XObject"), XObjects, Result);
                  end if;
                  if Result /= Success then
                     return;
                  end if;
                  if Named = 0 then
                     if Objects.Kind (Res) = Objects.Dictionary_Object then
                        Builder.Insert ("Resources", Res, Fresh);
                     end if;
                  else
                     if Objects.Kind (Res) = Objects.Dictionary_Object then
                        for I in 1 .. Objects.Length (Res) loop
                           if Objects.Key_At (Res, I) not in "XObject" | "Properties" then
                              Res_Builder.Insert (Objects.Key_At (Res, I), Objects.Value_At (Res, I), Fresh);
                           end if;
                        end loop;
                     end if;
                     if Marked_Count > 0 then
                        declare
                           Own : Objects.Object;
                        begin
                           if Objects.Kind (Res) = Objects.Dictionary_Object then
                              Walk.Direct (Objects.Get (Res, "Properties"), Own, Result);
                           end if;
                           if Result /= Success then
                              return;
                           end if;
                           if Objects.Kind (Own) = Objects.Dictionary_Object then
                              for I in 1 .. Objects.Length (Own) loop
                                 Properties.Insert (Objects.Key_At (Own, I), Objects.Value_At (Own, I), Fresh);
                              end loop;
                           end if;
                           Properties.Finish (Inner);
                           Res_Builder.Insert ("Properties", Inner, Fresh);
                        end;
                     elsif Objects.Kind (Res) = Objects.Dictionary_Object and then Objects.Has_Key (Res, "Properties")
                     then
                        Res_Builder.Insert ("Properties", Objects.Get (Res, "Properties"), Fresh);
                     end if;
                     if Objects.Kind (XObjects) = Objects.Dictionary_Object then
                        for I in 1 .. Objects.Length (XObjects) loop
                           Names.Insert (Objects.Key_At (XObjects, I), Objects.Value_At (XObjects, I), Fresh);
                        end loop;
                     end if;
                     Names.Finish (Inner);
                     Res_Builder.Insert ("XObject", Inner, Fresh);
                     Res_Builder.Finish (Outer);
                     Builder.Insert ("Resources", Outer, Fresh);
                  end if;
               end;
               if Kept_Count > 0 then
                  Kept.Finish (Value);
                  Builder.Insert ("Annots", Value, Fresh);
               end if;
               Builder.Finish (Value);
               Replacing.Include (Entry_Value.Ref.Number, (Value => Value, Is_Stream => False, Data => <>));
            end Replace_Page;
         begin
            Walk.Direct (Objects.Get (Entry_Value.Dictionary, "Annots"), Annots, Result);
            if Result /= Success or else Objects.Kind (Annots) /= Objects.Array_Object then
               return;
            end if;
            for K in 1 .. Objects.Length (Annots) loop
               Op.Charge (1, Result);
               exit when Result /= Success;
               One (K);
               exit when Result /= Success;
            end loop;
            if Result = Success and then Removed > 0 then
               Replace_Page;
            end if;
         end;
      end Flatten_Page;

      Choices : Choice_Vectors.Vector;
   begin
      Done := (others => <>);
      if not Documents.Is_Open (Doc) or else State = null then
         Result := Invalid_State;
         return;
      end if;
      Result := Success;
      for P in 1 .. Pages.Count (Doc) loop
         Flatten_Page (P);
         exit when Result /= Success;
      end loop;
      if Result /= Success then
         return;
      end if;
      Done.Drawn := Drawn_Count;
      Done.Form := Objects.Has_Key (State.Catalog, "AcroForm");
      for P in 1 .. Pages.Count (Doc) loop
         Choices.Append (Page_Choice'(Source => 1, Page => P, others => <>));
      end loop;
      Write_Replacing (Doc, Choices, Replacing, Emit, Result, Cancel, Protect, Drop_Form => True);
   end Write;

end Pdflib.Page_Copies.Flattenings;
