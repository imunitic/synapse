--  `index refresh`, which builds the code index: the clusters
--  of this checkout's files and the facts about each, computed from the tree
--  and the tags cache with no model, written to `_code_index.json` in the
--  namespace's work directory. The same tree gives a byte-identical file.
package Synapse.Commands.Index_Refresh is

   --  `index refresh`: brings a checkout's code index up to date. Exit 0
   --  when it is current or another refresh holds the lock. Repo is any
   --  directory inside the checkout: `.` for the plain form, the directory
   --  of `--repo`, or the root an index's stamp names for `--namespace`.
   function Refresh
     (Env : Environment; Repo : String := ".") return Exit_Code;

end Synapse.Commands.Index_Refresh;
