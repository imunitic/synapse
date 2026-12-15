with Synapse.Test_Repo;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.Code_Index;
with Synapse.Core.Graph_Model;
with Synapse.Core.Tag_Payload;
with Synapse.Ports.Extractor;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with Synapse.Commands.Tags_Cache;
with AUnit.Assertions;

package body Synapse.Commands.Refs.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Vault;

   package Port renames Synapse.Ports.Extractor;
   package Graph renames Synapse.Core.Graph_Model;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   Hash_A : constant String := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";

   function Make_Tag
     (Name, Kind : String; Line : Natural; Which : Graph.Role)
      return Graph.Tag is
     (Name => To_Unbounded_String (Name), Kind => To_Unbounded_String (Kind),
      Which      => Which, Line => Line,
      Expression => To_Unbounded_String (Name & "()"));

   --  A work directory with a tags cache of two files and one that no grammar
   --  could read: a definition, two calls and a plain reference of `run`.
   procedure Cache (F : aliased in out Fixture; Dir : Scratch) is
      Tags : Synapse.Core.Tag_Payload.Tag_Vectors.Vector;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      F.Vars.Set ("SYNAPSE_NAMESPACE", Synapse.Test_Repo.Namespace);
      Put_Config
        (Dir, "synapse-grammars.conf",
         "{""ext"": {""repo"": ""u"", ""scope"": ""s""}}");
      Ada.Directories.Create_Path (Path (Dir, "repo"));
      Ada.Directories.Create_Path (Path (Dir, Synapse.Test_Repo.Work_Rel));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "paths.tsv"),
         "a.ext" & HT & Hash_A & LF & "b.ext" & HT & Hash_A & LF & "c.none" &
         HT & Hash_A & LF);
      Tags.Append (Make_Tag ("run", "function", 1, Graph.Def));
      Tags.Append (Make_Tag ("run", "call", 5, Graph.Ref));
      F.Extractors.Source.Script
        ("a.ext", (Kind => Port.With_Tags, Tags => Tags));
      Tags.Clear;
      Tags.Append (Make_Tag ("run", "call", 2, Graph.Ref));
      Tags.Append (Make_Tag ("run", "implementation", 8, Graph.Ref));
      Tags.Append (Make_Tag ("stop", "function", 3, Graph.Def));
      F.Extractors.Source.Script
        ("b.ext", (Kind => Port.With_Tags, Tags => Tags));
      F.Extractors.Source.Script ("c.none", (Kind => Port.Unsupported));
   end Cache;

   procedure Build_Everything (F : aliased in out Fixture; Dir : Scratch) is
   begin
      Cache (F, Dir);
      Assert
        (Synapse.Commands.Tags_Cache.Run
           (Env (F),
            Args
              ("--repo-root", Path (Dir, "repo"), "--cache",
               Path (Dir, Synapse.Test_Repo.Work_Rel & "/_tags_cache.bin"), "--paths",
               Path (Dir, "paths.tsv"))) =
         0,
         "the cache is built: " & F.Console.Err_Text);
      Assert
        (Run_Build (Env (F), Args) = 0,
         "the index is built: " & F.Console.Err_Text);
      F.Console.Clear;
   end Build_Everything;

   procedure Build_Refs_Writes_The_Sorted_Index_And_Reports_Its_Counts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Build_Everything (F, Dir);
      Assert
        (Synapse.Adapters.File_Bytes.Read
           (Path (Dir, Synapse.Test_Repo.Work_Rel & "/_refs.tsv"), 100_000) =
         "run" & HT & "def" & HT & "function" & HT & "a.ext:1" & HT & "run()" &
         LF & "run" & HT & "ref" & HT & "call" & HT & "a.ext:5" & HT &
         "run()" & LF & "run" & HT & "ref" & HT & "call" & HT & "b.ext:2" &
         HT & "run()" & LF & "run" & HT & "ref" & HT & "implementation" & HT &
         "b.ext:8" & HT & "run()" & LF & "stop" & HT & "def" & HT &
         "function" & HT & "b.ext:3" & HT & "stop()" & LF,
         "sorted rows");
      Assert (Run_Build (Env (F), Args) = 0, "again");
      Assert
        (F.Console.Err_Text =
         "synapse-build-refs: 5 tags (2 def, 3 ref) over 2 files, 1 unsupported -> " &
         Path (Dir, Synapse.Test_Repo.Work_Rel & "/_refs.tsv") & LF,
         "the report: " & F.Console.Err_Text);
      Assert (F.Console.Out_Text = "", "on standard error only");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Build_Refs_Writes_The_Sorted_Index_And_Reports_Its_Counts;

   procedure Build_Refs_Takes_The_Cache_And_The_Output_By_Name
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Build_Everything (F, Dir);
      F.Vars.Set ("SYNAPSE_WORK_DIR", "");
      F.Vars.Set ("HOME", "");
      Assert
        (Run_Build
           (Env (F),
            Args
              ("--cache", Path (Dir, Synapse.Test_Repo.Work_Rel & "/_tags_cache.bin"), "--out",
               Path (Dir, "x.tsv"))) =
         0,
         "success: " & F.Console.Err_Text);
      Assert
        (Ada.Directories.Exists (Path (Dir, "x.tsv")), "written where asked");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Build_Refs_Takes_The_Cache_And_The_Output_By_Name;

   procedure Build_Refs_Says_When_There_Is_No_Cache
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Cache (F, Dir);
      Assert (Run_Build (Env (F), Args) = 1, "none");
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, Synapse.Test_Repo.Work_Rel & "/_tags_cache.bin"), [1 .. 100 => 'x']);
      F.Console.Clear;
      Assert (Run_Build (Env (F), Args) = 1, "unreadable");
      Assert
        (F.Console.Err_Text =
         "synapse-build-refs: unreadable cache: " &
         Path (Dir, Synapse.Test_Repo.Work_Rel & "/_tags_cache.bin") & LF,
         "the message");
      F.Vars.Set ("HOME", "");
      F.Vars.Set ("SYNAPSE_WORK_DIR", "");
      F.Vars.Set ("SYNAPSE_NAMESPACE", "w@m");
      F.Console.Clear;
      Assert (Run_Build (Env (F), Args) = 1, "no work directory");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Build_Refs_Says_When_There_Is_No_Cache;

   procedure Build_Refs_Arguments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Assert (Run_Build (Env (F), Args ("--wat")) = 2, "unknown");
      Assert (Run_Build (Env (F), Args ("--cache")) = 2, "dangling");
      F.Console.Clear;
      Assert (Run_Build (Env (F), Args ("-h")) = 0, "help");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text, "usage: synapse build-refs [--cache <path>]") =
         1,
         "usage");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Build_Refs_Arguments;

   procedure Callers_Prints_The_Calls_Of_A_Name (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Build_Everything (F, Dir);
      Assert (Run_Callers (Env (F), Args ("run")) = 0, "success");
      Assert
        (F.Console.Out_Text =
         "a.ext:6" & HT & "run()" & LF & "b.ext:3" & HT & "run()" & LF,
         "only the calls: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Prints_The_Calls_Of_A_Name;

   procedure Callers_With_All_Prints_Every_Def_And_Ref
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Build_Everything (F, Dir);
      Assert (Run_Callers (Env (F), Args ("run", "--all")) = 0, "success");
      Assert
        (F.Console.Out_Text =
         "def" & HT & "function" & HT & "a.ext:2" & HT & "run()" & LF & "ref" &
         HT & "call" & HT & "a.ext:6" & HT & "run()" & LF & "ref" & HT &
         "call" & HT & "b.ext:3" & HT & "run()" & LF & "ref" & HT &
         "implementation" & HT & "b.ext:9" & HT & "run()" & LF,
         "every row: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_With_All_Prints_Every_Def_And_Ref;

   procedure Callers_Matches_The_Whole_Name_And_Is_Quiet_About_None
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Build_Everything (F, Dir);
      Assert (Run_Callers (Env (F), Args ("ru")) = 0, "a prefix");
      Assert (Run_Callers (Env (F), Args ("runner")) = 0, "an extension");
      Assert (Run_Callers (Env (F), Args ("stop")) = 0, "a name with no call");
      Assert (F.Console.Out_Text = "", "nothing printed");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Matches_The_Whole_Name_And_Is_Quiet_About_None;

   procedure Callers_Reads_Another_Index_By_File_Or_Namespace
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Build_Everything (F, Dir);
      F.Vars.Set ("SYNAPSE_WORK_DIR", "");
      Assert
        (Run_Callers
           (Env (F), Args ("run", "--refs", Path (Dir, Synapse.Test_Repo.Work_Rel & "/_refs.tsv"))) =
         0,
         "by file");
      F.Console.Clear;
      Ada.Directories.Create_Path (Path (Dir, "home/.cache/synapse/work/w@m"));
      Ada.Directories.Copy_File
        (Path (Dir, Synapse.Test_Repo.Work_Rel & "/_refs.tsv"),
         Path (Dir, "home/.cache/synapse/work/w@m/_refs.tsv"));
      Assert
        (Run_Callers (Env (F), Args ("run", "--namespace", "w@m")) = 0,
         "by namespace");
      Assert
        (F.Console.Out_Text =
         "a.ext:6" & HT & "run()" & LF & "b.ext:3" & HT & "run()" & LF,
         "the same rows: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Reads_Another_Index_By_File_Or_Namespace;

   procedure Callers_Says_When_There_Is_No_Index (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Cache (F, Dir);
      Assert (Run_Callers (Env (F), Args ("run")) = 1, "code 1");
      Assert
        (F.Console.Err_Text =
         "synapse-callers: no reference index at " &
         Path (Dir, Synapse.Test_Repo.Work_Rel & "/_refs.tsv") & " -- run `synapse build-refs`" & LF,
         "the message: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Says_When_There_Is_No_Index;

   procedure Callers_Arguments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Assert (Run_Callers (Env (F), Args) = 2, "no name");
      Assert (Run_Callers (Env (F), Args ("a", "b")) = 2, "two names");
      Assert (Run_Callers (Env (F), Args ("-x")) = 2, "unknown flag");
      Assert (Run_Callers (Env (F), Args ("a", "--refs")) = 2, "dangling");
      Assert
        (Run_Callers
           (Env (F), Args ("a", "--refs", "r", "--namespace", "w@m")) =
         2,
         "both");
      F.Console.Clear;
      Assert (Run_Callers (Env (F), Args ("--help")) = 0, "help");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text, "usage: synapse callers <name> [--all | --defs]") =
         1,
         "usage");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Arguments;

   --  A code index beside the refs table: a.ext in the named cluster `lib` of
   --  the area `lib`, b.ext in no cluster.
   procedure Put_Index (Dir : Scratch) is
      I : Synapse.Core.Code_Index.Index;
      C : Synapse.Core.Code_Index.Cluster;
      A : Synapse.Core.Code_Index.Area;
   begin
      C.Key  := To_Unbounded_String ("lib");
      C.Name := To_Unbounded_String ("The library");
      C.Area := To_Unbounded_String ("lib");
      C.Files.Append (To_Unbounded_String ("a.ext"));
      A.Key        := To_Unbounded_String ("lib");
      A.Folder     := To_Unbounded_String ("lib");
      A.File_Count := 1;
      A.Clusters.Append (To_Unbounded_String ("lib"));
      I.Repo   := To_Unbounded_String ("widget");
      I.Branch := To_Unbounded_String ("main");
      I.Clusters.Append (C);
      I.Areas.Append (A);
      Synapse.Adapters.Code_Index_Store.Write
        (Path (Dir, Synapse.Test_Repo.Work_Rel), I, "2026-12-15 09:00");
   end Put_Index;

   --  One row of the JSON form. Cluster and Area are the last four members.
   function Row_JSON
     (Role, Kind, Path, Line, Text : String; Placed : Boolean) return String
   is ("{""role"":""" & Role & """,""kind"":""" & Kind & """,""path"":""" &
       Path & """,""line"":" & Line & ",""text"":""" & Text & """," &
       (if Placed then
          """cluster"":""lib"",""cluster_name"":""The library""," &
          """area"":""lib"",""area_name"":""lib""}"
        else """cluster"":"""",""cluster_name"":"""",""area"":""""," &
          """area_name"":""""}"));

   procedure Callers_Defs_Prints_The_Definitions
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Build_Everything (F, Dir);
      Assert (Run_Callers (Env (F), Args ("run", "--defs")) = 0, "success");
      Assert
        (F.Console.Out_Text = "a.ext:2" & HT & "run()" & LF,
         "only the definition: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Defs_Prints_The_Definitions;

   procedure Callers_Json_Says_Where_Each_Site_Belongs
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Check (Given : Lists.Vector; Wanted, Why : String) is
      begin
         F.Console.Clear;
         Assert (Run_Callers (Env (F), Given) = 0, Why);
         Assert
           (F.Console.Out_Text = Wanted & LF, Why & ": " & F.Console.Out_Text);
      end Check;

      Head : constant String := "{""name"":""run"",""rows"":[";
   begin
      Build_Everything (F, Dir);
      Put_Index (Dir);
      Check
        (Args ("run", "--defs", "--json"),
         Head & Row_JSON ("def", "function", "a.ext", "2", "run()", True) &
         "],""more"":false,""symbols"":true}",
         "definitions");
      Check
        (Args ("run", "--json"),
         Head & Row_JSON ("ref", "call", "a.ext", "6", "run()", True) & "," &
         Row_JSON ("ref", "call", "b.ext", "3", "run()", False) &
         "],""more"":false,""symbols"":true}",
         "calls, one in no cluster");
      Check
        (Args ("run", "--all", "--json", "--limit", "1"),
         Head & Row_JSON ("def", "function", "a.ext", "2", "run()", True) &
         "],""more"":true,""symbols"":true}",
         "cut by the limit");
      Check
        (Args ("run", "--json", "--limit", "2"),
         Head & Row_JSON ("ref", "call", "a.ext", "6", "run()", True) & "," &
         Row_JSON ("ref", "call", "b.ext", "3", "run()", False) &
         "],""more"":false,""symbols"":true}",
         "as many as the limit");
      Check
        (Args ("nothing", "--json"),
         "{""name"":""nothing"",""rows"":[],""more"":false,""symbols"":true}", "no site");
      Check
        (Args
           ("run", "--defs", "--json", "--refs",
            Path (Dir, Synapse.Test_Repo.Work_Rel & "/_refs.tsv")),
         Head & Row_JSON ("def", "function", "a.ext", "2", "run()", False) &
         "],""more"":false,""symbols"":true}",
         "no cluster with --refs");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Json_Says_Where_Each_Site_Belongs;

   procedure Callers_Json_Needs_No_Code_Index (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Wanted : constant String  :=
        "{""name"":""run"",""rows"":[" &
        Row_JSON ("def", "function", "a.ext", "2", "run()", False) &
        "],""more"":false,""symbols"":true}" & LF;
   begin
      Build_Everything (F, Dir);
      Assert
        (Run_Callers (Env (F), Args ("run", "--defs", "--json")) = 0
         and then F.Console.Out_Text = Wanted,
         "no index file: " & F.Console.Out_Text);
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, Synapse.Test_Repo.Work_Rel & "/_code_index.json"),
         "not an index");
      F.Console.Clear;
      Assert
        (Run_Callers (Env (F), Args ("run", "--defs", "--json")) = 0
         and then F.Console.Out_Text = Wanted,
         "an unreadable one: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Json_Needs_No_Code_Index;

   procedure Callers_Json_Says_When_No_Symbol_Is_Known
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Adapters.File_Bytes.Write (Path (Dir, "r.tsv"), "");
      Assert
        (Run_Callers
           (Env (F), Args ("run", "--json", "--refs", Path (Dir, "r.tsv"))) =
         0,
         "success: " & F.Console.Err_Text);
      Assert
        (F.Console.Out_Text =
         "{""name"":""run"",""rows"":[],""more"":false,""symbols"":false}" &
         LF,
         "an empty table: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Json_Says_When_No_Symbol_Is_Known;

   procedure Callers_Json_Takes_Any_Path_And_Any_Bytes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "r.tsv"),
         "run" & HT & "ref" & HT & "call" & HT & "C:/x/a.ext:12" & HT &
         "run(" & Character'Val (16#E9#) & ")" & LF);
      Assert
        (Run_Callers
           (Env (F), Args ("run", "--json", "--refs", Path (Dir, "r.tsv"))) =
         0,
         "success: " & F.Console.Err_Text);
      Assert
        (F.Console.Out_Text =
         "{""name"":""run"",""rows"":[" &
         Row_JSON
           ("ref", "call", "C:/x/a.ext", "13",
            "run(" & Character'Val (16#EF#) & Character'Val (16#BF#) &
            Character'Val (16#BD#) & ")",
            False) &
         "],""more"":false,""symbols"":true}" & LF,
         "the drive letter stays, a stray byte is replaced: " &
         F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Json_Takes_Any_Path_And_Any_Bytes;

   procedure Callers_Json_Arguments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      function Limit (Text : String) return Exit_Code is
        (Run_Callers (Env (F), Args ("run", "--json", "--limit", Text)));
   begin
      Build_Everything (F, Dir);
      Assert (Limit ("1") = 0 and then Limit ("1000") = 0, "the bounds");
      Assert (Limit ("0") = 2 and then Limit ("1001") = 2, "beyond them");
      Assert (Limit ("99999999999999999999") = 2, "a very large number");
      Assert
        (Limit ("-1") = 2 and then Limit ("ten") = 2 and then Limit ("") = 2,
         "no number");
      Assert
        (Run_Callers (Env (F), Args ("run", "--json", "--limit")) = 2,
         "dangling");
      Assert
        (Run_Callers (Env (F), Args ("run", "--limit", "5")) = 2,
         "--limit without --json");
      Assert
        (Run_Callers (Env (F), Args ("run", "--all", "--defs")) = 2,
         "--all and --defs");
      Assert (Run_Callers (Env (F), Args ("--json")) = 2, "no name");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Callers_Json_Arguments;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Refs");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Build_Refs_Writes_The_Sorted_Index_And_Reports_Its_Counts'Access,
         "Build refs writes the sorted index and reports its counts");
      Register_Routine
        (T, Build_Refs_Takes_The_Cache_And_The_Output_By_Name'Access,
         "Build refs takes the cache and the output by name");
      Register_Routine
        (T, Build_Refs_Says_When_There_Is_No_Cache'Access,
         "Build refs says when there is no cache");
      Register_Routine
        (T, Build_Refs_Arguments'Access, "Build refs arguments");
      Register_Routine
        (T, Callers_Prints_The_Calls_Of_A_Name'Access,
         "Callers prints the calls of a name");
      Register_Routine
        (T, Callers_With_All_Prints_Every_Def_And_Ref'Access,
         "Callers with all prints every def and ref");
      Register_Routine
        (T, Callers_Matches_The_Whole_Name_And_Is_Quiet_About_None'Access,
         "Callers matches the whole name and is quiet about none");
      Register_Routine
        (T, Callers_Reads_Another_Index_By_File_Or_Namespace'Access,
         "Callers reads another index by file or namespace");
      Register_Routine
        (T, Callers_Says_When_There_Is_No_Index'Access,
         "Callers says when there is no index");
      Register_Routine (T, Callers_Arguments'Access, "Callers arguments");
      Register_Routine
        (T, Callers_Defs_Prints_The_Definitions'Access,
         "Callers defs prints the definitions");
      Register_Routine
        (T, Callers_Json_Says_Where_Each_Site_Belongs'Access,
         "Callers json says where each site belongs");
      Register_Routine
        (T, Callers_Json_Needs_No_Code_Index'Access,
         "Callers json needs no code index");
      Register_Routine
        (T, Callers_Json_Says_When_No_Symbol_Is_Known'Access,
         "Callers json says when no symbol is known");
      Register_Routine
        (T, Callers_Json_Takes_Any_Path_And_Any_Bytes'Access,
         "Callers json takes any path and any bytes");
      Register_Routine
        (T, Callers_Json_Arguments'Access, "Callers json arguments");
   end Register_Tests;

end Synapse.Commands.Refs.Tests;
