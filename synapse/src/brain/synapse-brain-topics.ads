--  The names of topics. A topic is what knowledge is about and where an
--  episode is, and any name can be one.

package Synapse.Brain.Topics with Pure is

   --  Whether Left and Right are the same but for a typing error, whatever
   --  their case: a character that is missing, too much or another one, or
   --  two that changed places. Names of fewer than four characters are too
   --  short to tell.
   function Is_Similar (Left, Right : String) return Boolean;

end Synapse.Brain.Topics;
