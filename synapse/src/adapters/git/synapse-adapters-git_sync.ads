with Synapse.Adapters.Dir_Lock;
with Synapse.Ports.Process_Runner;
with Synapse.Ports.Store;

--  The vault's own version control: the git operations over one directory
--  that the git store and the background pusher share. Git runs through a
--  process runner. Every operation takes the vault path; a git that cannot
--  be started raises Process_Failure.

package Synapse.Adapters.Git_Sync is

   --  The port git is run through.
   package Runner renames Synapse.Ports.Process_Runner;

   --  Whoever changes a file of the vault holds the sync lock, from reading
   --  the file to the commit: a write that a rebase does not know of would be
   --  lost. It lives inside the repository, is held only for work on this
   --  machine and never for the network, and is taken to be abandoned after
   --  this long.
   Lock_Stale_After : constant Duration := 60.0;

   --  The path of the sync lock of the vault.
   function Lock_Path (Vault : String) return String;

   --  Whoever pulls or pushes holds the lock of the network all the time, so
   --  that only one is at it. Nobody who writes waits for it.
   Push_Stale_After : constant Duration := 180.0;

   --  The path of the network lock of the vault.
   function Push_Lock_Path (Vault : String) return String;

   --  Up to Max_Tries attempts, 0.2 seconds apart, for a caller that is
   --  already detached.
   procedure Acquire_For_Network
     (Vault : String; Max_Tries : Positive; L : in out Dir_Lock.Lock);

   --  One attempt, never waiting.
   procedure Try_Acquire (Vault : String; L : in out Dir_Lock.Lock);

   --  Up to Max_Tries attempts, Pause seconds apart.
   procedure Acquire_With_Retry
     (Vault     : String;
      Max_Tries : Positive;
      L         : in out Dir_Lock.Lock;
      Pause     : Duration := 0.2);

   --  How often one who writes tries, and how long between two tries: ten
   --  seconds together, far longer than anybody holds the lock. The pause is
   --  short, so that one who writes again and again does not keep the others
   --  out.
   Write_Tries : constant := 500;
   Write_Pause : constant Duration := 0.02;

   --  Takes the lock for a change, making the repository first when there is
   --  none. Busy is True when somebody else kept it all the time; nothing may
   --  be changed then. When there can be no lock, because git made no
   --  repository, L is not held and Busy is False: nothing syncs such a
   --  vault either.
   procedure Acquire_For_Change
     (R         : in out Runner.Runner'Class;
      Vault     : String;
      L         : in out Dir_Lock.Lock;
      Busy      : out Boolean;
      Max_Tries : Positive := Write_Tries);

   --  The tracked upstream's short name (`origin/main`), or nothing: no
   --  remote, or one never pushed to, is ordinary.
   function Upstream_Of
     (R : in out Runner.Runner'Class; Vault : String)
      return Ports.Store.Maybe_Text;

   --  Fetches, and rebases local commits that are not pushed onto what is
   --  new. The caller holds the lock of the network and not the sync lock: the
   --  fetch takes the time and changes no file, so only the work after it is
   --  done under the sync lock, with everything committed before. Without news
   --  no file is touched. A conflict is aborted at once instead of leaving
   --  markers in a note.
   --  True when it is safe to go on: up to date, pulled cleanly, or there is
   --  no upstream. False also when the lock was not to be had.
   function Pull (R : in out Runner.Runner'Class; Vault : String)
      return Boolean;

   --  The commit message for these staged paths, one per line: `vault: ` and
   --  the paths comma-separated, or `vault: N files` for more than four.
   function Commit_Message (Staged : String) return String;

   --  `git add -A`, then a commit when that staged anything, with a local
   --  identity set first only if none resolves. Quiet when git says no.
   procedure Commit_If_Dirty (R : in out Runner.Runner'Class; Vault : String);

   --  The number of local commits not on the upstream; zero without one.
   function Commits_Ahead (R : in out Runner.Runner'Class; Vault : String)
      return Natural;

   --  Pushes when commits are ahead (counted after any pull). A failed push
   --  is silent.
   procedure Push_If_Ahead (R : in out Runner.Runner'Class; Vault : String);

   --  `git init` when Vault has no `.git` directory.
   procedure Ensure_Repo (R : in out Runner.Runner'Class; Vault : String);

   --  The commit a write, rename or delete makes after it. With a Mine that
   --  is held, the caller has the lock already and the commit is made at once.
   --  Else: ensure a repository, try the lock without waiting, and commit if
   --  dirty while holding it. When another holder has the lock nothing is
   --  committed: the change is already on disk and the next commit or the
   --  pusher sweeps it up. Returns whether the lock was held, so a caller can
   --  go on to check for a push; failures of git are not raised.
   procedure Commit_Under_Lock
     (R         : in out Runner.Runner'Class;
      Vault     : String;
      Committed : out Boolean;
      Mine      : access constant Dir_Lock.Lock := null);

   --  The body of the background pusher: take the lock of the network (up to
   --  ten tries), pull, stopping if that fails, commit whatever was changed
   --  without a commit, then push, in that order so the catch-up commit goes
   --  out in the same cycle.
   procedure Run_Pusher (R : in out Runner.Runner'Class; Vault : String);

end Synapse.Adapters.Git_Sync;
