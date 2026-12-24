with Ada.Directories;
with GNAT.OS_Lib;

with AUnit.Assertions;

with Synapse.Core.Text_Lists;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;

package body Synapse.Brain.Vault_Source.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Synapse.Test_Scratch;
   use Synapse.Test_Vault;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  A note with the frontmatter lines Fields.
   function Note (Fields : String; Text : String := "") return String is
     ("---" & LF & Fields & LF & "---" & LF & Text & LF);

   --  Opens the vault of Dir, whose projects are `widget=wd` alone.
   procedure Open_Vault
     (F   : aliased in out Synapse.Test_Environment.Fixture;
      Dir : Scratch;
      S   : in out Vault_Source)
   is
      Ok : Boolean;
   begin
      Use_Vault (F, Dir);
      Put_Config (Dir, "synapse-projects.conf", "widget=wd" & LF);
      S.Open (F.Vars'Unchecked_Access, Ok);
      Assert (Ok, "the vault opens");
   end Open_Vault;

   --  Gives a note a modification time on that day of January 2026, noon UTC.
   --  From seconds, because GM_Time_Of takes its parts as local time.
   procedure Set_Day (Dir : Scratch; Name : String; Day : Positive) is
      First_Noon : constant := 1_767_268_800;
   begin
      GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp
        (Path (Dir, "vault/" & Name),
         GNAT.OS_Lib.To_Ada
           (First_Noon + Long_Long_Integer (Day - 1) * 86_400));
   end Set_Day;

   --  The locators of Items in their order, each followed by a space.
   function Locators (Items : Port.Item_Vectors.Vector) return String is
      Result : Unbounded_String;
   begin
      for It of Items loop
         Append (Result, It.Locator & " ");
      end loop;
      return To_String (Result);
   end Locators;

   --  The names in their order, each as `=name;` when it is exact and as
   --  `~name;` when it is descriptive.
   function Text_Of (Names : Port.Name_Vectors.Vector) return String is
      use type Port.Name_Kind;
      Result : Unbounded_String;
   begin
      for N of Names loop
         Append (Result, (if N.Kind = Port.Exact then "=" else "~"));
         Append (Result, N.Text & ";");
      end loop;
      return To_String (Result);
   end Text_Of;

   procedure Check (Actual, Expected, What : String) is
   begin
      Assert (Actual = Expected, What & ": " & Actual);
   end Check;

   procedure No_Vault_Does_Not_Open (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F  : aliased Synapse.Test_Environment.Fixture;
      S  : Vault_Source;
      Ok : Boolean;
   begin
      S.Open (F.Vars'Unchecked_Access, Ok);
      Assert (not Ok, "no vault is named");
   end No_Vault_Does_Not_Open;

   procedure A_Note_Has_Its_Id_And_Title
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;
   begin
      Open_Vault (F, Dir, S);
      Put
        (Dir, "a/Some file.md",
         Note ("title: ""A: title""" & LF & "note_id: ""wd-001"""));
      Put (Dir, "a/t.md", Note ("title: Task" & LF & "task_id: wd-002"));
      Set_Day (Dir, "a/Some file.md", 5);
      declare
         It : constant Port.Item := S.Describe ("a/Some file.md").Value;
      begin
         Check (To_String (It.Id), "wd-001", "id");
         Check (To_String (It.Title), "A: title", "title");
         Check (To_String (It.Link), "synapse://note/wd-001", "link");
         Check (To_String (It.Locator), "a/Some file.md", "locator");
         Check (To_String (It.Changed), "2026-01-05T12:00:00Z", "changed");
      end;
      Check (To_String (S.Describe ("a/t.md").Value.Id), "wd-002", "task");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Note_Has_Its_Id_And_Title;

   procedure A_Note_Without_An_Id_Has_Its_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;
   begin
      Open_Vault (F, Dir, S);
      Put (Dir, "a/My own note.md", "Only text." & LF);
      declare
         It : constant Port.Item := S.Describe ("a/My own note.md").Value;
      begin
         Check (To_String (It.Id), "", "id");
         Check (To_String (It.Title), "My own note", "the file name");
         Check
           (To_String (It.Link), "synapse://note/a/My%20own%20note.md",
            "link");
      end;
      Check
        (To_String (S.Read ("a/My own note.md").Value), "Only text." & LF,
         "read");
      Check (Text_Of (S.Names ("a/My own note.md")), "~My own note;", "names");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Note_Without_An_Id_Has_Its_Path;

   procedure The_Project_Is_Found_In_Three_Ways
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;

      function Topic (Locator : String) return String is
        (To_String (S.Describe (Locator).Value.Topic));
   begin
      Open_Vault (F, Dir, S);
      Put (Dir, "field.md", Note ("project: ""gd""" & LF & "note_id: wd-1"));
      Put (Dir, "prefix.md", Note ("note_id: wd-2"));
      Put (Dir, "unknown.md", Note ("note_id: note-3"));
      Put (Dir, "none.md", "text");
      Check (Topic ("field.md"), "gd", "the field wins");
      Check (Topic ("prefix.md"), "wd", "a known prefix");
      Check (Topic ("unknown.md"), General, "an unknown prefix");
      Check (Topic ("none.md"), General, "nothing");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Project_Is_Found_In_Three_Ways;

   procedure Ticket_Numbers_In_A_Title_Are_Exact
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;

      --  The names of a note with that title and the id `wd-001`.
      function Names_Of (Title : String) return String is
      begin
         Put
           (Dir, "n.md",
            Note ("title: """ & Title & """" & LF & "note_id: wd-001"));
         return Text_Of (S.Names ("n.md"));
      end Names_Of;
   begin
      Open_Vault (F, Dir, S);
      Check
        (Names_Of ("TKT-73 and (ABC-123), TKT-73 again"),
         "=wd-001;=TKT-73;=ABC-123;"
         & "~TKT-73 and (ABC-123), TKT-73 again;",
         "each once, then the title");
      for Title of
        Core.Text_Lists.Set'
          (["UTF-8 and SHA-256", "ISO-8601, RFC-3339", "A-1", "TKT-",
            "TKT 73", "xTKT-73", "TKT-73b", "tkt-73"])
      loop
         Check (Names_Of (Title), "=wd-001;~" & Title & ";", "no ticket");
      end loop;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Ticket_Numbers_In_A_Title_Are_Exact;

   procedure A_Changed_File_Is_Given_Since_Its_Time
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;
   begin
      Open_Vault (F, Dir, S);
      for Name of Core.Text_Lists.Set'(["a.md", "b.md", "c.md"]) loop
         Put (Dir, Name, "text");
      end loop;
      Set_Day (Dir, "a.md", 5);
      Set_Day (Dir, "b.md", 6);
      Set_Day (Dir, "c.md", 7);
      Check (Locators (S.Changed_Since ("").Changed), "a.md b.md c.md ", "");
      declare
         --  The very time of b.md, in another offset.
         Found : constant Port.Changes :=
           S.Changed_Since ("2026-01-06T14:00:00+02:00");
      begin
         Check (Locators (Found.Changed), "b.md c.md ", "from that time on");
         Assert (Found.Present.Contains ("a.md"), "a.md is still there");
      end;
      Set_Day (Dir, "a.md", 8);
      Check
        (Locators (S.Changed_Since ("2026-01-08T00:00:00Z").Changed),
         "a.md ", "a file changed outside the CLI");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Changed_File_Is_Given_Since_Its_Time;

   procedure A_Deleted_Note_Is_Not_Present
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;
   begin
      Open_Vault (F, Dir, S);
      Put (Dir, "a.md", "text");
      Put (Dir, "b.md", "text");
      Ada.Directories.Delete_File (Path (Dir, "vault/a.md"));
      Assert (not S.Changed_Since ("").Present.Contains ("a.md"), "gone");
      Assert (S.Changed_Since ("").Present.Contains ("b.md"), "still there");
      Assert (not S.Read ("a.md").Found, "read");
      Assert (not S.Describe ("a.md").Found, "describe");
      Assert (S.Names ("a.md").Is_Empty, "names");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Deleted_Note_Is_Not_Present;

   procedure What_Is_No_Note_Is_No_Item
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;
   begin
      Open_Vault (F, Dir, S);
      for Name of
        Core.Text_Lists.Set'
          (["Index.md", ".synapse/views/v.md", "a/.hidden.md", "a/list.txt"])
      loop
         Put (Dir, Name, "token");
         Assert (not S.Read (Name).Found, "read " & Name);
         Assert (not S.Describe (Name).Found, "describe " & Name);
      end loop;
      Assert (not S.Read ("../home/x.md").Found, "outside the vault");
      Assert (S.Changed_Since ("").Present.Is_Empty, "none is present");
      Assert (S.Search ("token", 10).Is_Empty, "none is found");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end What_Is_No_Note_Is_No_Item;

   procedure Opening_Is_From_The_Summary_Or_The_Lead
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;

      --  Expects Expected for a note with that text, or nothing for "".
      procedure Check_Opening
        (Text, Expected, What : String; Most : Positive := 600) is
      begin
         Put (Dir, "n.md", Note ("title: ""A. Title.""", Text));
         declare
            Found : constant Port.Maybe_Text := S.Opening ("n.md", Most);
         begin
            Assert (Found.Found = (Expected /= ""), What & ": found");
            if Found.Found then
               Check (To_String (Found.Value), Expected, What);
            end if;
         end;
      end Check_Opening;
   begin
      Open_Vault (F, Dir, S);
      Check_Opening
        ("# T" & LF & "The lead." & LF & "## Summary" & LF & LF
         & "### Part" & LF & "The sum." & LF & "## More" & LF & "More.",
         "The sum.", "the summary wins");
      Check_Opening
        ("# T" & LF & "The lead." & LF & "```" & LF & "## Summary" & LF
         & "Code." & LF & "```",
         "The lead.", "a heading in a fence is none");
      Check_Opening
        ("Before." & LF & "# T" & LF & LF & "> Design note: [[D]]." & LF & LF
         & "The lead. It goes on" & LF & LF & "Next." & LF & "## More",
         "The lead.", "the lead after a quote");
      Check_Opening
        ("# T" & LF & "It is" & Character'Val (13) & LF & "wrapped.  " & LF
         & "Twice.",
         "It is wrapped. Twice.", "a wrapped paragraph");
      Check_Opening
        ("# T" & LF & "```" & LF & "Code." & LF & "```" & LF & "| Row. |" & LF
         & "What follows:" & LF & LF & "The text.",
         "The text.", "code, a table and what is no sentence");
      Check_Opening
        ("# T" & LF & "This one is long." & LF & LF & "Short.", "Short.",
         "one that is too long", Most => 10);
      Check_Opening ("Only text.", "Only text.", "no heading");
      Check_Opening
        ("Only text." & LF & "## More" & LF & "More.", "Only text.",
         "before the first heading");
      Check_Opening ("# T" & LF & "- One." & LF & "- Two.", "", "only a list");
      Check_Opening
        ("# T" & LF & "## More" & LF & "More.", "",
         "neither a summary nor a lead");
      Check_Opening ("", "", "no text");
      Assert (not S.Opening ("none.md", 600).Found, "no note");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Opening_Is_From_The_Summary_Or_The_Lead;

   procedure Search_Gives_The_Best_First
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Synapse.Test_Environment.Fixture;
      S   : Vault_Source;
   begin
      Open_Vault (F, Dir, S);
      Put (Dir, "Index.md", "token token token token");
      Put (Dir, "a.md", "one token");
      Put (Dir, "b.md", "a token, a token, a token");
      Put (Dir, "c.md", "nothing of it");
      Put (Dir, "d.md", "token and token");
      Check (Locators (S.Search ("token", 10)), "b.md d.md a.md ", "ranked");
      Check
        (Locators (S.Search ("token", 1)), "b.md ",
         "the index does not count for the limit");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Gives_The_Best_First;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Vault_Source");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, No_Vault_Does_Not_Open'Access,
         "No vault does not open");
      Register_Routine
        (T, A_Note_Has_Its_Id_And_Title'Access,
         "A note has its id and title");
      Register_Routine
        (T, A_Note_Without_An_Id_Has_Its_Path'Access,
         "A note without an id has its path");
      Register_Routine
        (T, The_Project_Is_Found_In_Three_Ways'Access,
         "The project is found in three ways");
      Register_Routine
        (T, Ticket_Numbers_In_A_Title_Are_Exact'Access,
         "Ticket numbers in a title are exact");
      Register_Routine
        (T, A_Changed_File_Is_Given_Since_Its_Time'Access,
         "A changed file is given since its time");
      Register_Routine
        (T, A_Deleted_Note_Is_Not_Present'Access,
         "A deleted note is not present");
      Register_Routine
        (T, What_Is_No_Note_Is_No_Item'Access,
         "What is no note is no item");
      Register_Routine
        (T, Opening_Is_From_The_Summary_Or_The_Lead'Access,
         "Opening is from the summary or the lead");
      Register_Routine
        (T, Search_Gives_The_Best_First'Access,
         "Search gives the best first");
   end Register_Tests;

end Synapse.Brain.Vault_Source.Tests;
