with Ada.Unchecked_Deallocation;

package body Synapse.Core.Text_Buffers is

   procedure Free is new Ada.Unchecked_Deallocation (String, Text_Access);

   First_Size : constant := 1_024 * 1_024;

   procedure Append (B : in out Buffer; Text : String) is
      Need : constant Natural := B.Last + Text'Length;
   begin
      if Text'Length = 0 then
         return;
      end if;
      if B.Data = null then
         B.Data := new String (1 .. Natural'Max (First_Size, Need));
      elsif Need > B.Data'Length then
         declare
            Grown : constant Natural :=
              (if B.Data'Length > Natural'Last / 3 * 2 then Natural'Last
               else Natural'Max (Need, B.Data'Length + B.Data'Length / 2));
            Bigger : constant Text_Access := new String (1 .. Grown);
         begin
            Bigger (1 .. B.Last) := B.Data (1 .. B.Last);
            Free (B.Data);
            B.Data := Bigger;
         end;
      end if;
      B.Data (B.Last + 1 .. Need) := Text;
      B.Last := Need;
   end Append;

   function Length (B : Buffer) return Natural is (B.Last);

   procedure Read
     (B : Buffer; Process : not null access procedure (Text : String))
   is
   begin
      if B.Data = null then
         Process ("");
      else
         Process (B.Data (1 .. B.Last));
      end if;
   end Read;

   procedure Clear (B : in out Buffer) is
   begin
      Free (B.Data);
      B.Last := 0;
   end Clear;

   overriding procedure Finalize (B : in out Buffer) is
   begin
      Clear (B);
   end Finalize;

end Synapse.Core.Text_Buffers;
