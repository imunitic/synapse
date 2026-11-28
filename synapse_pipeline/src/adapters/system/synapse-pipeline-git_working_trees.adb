with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Core.Text_Lists;

package body Synapse.Pipeline.Git_Working_Trees is

   use Ada.Strings.Unbounded;

   package Env renames Ada.Environment_Variables;

   Run_Limit : constant := 10 * 60;

   Blanks : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set
       (' ' & Character'Val (9) & Character'Val (10) & Character'Val (13));

   function U (Text : String) return Unbounded_String renames
     To_Unbounded_String;

   --  The words that are given, in order; one that is empty is not given.
   function Words
     (A : String; B, C, D, E, F, G, H : String := "")
      return Synapse.Core.Text_Lists.Vector
   is
      Result : Synapse.Core.Text_Lists.Vector;

      procedure Add (Word : String) is
      begin
         if Word /= "" then
            Result.Append (U (Word));
         end if;
      end Add;
   begin
      Add (A);
      Add (B);
      Add (C);
      Add (D);
      Add (E);
      Add (F);
      Add (G);
      Add (H);
      return Result;
   end Words;

   function No_Variables return Synapse.Core.Text_Lists.Vector is
      Result : Synapse.Core.Text_Lists.Vector;
   begin
      return Result;
   end No_Variables;

   --  Runs git in Directory with Arguments and the extra variables, with
   --  what keeps it from asking anyone anything and from reading the user's
   --  configuration of diff programs and quoting.
   function Run_Git
     (T         : in out Git_Working_Trees;
      Directory : String;
      Arguments : Synapse.Core.Text_Lists.Vector;
      Variables : Synapse.Core.Text_Lists.Vector := No_Variables)
      return Session_Process.Process_Outcome
   is
      Request : Session_Process.Process_Request;
   begin
      Request.Program := U ("git");
      for Item of Words
        ("--no-pager", "-c", "core.quotepath=off", "-c",
         "core.fsmonitor=false", "--literal-pathspecs")
      loop
         Request.Arguments.Append (Item);
      end loop;
      for Item of Arguments loop
         Request.Arguments.Append (Item);
      end loop;
      Request.Directory := U (Directory);
      Request.Environment.Append (U ("GIT_OPTIONAL_LOCKS=0"));
      Request.Environment.Append (U ("GIT_TERMINAL_PROMPT=0"));
      for Item of Variables loop
         Request.Environment.Append (Item);
      end loop;
      Request.Timeout_Seconds := Run_Limit;
      return T.Process.Run (Request);
   end Run_Git;

   function Succeeded
     (Outcome : Session_Process.Process_Outcome) return Boolean
   is (Outcome.Started and then not Outcome.Timed_Out
       and then Outcome.Exit_Code = 0);

   --  Text without the blanks and line breaks around it, as git ends what it
   --  prints.
   function Trimmed (Text : Unbounded_String) return String is
     (Ada.Strings.Fixed.Trim
        (To_String (Text),
         Left  => Blanks,
         Right => Blanks));

   --  Where the temporary index of the snapshot called Name is kept.
   function Index_Path (Name : String) return String is
      Folder : constant String :=
        (if Env.Exists ("TMPDIR") and then Env.Value ("TMPDIR") /= ""
         then Env.Value ("TMPDIR")
         elsif Env.Exists ("TEMP") and then Env.Value ("TEMP") /= ""
         then Env.Value ("TEMP")
         else "/tmp");
   begin
      return Folder & "/synapse-changes-" & Name & ".index";
   end Index_Path;

   procedure Forget (Path : String) is
   begin
      if Ada.Directories.Exists (Path) then
         Ada.Directories.Delete_File (Path);
      end if;
   exception
      when others =>
         null;
   end Forget;

   --  Starts the temporary index at Index as a copy of the repository's own
   --  index in Git_Dir, so that a tracked file an ignore rule matches stays
   --  in the snapshot, and git hashes again only the files whose stat
   --  changed. Without an index of its own it starts empty. The copy keeps
   --  the time the index was last written: git hashes again an entry no
   --  older than its index, since a file changed in the second it was staged
   --  looks unchanged, and a copy written now would hide that.
   procedure Seed (Git_Dir, Index : String) is
      Own : constant String := Git_Dir & "/index";
   begin
      Forget (Index);
      if Git_Dir /= "" and then Ada.Directories.Exists (Own) then
         Ada.Directories.Copy_File (Own, Index);
         GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp
           (Index, GNAT.OS_Lib.File_Time_Stamp (Own));
      end if;
   exception
      when others =>
         Forget (Index);
   end Seed;

   --  The line of Text numbered Number, without the blanks around it; empty
   --  when Text has fewer lines.
   function Line (Text : String; Number : Positive) return String is
      First : Natural := Text'First;
      Count : Positive := 1;
   begin
      for I in Text'Range loop
         if Text (I) = ASCII.LF then
            if Count = Number then
               return Ada.Strings.Fixed.Trim
                 (Text (First .. I - 1), Blanks, Blanks);
            end if;
            Count := Count + 1;
            First := I + 1;
         end if;
      end loop;
      if Count = Number then
         return Ada.Strings.Fixed.Trim
           (Text (First .. Text'Last), Blanks, Blanks);
      end if;
      return "";
   end Line;

   overriding
   function Snapshot
     (T : in out Git_Working_Trees; Directory, Name : String)
      return Working_Trees.Maybe_Text
   is
      Index     : constant String := Index_Path (Name);
      Variables : constant Synapse.Core.Text_Lists.Vector :=
        Words ("GIT_INDEX_FILE=" & Index);
      Inside    : constant Session_Process.Process_Outcome :=
        Run_Git
          (T, Directory,
           Words ("rev-parse", "--is-inside-work-tree", "--absolute-git-dir"));
      Answer    : constant String := To_String (Inside.Output);
   begin
      if not Succeeded (Inside) or else Line (Answer, 1) /= "true" then
         return Working_Trees.Maybe_Text'(Found => False);
      end if;
      Seed (Line (Answer, 2), Index);
      declare
         Added : constant Session_Process.Process_Outcome :=
           Run_Git (T, Directory, Words ("add", "-A"), Variables);
      begin
         if not Succeeded (Added) then
            Forget (Index);
            return Working_Trees.Maybe_Text'(Found => False);
         end if;
      end;
      declare
         Tree : constant Session_Process.Process_Outcome :=
           Run_Git (T, Directory, Words ("write-tree"), Variables);
      begin
         Forget (Index);
         if not Succeeded (Tree) or else Trimmed (Tree.Output) = "" then
            return Working_Trees.Maybe_Text'(Found => False);
         end if;
         return Working_Trees.Maybe_Text'
           (Found => True, Value => U (Trimmed (Tree.Output)));
      end;
   end Snapshot;

   overriding
   function Changes
     (T : in out Git_Working_Trees; Directory, Before, After : String)
      return Working_Trees.Maybe_Text
   is
      Diff : constant Session_Process.Process_Outcome :=
        Run_Git
          (T, Directory,
           Words
             ("diff", "--no-color", "--no-ext-diff", "--no-textconv",
              "--find-renames", Before, After));
   begin
      if not Succeeded (Diff) then
         return Working_Trees.Maybe_Text'(Found => False);
      end if;
      return Working_Trees.Maybe_Text'(Found => True, Value => Diff.Output);
   end Changes;

   overriding
   function Merge_Base
     (T : in out Git_Working_Trees; Directory : String)
      return Working_Trees.Maybe_Text
   is
      Base : constant Session_Process.Process_Outcome :=
        Run_Git
          (T, Directory,
           Words ("merge-base", "HEAD", "refs/remotes/origin/HEAD"));
   begin
      if not Succeeded (Base) or else Trimmed (Base.Output) = "" then
         return Working_Trees.Maybe_Text'(Found => False);
      end if;
      return Working_Trees.Maybe_Text'
        (Found => True, Value => U (Trimmed (Base.Output)));
   end Merge_Base;

   overriding
   function Pin
     (T : in out Git_Working_Trees; Directory, Ref, Tree : String)
      return Boolean
   is (Succeeded (Run_Git (T, Directory, Words ("update-ref", Ref, Tree))));

   overriding
   procedure Unpin (T : in out Git_Working_Trees; Directory, Ref : String) is
      Ignored : constant Session_Process.Process_Outcome :=
        Run_Git (T, Directory, Words ("update-ref", "-d", Ref));
   begin
      null;
   end Unpin;

end Synapse.Pipeline.Git_Working_Trees;
