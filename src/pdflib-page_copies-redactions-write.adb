with Ada.Containers;
with Interfaces;
with Pdflib.Pages;
with Pdflib.Internal.Display_Data;

separate (Pdflib.Page_Copies.Redactions)
procedure Write
  (Doc     : Documents.Document;
   Areas   : Area_Vectors.Vector;
   Emit    : not null access procedure (Data : Byte_Array);
   Result  : out Status;
   Removed : out Report;
   Cancel  : Cancellation.Token_Access := null)
is
   use type Ada.Containers.Count_Type;
   use type Internal.Document_State.State_Access;

   package DD renames Internal.Display_Data;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte, Interfaces."=");
   package Group_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Log.Hit_Vectors.Vector, "=" => Log.Hit_Vectors."=");
   package Position_Sets is new Ada.Containers.Ordered_Sets (Positive);

   --  A resource name a redacted page draws a new image under.
   type Added_Name is record
      Name   : Unbounded_String;
      Number : Objects.Object_Number := 0;
   end record;
   package Added_Vectors is new Ada.Containers.Vectors (Positive, Added_Name);

   State     : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
   Replacing : Replacement_Maps.Map;
   Next_New  : Objects.Object_Number := Objects.Max_Object_Number;
   Added_Count : Natural := 0;

   --  Across pages, since a form can be drawn on several: the glyphs of its operators to remove,
   --  its other operators to rewrite, its object, and the tallies of the names it draws.
   Form_Groups : Group_Maps.Map;
   Form_Edits  : Edit_Maps.Map;
   Form_Refs   : Log.Form_Maps.Map;
   Tallies     : Tally_Maps.Map;
   Form_Data   : Log.Data_Maps.Map;

   --  Annotations removed, and the fields of removed widgets.
   Gone_Annots : Number_Sets.Set;
   Parents     : Number_Sets.Set;

   function Boxes_Of (Page : Positive) return Box_Vectors.Vector is
      Boxes : Box_Vectors.Vector;
   begin
      for A of Areas loop
         if A.Page = Page then
            Boxes.Append (A.Box);
         end if;
      end loop;
      return Boxes;
   end Boxes_Of;

   function Key_Of (Stream, First : Natural) return String is
     (Natural'Image (Stream) & ":" & Natural'Image (First));

   function Name_Key (Stream : Natural; Name : Unbounded_String) return String is
     (Natural'Image (Stream) & "/" & To_String (Name));

   procedure Add_Edit (Into : in out Edit_Maps.Map; Stream, First, Last : Natural; Text : String) is
   begin
      if not Into.Contains (Stream) then
         Into.Insert (Stream, Edit_Vectors.Empty_Vector);
      end if;
      if not (for some E of Into (Stream) => E.First = First) then
         Into (Stream).Append (Edit'(First, Last, To_Unbounded_String (Text)));
      end if;
   end Add_Edit;

   --  Data with Edits made, Prefix before and Suffix after, compressed into a new stream object
   --  with the dictionary entries of Base other than its filters and length (Base null: none).
   procedure Put_Stream
     (Data : Byte_Array; Edits : in out Edit_Vectors.Vector; Prefix, Suffix : String; Base : Objects.Object;
      Resources : Objects.Object; Number : Objects.Object_Number)
   is
      Kept    : Byte_Vectors.Vector;
      Plain   : Internal.Byte_Array_Access;
      Packed  : Internal.Byte_Array_Access;
      Builder : Objects.Dictionary_Builder;
      Dict    : Objects.Object;
      Fresh   : Boolean;
      Pos     : Natural := 0;

      procedure Add (Text : String) is
      begin
         for C of Text loop
            Kept.Append (Byte (Character'Pos (C)));
         end loop;
      end Add;

      procedure Add (From, To : Natural) is
      begin
         for K in From + 1 .. Natural'Min (To, Data'Length) loop
            Kept.Append (Data (Data'First + K - 1));
         end loop;
      end Add;
   begin
      Edit_Sorting.Sort (Edits);
      Kept.Reserve_Capacity (Ada.Containers.Count_Type (Data'Length + Prefix'Length + Suffix'Length + 64));
      Add (Prefix);
      for E of Edits loop
         if E.First >= Pos then
            Add (Pos, E.First);
            Add (To_String (E.Text));
            Pos := E.Last;
         end if;
      end loop;
      Add (Pos, Data'Length);
      Add (Suffix);
      Plain := new Byte_Array (1 .. Natural (Kept.Length));
      for K in Plain'Range loop
         Plain (K) := Kept (K);
      end loop;
      Kept.Clear;
      Internal.Deflate_Output.Compress (Plain.all, Packed, Result);
      Internal.Deflate_Output.Free (Plain);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Base) = Objects.Dictionary_Object then
         for I in 1 .. Objects.Length (Base) loop
            if Objects.Key_At (Base, I) not in "Length" | "Filter" | "DecodeParms" | "DL" | "Resources" then
               Builder.Insert (Objects.Key_At (Base, I), Objects.Value_At (Base, I), Fresh);
            end if;
         end loop;
      end if;
      if Objects.Kind (Resources) /= Objects.Null_Object then
         Builder.Insert ("Resources", Resources, Fresh);
      end if;
      Builder.Insert ("Filter", Objects.Make_Name (To_Bytes ("FlateDecode")), Fresh);
      Builder.Finish (Dict);
      Replacing.Include (Number, (Value => Dict, Is_Stream => True, Data => Byte_Holders.To_Holder (Packed.all)));
      Internal.Deflate_Output.Free (Packed);
   end Put_Stream;

   --  A copy of the resources Original with the XObjects Stream no longer draws left out and Added put in.
   function Pruned
     (Walk : in out Internal.Resolver.Traversal; Original : Objects.Object; Stream : Natural;
      Added : Added_Vectors.Vector) return Objects.Object
   is
      Res, XObjects, Inner, Outer : Objects.Object;
      Builder, Names : Objects.Dictionary_Builder;
      Fresh : Boolean;
   begin
      Walk.Direct (Original, Res, Result);
      if Result /= Success then
         return Objects.Null_Value;
      end if;
      if Objects.Kind (Res) = Objects.Dictionary_Object then
         for I in 1 .. Objects.Length (Res) loop
            if Objects.Key_At (Res, I) /= "XObject" then
               Builder.Insert (Objects.Key_At (Res, I), Objects.Value_At (Res, I), Fresh);
            end if;
         end loop;
         Walk.Direct (Objects.Get (Res, "XObject"), XObjects, Result);
         if Result /= Success then
            return Objects.Null_Value;
         end if;
      end if;
      if Objects.Kind (XObjects) = Objects.Dictionary_Object then
         for I in 1 .. Objects.Length (XObjects) loop
            declare
               Key : constant String := Name_Key (Stream, To_Unbounded_String (Objects.Key_At (XObjects, I)));
            begin
               if not (Tallies.Contains (Key) and then All_Gone (Tallies (Key))) then
                  Names.Insert (Objects.Key_At (XObjects, I), Objects.Value_At (XObjects, I), Fresh);
               end if;
            end;
         end loop;
      end if;
      for A of Added loop
         Names.Insert (To_String (A.Name), Objects.Make_Reference ((A.Number, 0)), Fresh);
      end loop;
      Names.Finish (Inner);
      Builder.Insert ("XObject", Inner, Fresh);
      Builder.Finish (Outer);
      return Outer;
   end Pruned;

   --  Whether any name Stream draws was taken away.
   function Any_Gone (Stream : Natural) return Boolean is
   begin
      for C in Tallies.Iterate loop
         declare
            Key : constant String := Tally_Maps.Key (C);
            Head : constant String := Natural'Image (Stream) & "/";
         begin
            if Key'Length > Head'Length and then Key (Key'First .. Key'First + Head'Length - 1) = Head
              and then All_Gone (Tally_Maps.Element (C))
            then
               return True;
            end if;
         end;
      end loop;
      return False;
   end Any_Gone;

   procedure Redact_Page (Page : Positive) is separate;

   --  Removes the value of each field all of whose widgets were removed.
   procedure Clear_Parents is
      Op   : aliased Internal.Budgets.Operation;
   begin
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         return;
      end if;
      declare
         Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
      begin
         for P of Parents loop
            exit when Result /= Success;
            if not Gone_Annots.Contains (P) and then not Replacing.Contains (P) then
               declare
                  Field, Kids, Copy : Objects.Object;
                  Builder : Objects.Dictionary_Builder;
                  Fresh   : Boolean;
                  All_Gone : Boolean := True;
               begin
                  Walk.Resolve ((P, 0), Field, Result);
                  if Result = Success and then Objects.Kind (Field) = Objects.Dictionary_Object then
                     Walk.Direct (Objects.Get (Field, "Kids"), Kids, Result);
                     if Result = Success and then Objects.Kind (Kids) = Objects.Array_Object then
                        for K in 1 .. Objects.Length (Kids) loop
                           All_Gone := All_Gone and then Objects.Kind (Objects.Element (Kids, K)) =
                             Objects.Reference_Object and then Gone_Annots.Contains
                               (Objects.Reference_Value (Objects.Element (Kids, K)).Number);
                        end loop;
                        if All_Gone then
                           for I in 1 .. Objects.Length (Field) loop
                              if Objects.Key_At (Field, I) not in "V" | "DV" | "RV" then
                                 Builder.Insert (Objects.Key_At (Field, I), Objects.Value_At (Field, I), Fresh);
                              end if;
                           end loop;
                           Builder.Finish (Copy);
                           Replacing.Include (P, (Value => Copy, Is_Stream => False, Data => <>));
                        end if;
                     end if;
                  end if;
               end;
            end if;
         end loop;
      end;
   end Clear_Parents;

   --  The forms with something removed, written again with their edits.
   procedure Put_Forms is
      Op : aliased Internal.Budgets.Operation;
   begin
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         return;
      end if;
      declare
         Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
      begin
         for C in Form_Groups.Iterate loop
            exit when Result /= Success;
            declare
               G     : constant Log.Hit_Vectors.Vector := Group_Maps.Element (C);
               H     : constant Log.Hit := G.First_Element;
               Data  : constant Byte_Array := Form_Data (H.Stream);
               Text  : constant String :=
                 Rewritten_Show (Data (Data'First + H.Op_First .. Data'First + H.Op_Last - 1), G, Op, Result);
            begin
               if Result = Success then
                  Add_Edit (Form_Edits, H.Stream, H.Op_First, H.Op_Last, Text);
               end if;
            end;
         end loop;
         for C in Form_Edits.Iterate loop
            exit when Result /= Success;
            declare
               Stream : constant Natural := Edit_Maps.Key (C);
               Ref    : constant Objects.Reference := Form_Refs (Stream);
               Edits  : Edit_Vectors.Vector := Edit_Maps.Element (C);
               Form   : Objects.Object;
            begin
               Walk.Resolve (Ref, Form, Result);
               if Result = Success and then Objects.Kind (Form) = Objects.Stream_Object then
                  declare
                     Dict : constant Objects.Object := Objects.Stream_Dictionary (Form);
                     Own  : constant Boolean := Objects.Has_Key (Dict, "Resources");
                  begin
                     Put_Stream
                       (Form_Data (Stream), Edits, "", "", Dict,
                        (if Own and then Any_Gone (Stream)
                         then Pruned (Walk, Objects.Get (Dict, "Resources"), Stream, Added_Vectors.Empty_Vector)
                         elsif Own then Objects.Get (Dict, "Resources") else Objects.Null_Value),
                        Ref.Number);
                  end;
               elsif Result = Success then
                  Result := Invalid_Document;
               end if;
            end;
         end loop;
      end;
   end Put_Forms;

   Pages_Of : Position_Sets.Set;
   Choices  : Choice_Vectors.Vector;
begin
   Removed := (others => <>);
   if not Documents.Is_Open (Doc) or else State = null then
      Result := Invalid_State;
      return;
   elsif Areas.Is_Empty or else Natural (Areas.Length) > Max_Areas then
      Result := Invalid_Argument;
      return;
   end if;
   for A of Areas loop
      if A.Page > Pages.Count (Doc) or else not Good (A.Box) then
         Result := Invalid_Argument;
         return;
      end if;
      Pages_Of.Include (A.Page);
   end loop;
   if State.Repaired or else Internal.Resolver.Index (State.Store'Access).Reconstructed
     or else Objects.Has_Key (Internal.Resolver.Index (State.Store'Access).Trailer, "Encrypt")
   then
      Result := Unsupported_Feature;
      return;
   end if;
   Result := Success;
   for P of Pages_Of loop
      Redact_Page (P);
      exit when Result /= Success;
   end loop;
   if Result = Success then
      Put_Forms;
   end if;
   if Result = Success then
      Clear_Parents;
   end if;
   if Result /= Success then
      return;
   end if;
   for P in 1 .. Pages.Count (Doc) loop
      Choices.Append (Page_Choice'(Source => 1, Page => P, others => <>));
   end loop;
   Write_Replacing (Doc, Choices, Replacing, Emit, Result, Cancel);
end Write;
