--  The brain: a small store of fragments beside a source of knowledge. What it
--  knows comes up by itself, by the words of what is going on, without a
--  search. Nothing here says who it remembers for; what is special to AI
--  agents is in Agents. This package holds what its units share.

package Synapse.Brain with Pure is

   --  What can be told about the moment of a lookup.
   type Situation is (Neither, After_Error, Before_Undoable);

   --  The topic of what belongs to none, and the place of a session that has none.
   General : constant String := "";

end Synapse.Brain;
