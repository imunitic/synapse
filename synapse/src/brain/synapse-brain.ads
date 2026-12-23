--  The brain: a small store of fragments beside a source of knowledge. What it
--  knows comes up by itself, by the words of what is going on, without a
--  search. It does not know who it remembers for: that is in a package of its
--  own, which the others do not use. What happens is an episode, a stretch of
--  experience with a beginning and an end, and an origin says where it was.
--  This package holds what its units share.

package Synapse.Brain with Pure is

   --  What can be told about the moment of a lookup.
   type Situation is (Neither, After_Error, Before_Undoable);

   --  The topic of what belongs to none, and the place of an episode that has
   --  none.
   General : constant String := "";

end Synapse.Brain;
