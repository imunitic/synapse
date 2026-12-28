package body Synapse.Brain.Lists is

   --  Takes Id, which is in the list, out of its part.
   procedure Unlink (L : in out List; Id : Unbounded_String) is
      Gone : constant Node := L.Nodes (Id);
   begin
      if Gone.Before = "" then
         L.Head (Gone.In_Front) := Gone.After;
      else
         L.Nodes (Gone.Before).After := Gone.After;
      end if;
      if Gone.After = "" then
         L.Tail (Gone.In_Front) := Gone.Before;
      else
         L.Nodes (Gone.After).Before := Gone.Before;
      end if;
      L.Length (Gone.In_Front) := L.Length (Gone.In_Front) - 1;
      L.Nodes.Delete (Id);
   end Unlink;

   --  Puts Id, which is not in the list, before Next in a part, or at its end
   --  when Next is "".
   procedure Link
     (L        : in out List;
      Id       : Unbounded_String;
      Episode  : Unbounded_String;
      In_Front : Boolean;
      Next     : Unbounded_String)
   is
      --  A copy, because a caller may pass the head of the part, which
      --  changes here.
      After  : constant Unbounded_String := Next;
      Before : constant Unbounded_String :=
        (if After = "" then L.Tail (In_Front) else L.Nodes (After).Before);
   begin
      L.Nodes.Insert
        (Id,
         Node'(Episode => Episode, Before => Before, After => After,
               In_Front => In_Front));
      if Before = "" then
         L.Head (In_Front) := Id;
      else
         L.Nodes (Before).After := Id;
      end if;
      if After = "" then
         L.Tail (In_Front) := Id;
      else
         L.Nodes (After).Before := Id;
      end if;
      L.Length (In_Front) := L.Length (In_Front) + 1;
   end Link;

   --  Calls Visit for every id, from the head of the front part on.
   procedure Walk
     (L     : List;
      Visit : not null access procedure
        (Id : Unbounded_String; Member : Node)) is
   begin
      for In_Front in reverse Boolean loop
         declare
            Id : Unbounded_String := L.Head (In_Front);
         begin
            while Id /= "" loop
               declare
                  Member : constant Node := L.Nodes (Id);
               begin
                  Visit (Id, Member);
                  Id := Member.After;
               end;
            end loop;
         end;
      end loop;
   end Walk;

   procedure Add (L : in out List; Id, Episode : String) is
      Key : constant Unbounded_String := To_Unbounded_String (Id);
   begin
      if not L.Nodes.Contains (Key) then
         Link
           (L, Key, To_Unbounded_String (Episode), In_Front => False,
            Next => L.Head (False));
      end if;
   end Add;

   procedure Used (L : in out List; Id, Episode : String) is
      Key : constant Unbounded_String := To_Unbounded_String (Id);
   begin
      if L.Nodes.Contains (Key) then
         declare
            Member : constant Node := L.Nodes (Key);
            To     : constant Boolean :=
              Member.In_Front or else Member.Episode /= Episode;
         begin
            Unlink (L, Key);
            Link (L, Key, Member.Episode, To, Next => L.Head (To));
         end;
      end if;
   end Used;

   procedure Remove (L : in out List; Id : String) is
      Key : constant Unbounded_String := To_Unbounded_String (Id);
   begin
      if L.Nodes.Contains (Key) then
         Unlink (L, Key);
      end if;
   end Remove;

   procedure Join (L : in out List; Id, Into : String) is
      Place : constant Natural := Position (L, Id);
      Own   : constant Natural := Position (L, Into);
   begin
      if Place = 0 or else Own = 0 or else Place = Own then
         return;
      elsif Own < Place then
         Remove (L, Id);
      else
         declare
            Old     : constant Unbounded_String := To_Unbounded_String (Id);
            Key     : constant Unbounded_String := To_Unbounded_String (Into);
            Episode : constant Unbounded_String := L.Nodes (Key).Episode;
         begin
            Unlink (L, Key);
            declare
               --  Read after the unlink: Into may have been the neighbour.
               Spot : constant Node := L.Nodes (Old);
            begin
               Unlink (L, Old);
               Link (L, Key, Episode, Spot.In_Front, Spot.After);
            end;
         end;
      end if;
   end Join;

   function Evict
     (L : in out List; Size : Positive; How : Eviction; Seed : Natural)
      return String
   is
      use all type Eviction;

      Gone : Unbounded_String;
   begin
      while L.Length (True) > Size / 2 loop
         declare
            Last    : constant Unbounded_String := L.Tail (True);
            Episode : constant Unbounded_String := L.Nodes (Last).Episode;
         begin
            Unlink (L, Last);
            Link (L, Last, Episode, In_Front => False, Next => L.Head (False));
         end;
      end loop;
      if L.Length (True) + L.Length (False) <= Size then
         return "";
      end if;

      --  The front part is no longer than Size, so the rear part is not empty.
      case How is
         when Oldest =>
            Gone := L.Tail (False);
         when Random =>
            Gone := L.Head (False);
            for Step in 1 .. Seed mod L.Length (False) loop
               Gone := L.Nodes (Gone).After;
            end loop;
      end case;
      Unlink (L, Gone);
      return To_String (Gone);
   end Evict;

   function Position (L : List; Id : String) return Natural is
      Key    : constant Unbounded_String := To_Unbounded_String (Id);
      Result : Natural := 1;
      Other  : Unbounded_String;
   begin
      if not L.Nodes.Contains (Key) then
         return 0;
      end if;
      Other := L.Nodes (Key).Before;
      while Other /= "" loop
         Result := Result + 1;
         Other := L.Nodes (Other).Before;
      end loop;
      return
        (if L.Nodes (Key).In_Front then Result
         else L.Length (True) + Result);
   end Position;

   function Positions (L : List) return Position_Maps.Map is
      Result : Position_Maps.Map;
      Place  : Natural := 0;

      procedure Count (Id : Unbounded_String; Member : Node) is
         pragma Unreferenced (Member);
      begin
         Place := Place + 1;
         Result.Insert (Id, Place);
      end Count;
   begin
      Walk (L, Count'Access);
      return Result;
   end Positions;

   function Places (L : List) return Place_Vectors.Vector is
      Result : Place_Vectors.Vector;

      procedure Take (Id : Unbounded_String; Member : Node) is
      begin
         Result.Append (Place'(Id, Member.Episode, Member.In_Front));
      end Take;
   begin
      Walk (L, Take'Access);
      return Result;
   end Places;

   function From_Places (Items : Place_Vectors.Vector) return List is
   begin
      return L : List do
         for P of Items loop
            if not L.Nodes.Contains (P.Id) then
               Link
                 (L, P.Id, P.Episode, P.In_Front,
                  Next => Null_Unbounded_String);
            end if;
         end loop;
      end return;
   end From_Places;

end Synapse.Brain.Lists;
