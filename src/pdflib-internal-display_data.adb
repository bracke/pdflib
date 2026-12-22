with Ada.Unchecked_Deallocation;

package body Pdflib.Internal.Display_Data is

   --  Snapshots are allocated and freed through the class-wide access type,
   --  so allocation and deallocation use the same storage pool.
   procedure Free_Core is new Ada.Unchecked_Deallocation (Pdflib.Snapshot_Core'Class, Pdflib.Snapshot_Core_Access);

   function Create return Snapshot_Access is
      Core : constant Pdflib.Snapshot_Core_Access := new Snapshot;
   begin
      return Snapshot (Core.all)'Unchecked_Access;
   end Create;

   procedure Release_Images (Item : in out Snapshot) is
   begin
      for Image of Item.Images loop
         declare
            Local : Images.Image_Access := Image;
         begin
            Images.Free (Local);
         end;
      end loop;
      Item.Images.Clear;
   end Release_Images;

   procedure Free (Item : in out Snapshot_Access) is
      Core : Pdflib.Snapshot_Core_Access := Pdflib.Snapshot_Core_Access (Item);
   begin
      if Item /= null then
         Release_Images (Item.all);
      end if;
      Free_Core (Core);
      Item := null;
   end Free;

   function Get (List : Pdflib.Display_List_Base'Class) return Snapshot_Access is
     (if List.Core = null then null else Snapshot (List.Core.all)'Unchecked_Access);

   procedure Set (List : in out Pdflib.Display_List_Base'Class; Item : Snapshot_Access) is
   begin
      List.Core := Pdflib.Snapshot_Core_Access (Item);
   end Set;

   procedure Clear (List : in out Pdflib.Display_List_Base'Class) is
   begin
      if List.Core /= null then
         Release_Images (Snapshot (List.Core.all));
      end if;
      Free_Core (List.Core);
   end Clear;

end Pdflib.Internal.Display_Data;
