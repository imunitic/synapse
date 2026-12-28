with Ada.Calendar;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.Git_Identity;
with Synapse.Adapters.Work_Dirs;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Graph_Support;
with Synapse.Commands.Index_Refresh;
with Synapse.Core.Code_Index;
with Synapse.Core.Enumerate;
with Synapse.Core.Identity;
with Synapse.Core.Index_Search;
with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;
with Synapse.Core.UTF8;
with Synapse.Ports.Process_Runner;

package body Synapse.Commands.Index is

   use Ada.Strings.Unbounded;

   package Support renames Synapse.Commands.Graph_Support;
   package Code_Index_Store renames Synapse.Adapters.Code_Index_Store;

   Prog : constant String    := "synapse-index";
   LF   : constant Character := Character'Val (10);
   HT   : constant Character := ASCII.HT;

   Usage_Text : constant String :=
     "usage: synapse index refresh" &
     " [--repo <dir> | --namespace <repo>@<branch>]" & LF &
     "       synapse index list [--json]" & LF &
     "       synapse index lookup <path> [--namespace <repo>@<branch>]" &
     LF &
     "       synapse index map [--clusters] [--json]" &
     " [--namespace <repo>@<branch>]" & LF &
     "       synapse index show <area|cluster> [--cluster] [--json]" &
     " [--namespace <repo>@<branch>]" & LF &
     "       synapse index find <text> [--limit <n>] [--json]" &
     " [--namespace <repo>@<branch>]" & LF & LF &
     "  refresh      brings this checkout's code index up to date" & LF &
     "  list         every code index on this machine: its namespace," &
     LF &
     "               checkout, build time, head, counts, and whether it" &
     LF &
     "               is current, behind or gone" & LF &
     "  lookup       the key and name of the cluster holding a path, then" &
     LF &
     "               the key and name of each area holding it, from the" &
     LF &
     "               top level down, tab-separated" & LF &
     "  map          the area map: one line per top-level area, at most 30" &
     LF &
     "  show         what an area holds: its line, then one line per" & LF &
     "               sub-area, or per cluster when it has none; or what a" &
     LF &
     "               cluster holds: its words, entry" &
     LF &
     "               symbols, the clusters it uses, what to read first" & LF &
     "               and its files. A cluster is its key, a file in it," &
     LF &
     "               or its name or folder when only one cluster has it;" &
     LF &
     "               an area is its key, or its name or folder when only" &
     LF &
     "               one area has it. An area wins over a cluster" & LF &
     "  find         the files whose path contains the text, and the" & LF &
     "               areas and clusters whose name, folder or words do," &
     LF &
     "               ASCII case ignored, the best match first: one line" &
     LF &
     "               per hit, file, area or cluster, then a tab and the" &
     LF &
     "               path or the key" & LF &
     "  --clusters   map only -- the cluster map instead of the area map" &
     LF &
     "  --cluster    show only -- the cluster, even when an area has the" &
     " name" & LF &
     "  --limit      find only -- at most that many files, areas and" & LF &
     "               clusters each, 1 to 500, default 50" & LF &
     "  --json       map, show, find and list only -- the same as compact" &
     " JSON;" & LF &
     "               find adds whether the limit left any out" & LF &
     "  --repo       refresh only -- that checkout's index, not the cwd's" &
     LF &
     "  --namespace  read forms -- another checkout's already-built " &
     "index," & LF &
     "               not the cwd's; read-only, no checkout of it needs to " &
     "exist" & LF &
     "               refresh -- refreshes the checkout that index names" &
     LF;

   function Usage (Env : Environment) return Exit_Code is
   begin
      Complain (Env, Usage_Text);
      Cli_Args.Print_Map_For (Env, "index");
      return 2;
   end Usage;

   function No_Work_Dir (Env : Environment) return Exit_Code is
   begin
      Complain (Env, Prog & ": no work directory" & LF);
      return 1;
   end No_Work_Dir;

   No_Index_Text : constant String :=
     "No code index yet; synapse index refresh builds one." & LF;

   --  The code index of the work directory, or none after saying why.
   procedure Read_Index
     (Env  :     Environment; Work : String;
      Read : out Code_Index_Store.Read_Outcome)
   is
   begin
      Read := Code_Index_Store.Read (Work);
      if not Read.Index.Found then
         if Length (Read.Why) > 0 then
            Complain
              (Env,
               Prog & ": unreadable code index (" & To_String (Read.Why) &
               "): " & Code_Index_Store.Path (Work) & LF);
         else
            Complain (Env, No_Index_Text);
         end if;
      end if;
   end Read_Index;

   --  `<key>TAB<name>` of an area, the name from its folder when it has
   --  none, as the area map names it.
   function Area_Columns
     (Index : Core.Code_Index.Index; A : Core.Code_Index.Area) return String
   is (To_String (A.Key) & HT &
       (if Length (A.Name) > 0 then To_String (A.Name)
        else Core.Code_Index.Folder_Name
            (To_String (A.Folder), Index.Boilerplate)));

   --  Whether a file of the checkout at Root changed after the index in Work
   --  was written, and no commit holds that yet: one `git status` names that
   --  is younger than the stamp, or is gone and still in `all.txt`. Files the
   --  index leaves out do not count. False when git fails.
   function Changed_Since_Built
     (Env : Environment; Root, Work : String) return Boolean
   is
      package Runner renames Synapse.Ports.Process_Runner;
      use type Ada.Calendar.Time;
      use type Ada.Directories.File_Kind;

      Built : constant Ada.Calendar.Time :=
        Ada.Directories.Modification_Time (Code_Index_Store.Stamp_Path (Work));

      Listing      : Unbounded_String;
      Listing_Read : Boolean := False;

      function Is_Listed (Path : String) return Boolean is
         Found : Boolean;
      begin
         if not Listing_Read then
            Support.Read_File
              (Work & "/all.txt", 256 * 1_024 * 1_024, Listing, Found);
            Listing      := LF & Listing;
            Listing_Read := True;
         end if;
         return Ada.Strings.Unbounded.Index (Listing, LF & Path & LF) > 0;
      end Is_Listed;

      function Counts (Path : String) return Boolean is
         Full : constant String := Root & "/" & Path;
      begin
         if Core.Enumerate.Is_Excluded (Path) then
            return False;
         elsif not Ada.Directories.Exists (Full) then
            return Is_Listed (Path);
         end if;
         return
           Ada.Directories.Kind (Full) = Ada.Directories.Ordinary_File
           and then Ada.Directories.Modification_Time (Full) > Built;
      exception
         --  A file that cannot be looked at says nothing about the others.
         when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
            return False;
      end Counts;

      Args   : Lists.Vector;
      Status : Runner.Result;
   begin
      --  Without its optional locks, so that it is never in the way of a git
      --  command the user runs in that checkout.
      Args.Append (To_Unbounded_String ("--no-optional-locks"));
      Args.Append (To_Unbounded_String ("status"));
      Args.Append (To_Unbounded_String ("--porcelain"));
      Args.Append (To_Unbounded_String ("-z"));
      Args.Append (To_Unbounded_String ("--untracked-files=all"));
      Status :=
        Env.Runner.Run
          ("git", Args, (Cwd => To_Unbounded_String (Root), others => <>));
      if not Runner.Succeeded (Status) then
         return False;
      end if;
      declare
         --  Each entry is two letters, a space and a path, ended by a NUL.
         --  After a renamed or copied file the path it had follows, as an
         --  entry without the letters.
         Text     : constant String := To_String (Status.Output);
         Start    : Positive        := Text'First;
         Old_Path : Boolean         := False;
      begin
         for I in Text'Range loop
            if Text (I) = ASCII.NUL then
               declare
                  Item : constant String := Text (Start .. I - 1);
                  Path : constant String :=
                    (if Old_Path then Item
                     else Item (Item'First + 3 .. Item'Last));
               begin
                  if Counts (Path) then
                     return True;
                  end if;
                  Old_Path :=
                    not Old_Path
                    and then (for some C of Item
                                (Item'First .. Item'First + 1) =>
                                C in 'R' | 'C');
               end;
               Start := I + 1;
            end if;
         end loop;
      end;
      return False;
   exception
      when Runner.Process_Failure =>
         return False;
   end Changed_Since_Built;

   --  How the index in Work, whose stamp is S, stands against the checkout
   --  the stamp names: `gone` when that is no longer a checkout of the
   --  stamp's branch, `behind` when its head has moved on or files changed
   --  without a commit, else `current`. Runs git only when the head is still
   --  the stamp's.
   function State_Of
     (Env : Environment; Work : String; S : Code_Index_Store.Stamp)
      return String
   is
      Root : constant String := To_String (S.Root);
   begin
      if Root = "" then
         return "gone";
      end if;
      declare
         Resolved : constant Core.Identity.Resolved :=
           Adapters.Git_Identity.Resolve (Root);
      begin
         if Core.Identity.Sanitize_Branch (To_String (S.Branch)) /=
           To_String (Resolved.Branch_Key)
         then
            return "gone";
         end if;
      end;
      if Adapters.Git_Identity.Head_Commit (Root) /= To_String (S.Head) then
         return "behind";
      end if;
      return
        (if Changed_Since_Built (Env, Root, Work) then "behind"
         else "current");
   exception
      when others =>
         return "gone";
   end State_Of;

   --  The namespaces under Root that have a code index, sorted by name.
   function Indexed_Namespaces (Root : String) return Core.Text_Lists.Vector
   is
      use type Ada.Directories.File_Kind;
      Names  : Core.Text_Lists.Sets.Set;
      Result : Core.Text_Lists.Vector;
      Search : Ada.Directories.Search_Type;
      Item   : Ada.Directories.Directory_Entry_Type;
   begin
      if not Ada.Directories.Exists (Root)
        or else Ada.Directories.Kind (Root) /= Ada.Directories.Directory
      then
         return Result;
      end if;
      Ada.Directories.Start_Search
        (Search, Root, "",
         [Ada.Directories.Directory => True, others => False]);
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Ada.Directories.Simple_Name (Item);
         begin
            if Name not in "." | ".."
              and then (for some C of Name => C = '@')
              and then Ada.Directories.Exists
                (Code_Index_Store.Path (Root & "/" & Name))
            then
               Names.Include (Name);
            end if;
         end;
      end loop;
      Ada.Directories.End_Search (Search);
      for Name of Names loop
         Result.Append (To_Unbounded_String (Name));
      end loop;
      return Result;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         return Result;
   end Indexed_Namespaces;

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   --  `synapse index list`: one line, or one JSON object, per namespace
   --  with a code index, from its stamp and what State_Of looks at.
   function List (Env : Environment; As_JSON : Boolean) return Exit_Code is
      package JSON renames Core.JSON;
      Root  : constant String := Adapters.Work_Dirs.Root (Env.Vars.all);
   begin
      if Root = "" then
         Complain (Env, Prog & ": no HOME, so no default work dir" & LF);
         return 1;
      end if;
      declare
         Names : constant Core.Text_Lists.Vector := Indexed_Namespaces (Root);
         Items : JSON.Value_Array (1 .. Natural (Names.Length));
         Text  : Unbounded_String;
      begin
         for K in Items'Range loop
            declare
               Name  : constant String := To_String (Names (K));
               S     : constant Code_Index_Store.Stamp :=
                 Code_Index_Store.Read_Stamp (Root & "/" & Name);
               State : constant String :=
                 (if S.Found then State_Of (Env, Root & "/" & Name, S)
                  else "unknown");
               Head  : constant String := To_String (S.Head);

               function Str (V : String) return JSON.Value is
                 (JSON.Make_String
                    (if Core.UTF8.Is_Valid (V) then V else ""));

               function Member
                 (Key : String; Item : JSON.Value) return JSON.Member is
                 ((Key => To_Unbounded_String (Key), Item => Item));
            begin
               Items (K) :=
                 JSON.Make_Object
                   ([Member ("namespace", Str (Name)),
                     Member ("root", Str (To_String (S.Root))),
                     Member ("built", Str (To_String (S.Built))),
                     Member ("head", Str (Head)),
                     Member
                       ("clusters",
                        JSON.Make_Integer (Long_Long_Integer (S.Clusters))),
                     Member
                       ("areas",
                        JSON.Make_Integer (Long_Long_Integer (S.Areas))),
                     Member ("state", Str (State))]);
               if not S.Found then
                  Append
                    (Text,
                     "- " & Name & " -- unknown: its stamp is from an older" &
                     " version; index refresh in its checkout records it" &
                     LF);
               else
                  Append
                    (Text,
                     "- " & Name & " -- " & To_String (S.Root) & " | built " &
                     To_String (S.Built) & " at " &
                     Head (Head'First ..
                             Head'First - 1 + Natural'Min (8, Head'Length)) &
                     " | " & Image (S.Clusters) & " clusters, " &
                     Image (S.Areas) & " areas | " & State & LF);
               end if;
            end;
         end loop;
         if As_JSON then
            Say (Env, JSON.To_String (JSON.Make_Array (Items)) & LF);
         else
            Say (Env, To_String (Text));
         end if;
      end;
      return 0;
   end List;

   Default_Find_Limit : constant := 50;
   Max_Find_Limit     : constant := 500;

   --  The value of `--limit`, 0 when it is not a number from 1 to
   --  Max_Find_Limit.
   function Find_Limit (Text : String) return Natural is
      N : Natural := 0;
   begin
      for C of Text loop
         if C not in '0' .. '9' then
            return 0;
         end if;
         N := N * 10 + Character'Pos (C) - Character'Pos ('0');
         if N > Max_Find_Limit then
            return 0;
         end if;
      end loop;
      return N;
   end Find_Limit;

   --  What `index find` found, as compact JSON. An area and a cluster have
   --  the members `index map` gives them.
   function Hits_JSON
     (Index : Core.Code_Index.Index; Found : Core.Index_Search.Hits)
      return String
   is
      package JSON renames Core.JSON;

      function Member (Key : String; Item : JSON.Value) return JSON.Member is
        ((Key => To_Unbounded_String (Key), Item => Item));

      function Text (S : Unbounded_String) return JSON.Value is
        (JSON.Make_String (To_String (S)));

      --  The object `index show --json` prints, without the lists of what
      --  the area or the cluster holds: what is left is its map entry.
      function Map_Entry (Shown : String) return JSON.Value is
         Whole : constant JSON.Value := JSON.Parse (Shown).Item;
         Kept  : JSON.Member_Array (1 .. JSON.Length (Whole));
         Last  : Natural := 0;
      begin
         for K in Kept'Range loop
            if JSON.Member_Key (Whole, K) not in
              "files" | "reading_set" | "clusters" | "areas"
            then
               Last        := Last + 1;
               Kept (Last) :=
                 Member
                   (JSON.Member_Key (Whole, K), JSON.Member_At (Whole, K));
            end if;
         end loop;
         return JSON.Make_Object (Kept (1 .. Last));
      end Map_Entry;

      --  Index without its areas and clusters, so that showing an area does
      --  not gather everything it holds.
      Bare     : constant Core.Code_Index.Index :=
        (Boilerplate => Index.Boilerplate, others => <>);
      Files    : JSON.Value_Array (1 .. Natural (Found.Files.Length));
      Areas    : JSON.Value_Array (1 .. Natural (Found.Areas.Length));
      Clusters : JSON.Value_Array (1 .. Natural (Found.Clusters.Length));
   begin
      for K in Files'Range loop
         declare
            Hit : Core.Index_Search.File_Hit renames Found.Files (K);
         begin
            Files (K) :=
              JSON.Make_Object
                ([Member ("path", Text (Hit.Path)),
                  Member ("cluster", Text (Hit.Cluster_Key)),
                  Member ("cluster_name", Text (Hit.Cluster_Name)),
                  Member ("area", Text (Hit.Area_Key)),
                  Member ("area_name", Text (Hit.Area_Name))]);
         end;
      end loop;
      for K in Areas'Range loop
         Areas (K) :=
           Map_Entry
             (Core.Code_Index.Show_Area_JSON
                (Bare, Index.Areas (Found.Areas (K))));
      end loop;
      for K in Clusters'Range loop
         Clusters (K) :=
           Map_Entry
             (Core.Code_Index.Show_JSON
                (Bare, Index.Clusters (Found.Clusters (K))));
      end loop;
      return
        JSON.To_String
          (JSON.Make_Object
             ([Member ("repo", Text (Index.Repo)),
               Member ("branch", Text (Index.Branch)),
               Member ("files", JSON.Make_Array (Files)),
               Member ("areas", JSON.Make_Array (Areas)),
               Member ("clusters", JSON.Make_Array (Clusters)),
               Member
                 ("more",
                  JSON.Make_Object
                    ([Member ("files", JSON.Make_Boolean (Found.More_Files)),
                      Member ("areas", JSON.Make_Boolean (Found.More_Areas)),
                      Member
                        ("clusters",
                         JSON.Make_Boolean (Found.More_Clusters))]))]));
   end Hits_JSON;

   --  What `index find` found, one line per hit: its kind, a tab, then the
   --  path or the key.
   function Hits_Text
     (Index : Core.Code_Index.Index; Found : Core.Index_Search.Hits)
      return String
   is
      Result : Unbounded_String;
   begin
      for Hit of Found.Files loop
         Append (Result, "file" & HT & To_String (Hit.Path) & LF);
      end loop;
      for At_A of Found.Areas loop
         Append
           (Result, "area" & HT & To_String (Index.Areas (At_A).Key) & LF);
      end loop;
      for At_C of Found.Clusters loop
         Append
           (Result,
            "cluster" & HT & To_String (Index.Clusters (At_C).Key) & LF);
      end loop;
      return To_String (Result);
   end Hits_Text;

   --  `index refresh --namespace`: refreshes the checkout the namespace's
   --  stamp names, when it is still a checkout of that branch.
   function Refresh_Namespace
     (Env : Environment; Namespace : String) return Exit_Code
   is
      Work : constant Support.Maybe_Path :=
        Support.Work_Dir_For_Namespace (Env, Namespace, Prog);
   begin
      if not Work.Found then
         return 1;
      end if;
      declare
         S    : constant Code_Index_Store.Stamp :=
           Code_Index_Store.Read_Stamp (To_String (Work.Value));
         Root : constant String := To_String (S.Root);
      begin
         if S.Found
           and then State_Of (Env, To_String (Work.Value), S) in
             "current" | "behind"
         then
            return Index_Refresh.Refresh (Env, Root);
         end if;
         Complain
           (Env,
            Prog & ": no checkout of " & Namespace & " to refresh (" &
            (if S.Found and then Root /= "" then Root
             else "no root recorded") &
            "); index refresh --repo <dir> refreshes one" & LF);
         return 1;
      end;
   end Refresh_Namespace;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Positional, Namespace, Repo   : Unbounded_String;
      Has_Positional, Has_Namespace : Boolean  := False;
      Has_Repo                      : Boolean  := False;
      Clusters, Cluster_Only, As_JSON : Boolean := False;
      Limit                         : Natural  := Default_Find_Limit;
      I                             : Positive := 2;
   begin
      if Args.Is_Empty then
         return Usage (Env);
      end if;
      declare
         Form : constant String := To_String (Args (1));
      begin
         --  Before anything resolves: help must work outside a repository.
         if Cli_Args.Is_Help (Form) then
            Complain (Env, Usage_Text);
            Cli_Args.Print_Map_For (Env, "index");
            return 0;
         end if;
         if Form not in
           "refresh" | "lookup" | "map" | "show" | "list" | "find"
         then
            return Usage (Env);
         end if;
         while I <= Natural (Args.Length) loop
            declare
               Arg : constant String := To_String (Args (I));
            begin
               if Arg = "--namespace" and then Form /= "list" then
                  if I = Natural (Args.Length) then
                     return Usage (Env);
                  end if;
                  I             := I + 1;
                  Namespace     := Args (I);
                  Has_Namespace := True;
               elsif Arg = "--repo" and then Form = "refresh" then
                  if I = Natural (Args.Length) then
                     return Usage (Env);
                  end if;
                  I        := I + 1;
                  Repo     := Args (I);
                  Has_Repo := True;
               elsif Arg = "--clusters" and then Form = "map" then
                  Clusters := True;
               elsif Arg = "--cluster" and then Form = "show" then
                  Cluster_Only := True;
               elsif Arg = "--limit" and then Form = "find" then
                  if I = Natural (Args.Length) then
                     return Usage (Env);
                  end if;
                  I     := I + 1;
                  Limit := Find_Limit (To_String (Args (I)));
                  if Limit = 0 then
                     return Usage (Env);
                  end if;
               elsif Arg = "--json"
                 and then Form in "map" | "show" | "list" | "find"
               then
                  As_JSON := True;
               elsif Cli_Args.Is_Flag (Arg) then
                  return Usage (Env);
               elsif Form in "lookup" | "show" | "find"
                 and then not Has_Positional
               then
                  Positional     := Args (I);
                  Has_Positional := True;
               else
                  return Usage (Env);
               end if;
            end;
            I := I + 1;
         end loop;

         if Form = "refresh" then
            if Has_Repo and then Has_Namespace then
               return Usage (Env);
            elsif Has_Repo then
               return Index_Refresh.Refresh (Env, To_String (Repo));
            elsif Has_Namespace then
               return Refresh_Namespace (Env, To_String (Namespace));
            end if;
            return Index_Refresh.Refresh (Env);
         end if;
         if Form = "list" then
            return List (Env, As_JSON);
         end if;
         if Form in "lookup" | "show" and then not Has_Positional then
            return Usage (Env);
         end if;
         if Form = "find" and then Length (Positional) = 0 then
            return Usage (Env);
         end if;

         declare
            Work : constant Support.Maybe_Path :=
              (if Has_Namespace then
                 Support.Work_Dir_For_Namespace
                   (Env, To_String (Namespace), Prog)
               else Support.Work_Dir (Env, Prog));
            Read : Code_Index_Store.Read_Outcome;
         begin
            if not Work.Found then
               return No_Work_Dir (Env);
            end if;
            Read_Index (Env, To_String (Work.Value), Read);
            if not Read.Index.Found then
               return 1;
            end if;
            if Form = "map" then
               declare
                  Index : constant Core.Code_Index.Index := Read.Index.Value;
               begin
                  if As_JSON then
                     Say
                       (Env,
                        (if Clusters then
                           Core.Code_Index.Cluster_Map_JSON (Index)
                         else Core.Code_Index.Map_JSON (Index)) & LF);
                  elsif Clusters then
                     Say (Env, Core.Code_Index.Render_Map (Index) & LF);
                  else
                     Say (Env, Core.Code_Index.Render_Area_Map (Index) & LF);
                  end if;
                  return 0;
               end;
            end if;
            if Form = "find" then
               declare
                  Index : constant Core.Code_Index.Index := Read.Index.Value;
                  Found : constant Core.Index_Search.Hits :=
                    Core.Index_Search.Find
                      (Index, To_String (Positional), Limit);
               begin
                  Say
                    (Env,
                     (if As_JSON then Hits_JSON (Index, Found) & LF
                      else Hits_Text (Index, Found)));
                  return 0;
               end;
            end if;
            if Form = "show" then
               declare
                  Index : constant Core.Code_Index.Index := Read.Index.Value;
                  Name  : constant String := To_String (Positional);
                  --  An area wins over a cluster of the same name: it is the
                  --  way down, and the cluster is one of its parts.
                  At_A  : constant Natural :=
                    (if Cluster_Only then 0
                     else Core.Code_Index.Find_Area (Index, Name));
                  At_C  : constant Natural :=
                    (if At_A > 0 then 0
                     else Core.Code_Index.Find (Index, Name));
               begin
                  if At_C > 0 then
                     Say
                       (Env,
                        (if As_JSON then
                           Core.Code_Index.Show_JSON
                             (Index, Index.Clusters (At_C)) & LF
                         else Core.Code_Index.Show (Index.Clusters (At_C))));
                  elsif At_A > 0 then
                     Say
                       (Env,
                        (if As_JSON then
                           Core.Code_Index.Show_Area_JSON
                             (Index, Index.Areas (At_A)) & LF
                         else Core.Code_Index.Show_Area
                             (Index, Index.Areas (At_A))));
                  else
                     Complain
                       (Env,
                        Prog & ": no single " &
                        (if Cluster_Only then "" else "area or ") &
                        "cluster is " &
                        Name & "; synapse index map lists them" & LF);
                     return 1;
                  end if;
                  return 0;
               end;
            end if;
            declare
               Index : constant Core.Code_Index.Index := Read.Index.Value;
               At_C  : constant Natural :=
                 Core.Code_Index.Cluster_Of (Index, To_String (Positional));
            begin
               if At_C = 0 then
                  return 1;
               end if;
               declare
                  C    : constant Core.Code_Index.Cluster :=
                    Index.Clusters (At_C);
                  Name : constant String                  :=
                    (if Length (C.Name) > 0 then To_String (C.Name)
                     else Core.Code_Index.Folder_Name (To_String (C.Key)));
                  Chain : constant Core.Code_Index.Position_Lists.Vector :=
                    Core.Code_Index.Area_Chain (Index, To_String (C.Key));
                  Line  : Unbounded_String :=
                    To_Unbounded_String (To_String (C.Key) & HT & Name);
               begin
                  if Chain.Is_Empty then
                     Append (Line, HT & "" & HT);
                  end if;
                  for At_A of Chain loop
                     Append
                       (Line, HT & Area_Columns (Index, Index.Areas (At_A)));
                  end loop;
                  Say (Env, To_String (Line) & LF);
                  return 0;
               end;
            end;
         end;
      end;
   end Run;

end Synapse.Commands.Index;
