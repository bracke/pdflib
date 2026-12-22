with Ada.Unchecked_Deallocation;

package body Pdflib.Internal.Display_Data is

   procedure Free_Snapshot is new Ada.Unchecked_Deallocation (Snapshot, Snapshot_Access);

   procedure Free (Item : in out Snapshot_Access) is
   begin
      Free_Snapshot (Item);
   end Free;

end Pdflib.Internal.Display_Data;
