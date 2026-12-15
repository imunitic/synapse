with AUnit.Assertions;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.Text_Lists;
with Synapse.Test_Scratch;

package body Synapse.Adapters.Code_Index_Store.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   package Code_Index renames Synapse.Core.Code_Index;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function U (S : String) return Unbounded_String renames
     To_Unbounded_String;

   function Sample return Code_Index.Index is
      Files  : Core.Text_Lists.Vector;
      Result : Code_Index.Index :=
        (Repo   => U ("synapse"), Branch => U ("main"),
         Remote => U ("origin"), Head => U ("dfe877df"),
         Root   => U ("/tmp/synapse"), others => <>);
   begin
      Files.Append (U ("synapse/src/commands/a.adb"));
      Files.Append (U ("synapse/src/commands/b.adb"));
      Result.Clusters.Append
        (Code_Index.Cluster'
         (Key         => U ("Synapse/Commands"),
          Folder      => U ("synapse/src/commands"),
          Namespace   => U ("Synapse.Commands"), Name => U ("Commands"),
          Files       => Files, others => <>));
      return Result;
   end Sample;

   procedure Write_Then_Read_Gives_The_Same_Index
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      Work : constant String := Test_Scratch.Path (Dir, "work");
   begin
      Write (Work, Sample, "2026-12-15 09:12");
      declare
         Got : constant Read_Outcome := Read (Work);
      begin
         Assert (Got.Index.Found, "an index was read");
         Assert
           (Code_Index.To_JSON (Got.Index.Value) = Code_Index.To_JSON (Sample),
            "the same index");
         Assert (Got.Why = "", "no reason");
      end;
      Assert
        (Path (Work) = Work & "/_code_index.json"
         and then Refresh_Lock (Work) = Work & "/_code_index.lock"
         and then Describe_Lock (Work) = Work & "/_code_index.describe.lock",
         "the file and lock paths");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Write_Then_Read_Gives_The_Same_Index;

   procedure A_Write_Leaves_A_Stamp_Of_The_Index
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Work : constant String  := Test_Scratch.Path (Dir, "work");
   begin
      Assert (not Read_Stamp (Work).Found, "no stamp before a write");
      Write (Work, Sample, "2026-12-15 09:12");
      declare
         Got : constant Stamp := Read_Stamp (Work);
      begin
         Assert (Got.Found, "a stamp");
         Assert
           (Got.Branch = "main" and then Got.Head = "dfe877df",
            "the index's branch and head");
         Assert (Got.Root = "/tmp/synapse", "the index's root");
         Assert (Got.Built = "2026-12-15 09:12", "the build time");
         Assert
           (Got.Clusters = 1 and then Got.Areas = 0,
            "the numbers of clusters and areas");
      end;
      Assert
        (Stamp_Path (Work) = Work & "/_code_index.head", "the stamp path");
      File_Bytes.Write (Stamp_Path (Work), "main" & Character'Val (10));
      Assert (not Read_Stamp (Work).Found, "one line is not a stamp");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Write_Leaves_A_Stamp_Of_The_Index;

   procedure A_Two_Line_Stamp_From_An_Older_Version_Is_Not_A_Stamp
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Work : constant String  := Test_Scratch.Path (Dir);
      LF   : constant Character := Character'Val (10);
   begin
      File_Bytes.Write (Stamp_Path (Work), "main" & LF & "dfe877df" & LF);
      Assert (not Read_Stamp (Work).Found, "a two-line stamp");
      File_Bytes.Write
        (Stamp_Path (Work),
         "main" & LF & "dfe877df" & LF & "/tmp/synapse" & LF
         & "2026-12-15 09:12" & LF & "many" & LF & "0" & LF);
      Assert (not Read_Stamp (Work).Found, "a count that is not a number");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Two_Line_Stamp_From_An_Older_Version_Is_Not_A_Stamp;

   procedure A_Missing_File_Reads_As_None (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      Got : constant Read_Outcome := Read (Test_Scratch.Path (Dir));
   begin
      Assert (not Got.Index.Found, "none");
      Assert (Got.Why = "", "no reason: missing is ordinary");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Missing_File_Reads_As_None;

   procedure A_Corrupt_File_Reads_As_None_With_The_Reason
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Work : constant String  := Test_Scratch.Path (Dir);
   begin
      File_Bytes.Write (Path (Work), "{""version"": 2, ""clusters"": [");
      declare
         Got : constant Read_Outcome := Read (Work);
      begin
         Assert (not Got.Index.Found, "none");
         Assert
           (Length (Got.Why) > 0
            and then Ada.Strings.Unbounded.Index
                       (Got.Why, "not a code index: ") = 1,
            "the reason: " & To_String (Got.Why));
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Corrupt_File_Reads_As_None_With_The_Reason;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Write_Then_Read_Gives_The_Same_Index'Access,
         "Write then read gives the same index");
      Register_Routine
        (T, A_Write_Leaves_A_Stamp_Of_The_Index'Access,
         "A write leaves a stamp of branch, head, root, build time and "
         & "counts");
      Register_Routine
        (T, A_Two_Line_Stamp_From_An_Older_Version_Is_Not_A_Stamp'Access,
         "A two-line stamp from an older version is not a stamp");
      Register_Routine
        (T, A_Missing_File_Reads_As_None'Access,
         "A missing file reads as none");
      Register_Routine
        (T, A_Corrupt_File_Reads_As_None_With_The_Reason'Access,
         "A corrupt file reads as none with the reason");
   end Register_Tests;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Adapters.Code_Index_Store");
   end Name;

end Synapse.Adapters.Code_Index_Store.Tests;
