with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;

--  The calls of an agent that have begun and have no result yet.

package Synapse.Pipeline.Open_Calls is

   type List is tagged private;

   --  Opens the call Id, which Text describes. An empty Id and one that is
   --  open already are ignored.
   procedure Begin_Call (Calls : in out List; Id, Text : String);

   --  Closes the call Id; nothing when it is not open.
   procedure End_Call (Calls : in out List; Id : String);

   --  The text of the open call Id; None when it is not open.
   function Text_Of
     (Calls : List; Id : String) return Synapse.Core.Optional_Text.Option;

   --  The oldest open call; None when there is none.
   function Oldest (Calls : List) return Synapse.Core.Optional_Text.Option;

   --  The calls are numbered from 1 in the order they have begun. How many
   --  there were, and the number of the one Oldest gives, 0 when there is
   --  none.
   function Begun (Calls : List) return Natural;
   function Oldest_Number (Calls : List) return Natural;

private

   type Call is record
      Id     : Ada.Strings.Unbounded.Unbounded_String;
      Text   : Ada.Strings.Unbounded.Unbounded_String;

      --  Its place among all calls that have begun.
      Number : Positive;
   end record;

   package Call_Vectors is new Ada.Containers.Vectors (Positive, Call);

   type List is tagged record
      --  How many calls have begun.
      Count : Natural := 0;

      --  The oldest first.
      Open  : Call_Vectors.Vector;
   end record;

end Synapse.Pipeline.Open_Calls;
