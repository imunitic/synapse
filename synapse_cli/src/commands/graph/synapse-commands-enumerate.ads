--  `enumerate`: the files worth graphing, written to the work directory.
package Synapse.Commands.Enumerate is

   --  `enumerate [--reenumerate]`.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

   --  The command without its arguments, for the repository at Identity_Path
   --  (`.` for the command line).
   function Enumerate
     (Env : Environment; Identity_Path : String; Reenumerate : Boolean)
      return Exit_Code;

   --  Why Files_Of could not list: the program that failed, or None.
   type Listing_Failure is (None, Git_Failed, Grep_Failed);

   --  The files of the checkout at Root, each once and in byte order: those
   --  git tracks and the new ones it does not know yet, without what
   --  `.gitignore` names and without those that are not on the disk. The
   --  user's own exclusion patterns are applied: those of
   --  `SYNAPSE_EXTRA_EXCLUDE_RE` and `synapse-ignore-files.conf`, as one
   --  `grep -vE`. Not the shipped binary and noise filters, which
   --  `enumerate` applies on top.
   procedure Files_Of
     (Env     :     Environment; Root : String; Paths : out Lists.Vector;
      Failure : out Listing_Failure);

   --  Brings `all.txt` and `oversize.txt` up to date and reports on standard
   --  output: a banner when it rebuilds, the oversize report when anything
   --  was skipped, and `enumerated: N`. An existing non-empty `all.txt` is
   --  reused unless Reenumerate says to rebuild it. False, after saying why,
   --  when git cannot list the files.
   function Ensure
     (Env : Environment; Repo_Root, Work_Dir : String; Reenumerate : Boolean)
      return Boolean;

end Synapse.Commands.Enumerate;
