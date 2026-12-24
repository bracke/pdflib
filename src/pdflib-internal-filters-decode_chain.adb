separate (Pdflib.Internal.Filters)
--  Validates the /Filter and /DecodeParms shapes and runs the filter chain on Encoded.
procedure Decode_Chain
  (Op                 : in out Budgets.Operation;
   Encoded            : in out Byte_Buffers.Owned;
   Filters            : Objects.Object;
   Params             : Objects.Object;
   Allow_Image        : Boolean;
   Allow_Abbreviation : Boolean;
   Output             : in out Byte_Buffers.Owned;
   Image              : out Image_Stage;
   Result             : out Status;
   Crypt_Applied      : Boolean;
   Keep               : Boolean;
   Truncated          : out Boolean)
is
   Count : Natural;
   Kept  : Boolean;

   --  Sets Count from the shape of Filter: a name or array of names. Valid is False when the
   --  shape is wrong or the chain is too long.
   procedure Count_Filters (Valid : out Boolean) is
   begin
      Valid := False;
      case Objects.Kind (Filters) is
         when Objects.Null_Object =>
            Count := 0;
         when Objects.Name_Object =>
            Count := 1;
         when Objects.Array_Object =>
            Count := Objects.Length (Filters);
         when others =>
            Bad_Parameters (Op, Result);
            return;
      end case;
      if Count > Natural (Op.Profile.Filter_Chain_Length) then
         Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Valid := True;
   end Count_Filters;

   --  Checks that DecodeParms is absent, a dictionary (single filter) or an array of Count entries.
   procedure Check_Params (Valid : out Boolean) is
   begin
      Valid := False;
      case Objects.Kind (Params) is
         when Objects.Null_Object =>
            null;
         when Objects.Dictionary_Object =>
            if Count /= 1 then
               Bad_Parameters (Op, Result);
               return;
            end if;
         when Objects.Array_Object =>
            if Objects.Length (Params) /= Count then
               Bad_Parameters (Op, Result);
               return;
            end if;
         when others =>
            Bad_Parameters (Op, Result);
            return;
      end case;
      Valid := True;
   end Check_Params;

   --  The filter name of stage Index.
   function Stage_Name (Index : Positive) return Objects.Object is
     (if Objects.Kind (Filters) = Objects.Name_Object then Filters else Objects.Element (Filters, Index));

   --  The decode parameters of stage Index.
   function Stage_Parameters (Index : Positive) return Objects.Object is
     (case Objects.Kind (Params) is
         when Objects.Dictionary_Object => Params,
         when Objects.Array_Object => Objects.Element (Params, Index),
         when others => Objects.Null_Value);

   --  Runs the byte filter Kind on Output into Next.
   procedure Decode_Data (Kind : Byte_Filter; Stage_Params : Objects.Object; Next : in out Byte_Buffers.Owned) is
   begin
      case Kind is
         when ASCII_Hex =>
            ASCII_Hex_Decode (Op, Output.Data.all, Next, Result);
         when ASCII_85 =>
            ASCII_85_Decode (Op, Output.Data.all, Next, Result);
         when Run_Length =>
            Run_Length_Decode (Op, Output.Data.all, Next, Result);
         when Flate =>
            Inflate (Op, Output.Data.all, Stage_Params, Next, Result, Keep, Kept);
            Truncated := Truncated or else Kept;
         when LZW =>
            Unpack_LZW (Op, Output.Data.all, Stage_Params, Next, Result, Keep, Kept);
            Truncated := Truncated or else Kept;
      end case;
   end Decode_Data;

   --  An image filter is accepted only where images are and only as the last stage.
   procedure Check_Image (Index : Positive; Valid : out Boolean) is
   begin
      Valid := True;
      if not Allow_Image or else Index /= Count then
         Op.Fail (Diag.Filter_Unsupported, (if Allow_Image then Invalid_Document else Unsupported_Feature),
                  Result);
         Valid := False;
      end if;
   end Check_Image;

   --  Runs stage Index. Stop is True when Decode_Chain must return now.
   procedure Run_Stage (Index : Positive; Stop : out Boolean) is
      Name : constant Objects.Object := Stage_Name (Index);
      Stage_Params : constant Objects.Object := Stage_Parameters (Index);
      Kind  : Filter_Kind;
      Known : Boolean;
      Next  : Byte_Buffers.Owned;
      Valid : Boolean;
   begin
      Stop := True;
      if Objects.Kind (Name) /= Objects.Name_Object
        or else Objects.Kind (Stage_Params) not in Objects.Null_Object | Objects.Dictionary_Object
      then
         Bad_Parameters (Op, Result);
         return;
      end if;
      Lookup (Objects.Name_Text (Name), Allow_Abbreviation, Kind, Known);
      if not Known then
         Op.Fail (Diag.Filter_Unknown, Unsupported_Feature, Result);
         return;
      end if;
      case Kind is
         when Byte_Filter =>
            Decode_Data (Kind, Stage_Params, Next);
         when Image_Filter =>
            Check_Image (Index, Valid);
            if Valid then
               Image := (Present => True, Kind => Kind, Params => Stage_Params);
               Result := Success;
            end if;
            return;
         when Crypt =>
            if not Crypt_Applied or else Index /= 1 then
               Op.Fail (Diag.Filter_Unsupported, Unsupported_Feature, Result);
               return;
            end if;
            Result := Success;   --  Read_Encoded decrypted the data
      end case;
      if Result /= Success then
         return;
      end if;
      --  The consumed stage is released before the next one runs.
      if Kind /= Crypt then
         Byte_Buffers.Move (Output, Next);
      end if;
      Stop := False;
   end Run_Stage;

   Valid : Boolean;
   Stop  : Boolean;
begin
   Image := (others => <>);
   Truncated := False;
   --  Shape validation: Filter is a name or array of names; DecodeParms
   --  is absent, a dictionary (single filter) or an array of equal length.
   Count_Filters (Valid);
   if not Valid then
      return;
   end if;
   Check_Params (Valid);
   if not Valid then
      return;
   end if;

   --  Unfiltered data is itself the decoded result and obeys the same
   --  per-stream ceiling.
   if Count = 0 and then Byte_Count (Encoded.Length) > Op.Profile.Decoded_Stream_Bytes then
      Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
      return;
   end if;
   Byte_Buffers.Move (Output, Encoded);
   for Index in 1 .. Count loop
      Run_Stage (Index, Stop);
      if Stop then
         return;
      end if;
   end loop;
   Result := Success;
end Decode_Chain;
