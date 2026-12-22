package body Pdflib.Contexts is

   procedure Create
     (Item    : in out Context;
      Profile : Limits.Limit_Profile := Limits.Default_Profile;
      Result  : out Status)
   is
   begin
      if not Is_Null (Item.Session) then
         Result := Invalid_State;
         return;
      end if;
      Result := Limits.Validate (Profile);
      if Result /= Success then
         return;
      end if;
      Item.Settings := Profile;
      Item.Session := New_Session (Profile.Total_Live_Bytes, Positive (Profile.Max_Concurrent_Operations));
   end Create;

   procedure Destroy (Item : in out Context) is
   begin
      if not Is_Null (Item.Session) then
         Close_Admission (Item.Session);
         Item.Session := No_Session;
      end if;
   end Destroy;

   function Is_Open (Item : Context) return Boolean is (not Is_Null (Item.Session));

   function Profile (Item : Context) return Limits.Limit_Profile is (Item.Settings);

   function Live_Bytes (Item : Context) return Byte_Count is (Live_Bytes (Item.Session));

   function Peak_Bytes (Item : Context) return Byte_Count is (Peak_Bytes (Item.Session));

   function Active_Operations (Item : Context) return Natural is (Active_Operations (Item.Session));

   overriding procedure Finalize (Item : in out Context) is
   begin
      Destroy (Item);
   end Finalize;

end Pdflib.Contexts;
