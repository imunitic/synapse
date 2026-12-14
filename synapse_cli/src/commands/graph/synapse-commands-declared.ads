--  `build-deps` and `build-namespaces`: the per-file facts a project declares
--  about itself, written as tab separated files into the work directory. Both
--  take their rules from a configuration file that ships empty, and write an
--  empty file when it is.
with Synapse.Core.Links;

package Synapse.Commands.Declared is

   --  Each path of Paths, relative to Repo_Root, with the namespaces it
   --  declares under the namespace rules: the rows of `_namespaces.tsv`, in
   --  memory. A path that declares none is absent. Empty when the rules are
   --  empty or cannot be read.
   function Namespaces
     (Env : Environment; Repo_Root : String; Paths : Lists.Vector)
      return Core.Links.Path_Sets.Map;

   --  Each path of Paths with the libraries it declares a dependency on under
   --  the dependency rules: the rows of `_deps.tsv`, in memory, with the same
   --  shape and the same empty cases as Namespaces.
   function Deps
     (Env : Environment; Repo_Root : String; Paths : Lists.Vector)
      return Core.Links.Path_Sets.Map;

   --  `build-deps [--repo <path>] [--out <path>]`: `_deps.tsv`, a row per
   --  file and library it declares a dependency on.
   function Run_Deps (Env : Environment; Args : Lists.Vector) return Exit_Code;

   --  `build-namespaces [--repo <path>] [--out <path>]`: `_namespaces.tsv`, a
   --  row per file and namespace it declares, more than one when its rule has
   --  aliases.
   function Run_Namespaces
     (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Declared;
