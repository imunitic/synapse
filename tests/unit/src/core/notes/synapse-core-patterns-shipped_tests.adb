with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Adapters.Fake_Store;
with Synapse.Core.JSON.Builders;
with Synapse.Core.Note_Check;
with Synapse.Core.Note_Model;
with Synapse.Core.Note_Operators;
with Synapse.Core.Note_Schema;
with Synapse.Core.Schema_Language;
with Synapse.Core.Vault_Views;

package body Synapse.Core.Patterns.Shipped_Tests is

   use AUnit.Assertions;
   use JSON.Builders;
   use type Note_Model.Mode;
   use type Vault_Views.Definition_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  The tests run from tests/unit.
   Shipped_Root : constant String := "../../packages/synapse";

   ---------------------------------------------------------------------------
   --  The rules as they were in JsonLogic, with ' for each double quote.
   --  The views are without their descriptions.
   ---------------------------------------------------------------------------

   Old_Note : constant String :=
     "Check Filename_Is_Title [Rule => {'eq': [{'var': "
     & "'filename.stem'}, {'var': 'frontmatter.title'}]}, "
     & "  Message => 'filename.stem: must equal frontmatter.title']; "
     & "Check Updated_After [Rule => {'lte': [{'var': 'created_epoch'}, "
     & "{'var': 'updated_epoch'}]}, "
     & "  Message => 'frontmatter.updated: must not precede "
     & "frontmatter.created']; "
     & "Check Created_Is_Updated [On => Create, "
     & "  Rule => {'eq': [{'var': 'created_epoch'}, {'var': "
     & "'updated_epoch'}]}, "
     & "  Message => 'frontmatter.created: must equal frontmatter.updated "
     & "on creation']; "
     & "Check Summary_Has_Content [Rule => {'>': [{'var': "
     & "'body.sections.Summary.words'}, 0]}, "
     & "  Message => 'the Summary is empty']; "
     & "Lint No_Hard_Wrap [For_Each => 'body.blocks', "
     & "  Where => {'==': [{'var': 'kind'}, 'paragraph']}, "
     & "  Rule => {'==': [{'var': 'lines'}, 1]}, "
     & "  Message => 'a paragraph is wrapped by hand', "
     & "  Severity => Warn]; ";

   Old_Task : constant String :=
     "Check Filename_Is_Title [Rule => {'eq': [{'var': "
     & "'filename.stem'}, {'var': 'frontmatter.title'}]}, "
     & "  Message => 'filename.stem: must equal frontmatter.title']; "
     & "Check Updated_After [Rule => {'lte': [{'var': 'created_epoch'}, "
     & "{'var': 'updated_epoch'}]}, "
     & "  Message => 'frontmatter.updated: must not precede "
     & "frontmatter.created']; "
     & "Check Created_Is_Updated [On => Create, "
     & "  Rule => {'eq': [{'var': 'created_epoch'}, {'var': "
     & "'updated_epoch'}]}, "
     & "  Message => 'frontmatter.created: must equal frontmatter.updated "
     & "on creation']; "
     & "Check Todo_On_Create [On => Create, "
     & "  Rule => {'eq': [{'var': 'frontmatter.status'}, 'TODO']}, "
     & "  Message => 'frontmatter.status: must equal TODO on creation']; "
     & "Lint No_Hard_Wrap [For_Each => 'body.blocks', "
     & "  Where => {'==': [{'var': 'kind'}, 'paragraph']}, "
     & "  Rule => {'==': [{'var': 'lines'}, 1]}, "
     & "  Message => 'a paragraph is wrapped by hand', "
     & "  Severity => Warn]; "
     & "Lint Title_Without_Id [Rule => {'!': {'starts_with': [{'var': "
     & "'frontmatter.title'}, "
     & "  {'var': 'frontmatter.task_id'}]}}, "
     & "  Severity => Warn]; ";

   Old_Design : constant String :=
     "Check Filename_Is_Title [Rule => {'eq': [{'var': "
     & "'filename.stem'}, {'var': 'frontmatter.title'}]}, "
     & "  Message => 'filename.stem: must equal frontmatter.title']; "
     & "Check Updated_After [Rule => {'lte': [{'var': 'created_epoch'}, "
     & "{'var': 'updated_epoch'}]}, "
     & "  Message => 'frontmatter.updated: must not precede "
     & "frontmatter.created']; "
     & "Check Created_Is_Updated [On => Create, "
     & "  Rule => {'eq': [{'var': 'created_epoch'}, {'var': "
     & "'updated_epoch'}]}, "
     & "  Message => 'frontmatter.created: must equal frontmatter.updated "
     & "on creation']; "
     & "Check Links_Listed [When => {'!': {'!': {'var': "
     & "'body.sections.References'}}}, "
     & "  For_Each => 'body.blocks', "
     & "  Where => {'and': [{'!=': [{'var': 'section'}, '']}, "
     & "  {'!=': [{'var': 'section'}, 'References']}]}, "
     & "  Rule => {'all': [{'var': 'links'}, "
     & "  {'in': [{'var': ''}, "
     & "  {'var': 'note.body.sections.References.links'}]}]}, "
     & "  Message => 'a link used here is missing from References']; "
     & "Lint No_Hard_Wrap [For_Each => 'body.blocks', "
     & "  Where => {'==': [{'var': 'kind'}, 'paragraph']}, "
     & "  Rule => {'==': [{'var': 'lines'}, 1]}, "
     & "  Message => 'a paragraph is wrapped by hand', "
     & "  Severity => Warn]; "
     & "Lint Title_Without_Id [Rule => {'!': {'starts_with': [{'var': "
     & "'frontmatter.title'}, "
     & "  {'var': 'frontmatter.note_id'}]}}, "
     & "  Severity => Warn]; "
     & "Lint No_Hedges [When => {'==': [{'var': "
     & "'body.sections.Status.text'}, 'Ready']}, "
     & "  For_Each => 'body.blocks', "
     & "  Rule => {'!': {'or': [{'in': ['TBD', {'var': 'text'}]}, "
     & "  {'in': ['leaning toward', {'var': 'text'}]}, "
     & "  {'in': ['something like', {'var': 'text'}]}]}}, "
     & "  Message => 'a Ready design states decisions, not hedges', "
     & "  Severity => Warn]; "
     & "Lint No_Transcript [For_Each => 'body.blocks', "
     & "  Rule => {'!': {'or': [{'in': ['the user pointed out', {'var': "
     & "'text'}]}, "
     & "  {'in': ['corrected during discussion', {'var': 'text'}]}]}}, "
     & "  Message => 'write what is true now, not how the discussion "
     & "found it', "
     & "  Severity => Warn]; ";

   Old_Views : constant array (Positive range <>) of Unbounded_String :=
     [+("View Designs_Discussing [ "
         & "  Where => {'and': [{'glob': ['designs/*', {'var': 'path'}]}, "
         & "  {'regexp': ['## Status\nDiscussing', {'var': 'content'}]}]}, "
         & "  Fields => ['frontmatter.title', 'frontmatter.note_id', "
         & "'frontmatter.project']]; "),
      +("View Empty_Summary [ "
         & "  Where => {'and': [{'==': [{'var': 'frontmatter.schema'}, "
         & "'vault-note/v1']}, "
         & "  {'!': {'>': [{'var': 'body.sections.Summary.words'}, 0]}}]}, "
         & "  Fields => ['frontmatter.title', 'path']]; "),
      +("View Links_Not_Listed [ "
         & "  Where => {'and': [{'glob': ['designs/*', {'var': 'path'}]}, "
         & "  {'!': {'!': {'var': 'body.sections.References'}}}, "
         & "  {'!': {'all': [{'var': 'body.blocks'}, "
         & "  {'or': [{'==': [{'var': 'section'}, '']}, "
         & "  {'==': [{'var': 'section'}, 'References']}, "
         & "  {'all': [{'var': 'links'}, "
         & "  {'in': [{'var': ''}, "
         & "  {'var': 'body.sections.References.links'}]}]}]}]}}]}, "
         & "  Fields => ['frontmatter.title', 'path']]; "),
      +("View Ready_With_Hedges [ "
         & "  Where => {'and': [{'glob': ['designs/*', {'var': 'path'}]}, "
         & "  {'==': [{'var': 'body.sections.Status.text'}, 'Ready']}, "
         & "  {'!': {'all': [{'var': 'body.blocks'}, "
         & "  {'!': {'or': [{'in': ['TBD', {'var': 'text'}]}, "
         & "  {'in': ['leaning toward', {'var': 'text'}]}, "
         & "  {'in': ['something like', {'var': 'text'}]}]}}]}}]}, "
         & "  Fields => ['frontmatter.title', 'path']]; "),
      +("View Ready_With_Open_Questions [ "
         & "  Where => {'and': [{'glob': ['designs/*', {'var': 'path'}]}, "
         & "  {'regexp': ['## Status\nReady', {'var': 'content'}]}, "
         & "  {'regexp': ['## Open Questions\n- ', {'var': 'content'}]}]}, "
         & "  Fields => ['frontmatter.title', 'frontmatter.note_id', "
         & "'frontmatter.project']]; "),
      +("View Ready_Without_Task [ "
         & "  Where => {'and': [{'glob': ['designs/*', {'var': 'path'}]}, "
         & "  {'regexp': ['## Status\nReady', {'var': 'content'}]}, "
         & "  {'!': [{'regexp': ['\n> -? ?Compiled task:', {'var': "
         & "'content'}]}]}]}, "
         & "  Fields => ['frontmatter.title', 'frontmatter.note_id', "
         & "'frontmatter.project']]; "),
      +("View Recently_Updated [ "
         & "  Where => {'glob': ['*', {'var': 'path'}]}, "
         & "  Fields => ['frontmatter.title', 'frontmatter.updated'], "
         & "  Sort => 'frontmatter.updated', Order => Descending, Limit => "
         & "10]; "),
      +("View Tasks_In_Review [ "
         & "  Where => {'and': [{'glob': ['tasks/*', {'var': 'path'}]}, "
         & "  {'==': [{'var': 'frontmatter.status'}, 'REVIEW']}]}, "
         & "  Fields => ['frontmatter.title', 'frontmatter.task_id', "
         & "'frontmatter.status']]; "),
      +("View Tasks_Open [ "
         & "  Where => {'and': [{'glob': ['tasks/*', {'var': 'path'}]}, "
         & "  {'in': [{'var': 'frontmatter.status'}, ['TODO', "
         & "'IN-PROGRESS']]}]}, "
         & "  Fields => ['frontmatter.title', 'frontmatter.task_id', "
         & "'frontmatter.status']]; "),
      +("View Transcript_Wording [ "
         & "  Where => {'and': [{'glob': ['designs/*', {'var': 'path'}]}, "
         & "  {'!': {'all': [{'var': 'body.blocks'}, "
         & "  {'!': {'or': [{'in': ['the user pointed out', {'var': "
         & "'text'}]}, "
         & "  {'in': ['corrected during discussion', {'var': "
         & "'text'}]}]}}]}}]}, "
         & "  Fields => ['frontmatter.title', 'path']]; "),
      +("View Wrapped_Paragraphs [ "
         & "  Where => {'and': ["
         & "  {'!': {'!': {'var': 'frontmatter.schema'}}}, "
         & "  {'!': {'all': [{'var': 'body.blocks'}, "
         & "  {'or': [{'!=': [{'var': 'kind'}, 'paragraph']}, "
         & "  {'==': [{'var': 'lines'}, 1]}]}]}}]}, "
         & "  Fields => ['frontmatter.title', 'path']]; ")];

   function Quoted (Text : String) return String is
     ([for C of Text => (if C = ''' then '"' else C)]);

   ---------------------------------------------------------------------------
   --  The notes
   ---------------------------------------------------------------------------

   type Note is record
      Path, Text : Unbounded_String;
   end record;

   package Note_Vectors is new Ada.Containers.Vectors (Positive, Note);

   Early : constant String := "2026-10-06T10:00:00+02:00";
   Late  : constant String := "2026-10-07T10:00:00+02:00";

   --  The frontmatter of a note; Extra is whole lines.
   function Head
     (Kind, Title, Extra : String; Created, Updated : String := Early)
      return String
   is
     ("---" & LF & "schema: " & Kind & LF & "title: """ & Title & """" & LF
      & Extra & "created: """ & Created & """" & LF & "updated: """ & Updated
      & """" & LF & "tags: [ada]" & LF & "---" & LF & "# " & Title & LF
      & LF);

   function Plain
     (Title, Text : String; Created, Updated : String := Early)
      return String
   is
     (Head ("vault-note/v1", Title, "note_id: ""sb-081""" & LF, Created,
            Updated)
      & Text & LF);

   function Task_Of
     (Title, Status, Lead : String; Created, Updated : String := Early)
      return String
   is
     (Head ("vault-task-note/v1", Title,
            "project: ""sb""" & LF & "task_id: ""sb-001""" & LF
            & (if Status = "" then "" else "status: " & Status & LF),
            Created, Updated)
      & Lead & LF & LF & "## Checklist" & LF & LF & "- [ ] first" & LF);

   --  Above stands between the title and the first section.
   function Design
     (Title, Status, Problem : String;
      Listed, Above, Questions : String := "";
      Created, Updated : String := Early) return String
   is
     (Head ("vault-design-note/v1", Title,
            "project: ""sb""" & LF & "note_id: ""sb-002""" & LF, Created,
            Updated)
      & (if Above = "" then "" else Above & LF & LF)
      & "## Status" & LF & Status & LF & LF
      & "## Problem" & LF & Problem & LF & LF
      & "## Approach" & LF & "An approach." & LF & LF
      & "## Constraints" & LF & "- one" & LF
      & (if Questions = "" then ""
         else LF & "## Open Questions" & LF & Questions & LF)
      & (if Listed = "" then ""
         else LF & "## References" & LF & Listed & LF));

   function Notes return Note_Vectors.Vector is
      Result : Note_Vectors.Vector;

      procedure Add (Path, Text : String) is
      begin
         Result.Append (Note'(+Path, +Text));
      end Add;

      Useful  : constant String := "## Summary" & LF & "Useful.";
      Wrapped : constant String := "Wrapped" & LF & "by hand.";
   begin
      --  Plain notes.
      Add ("notes/Kept.md", Plain ("Kept", Useful));
      Add ("Root.md", Plain ("Root", Useful));
      Add ("notes/Other name.md", Plain ("Kept", Useful));
      Add ("notes/Later.md", Plain ("Later", Useful, Early, Late));
      Add ("notes/Back.md", Plain ("Back", Useful, Late, Early));
      Add ("notes/Odd1.md", Plain ("Odd1", Useful, "yesterday"));
      Add ("notes/Odd2.md", Plain ("Odd2", Useful, Early, "today"));
      Add ("notes/Odd3.md", Plain ("Odd3", Useful, "a", "b"));
      Add ("notes/Empty.md", Plain ("Empty", "## Summary" & LF));
      Add ("notes/None.md", Plain ("None", "## Details" & LF & "Text."));
      Add ("notes/Long.md",
           Plain ("Long",
                  "## Summary" & LF & Wrapped & LF & LF & "Fine." & LF & LF
                  & "Again" & LF & "wrapped."));
      Add ("notes/Code.md",
           Plain ("Code",
                  Useful & LF & LF & "```" & LF & "a" & LF & "b" & LF
                  & "```" & LF & LF & "- one" & LF & "  two"));
      Add ("notes/Bare.md", "# Bare" & LF & LF & Wrapped & LF);
      Add ("notes/No schema.md",
           "---" & LF & "title: ""No schema""" & LF & "---" & LF
           & "# No schema" & LF & LF & Wrapped & LF);

      --  Task notes.
      Add ("tasks/p/To do.md", Task_Of ("To do", "TODO", "Lead."));
      Add ("tasks/p/Going.md",
           Task_Of ("Going", "IN-PROGRESS", Wrapped, Early, Late));
      Add ("tasks/Review.md", Task_Of ("Review", "REVIEW", "Lead."));
      Add ("tasks/p/Done.md", Task_Of ("Done", "DONE", "Lead."));
      Add ("tasks/p/No status.md", Task_Of ("No status", "", "Lead."));
      Add ("tasks/p/sb-001 Named.md",
           Task_Of ("sb-001 Named", "TODO", "Lead."));
      Add ("tasks/p/Renamed.md", Task_Of ("Not this", "TODO", "Lead."));
      Add ("tasks/p/Back.md", Task_Of ("Back", "TODO", "Lead.", Late, Early));
      Add ("notes/To do.md", Task_Of ("To do", "TODO", "Lead."));
      Add ("notes/Review.md", Task_Of ("Review", "REVIEW", "Lead."));
      Add ("tasks.md", Task_Of ("tasks", "TODO", "Lead."));

      --  Design notes.
      Add ("designs/p/Ready.md", Design ("Ready", "Ready", "Decided."));
      Add ("designs/p/Talk.md", Design ("Talk", "Discussing", "It is TBD."));
      Add ("designs/p/Hedge.md",
           Design ("Hedge", "Ready",
                   "It is TBD." & LF & LF & "We are leaning toward" & LF
                   & "this." & LF & LF & "- something like it"));
      Add ("designs/p/Told.md",
           Design ("Told", "Reference",
                   "As the user pointed out, no." & LF & LF
                   & "> corrected during discussion"));
      Add ("designs/p/Compiled.md",
           Design ("Compiled", "Ready", "See [[Listed]].", "- [[Listed]]",
                   "> Compiled task: [[Built]]"));
      Add ("designs/p/Asking.md",
           Design ("Asking", "Ready", "Decided.",
                   Questions => "- Which way?"));
      Add ("designs/Unlisted.md",
           Design ("Unlisted", "Ready",
                   "See [[One]] and [[Listed]]." & LF & LF & "And [[Two]].",
                   "- [[Listed]]"));
      Add ("designs/p/No references.md",
           Design ("No references", "Ready", "See [[One]]."));
      Add ("designs/p/sb-002 Named.md",
           Design ("sb-002 Named", "Discussing", "Text."));
      Add ("designs/p/Renamed.md", Design ("Not this", "Ready", "Text."));
      Add ("designs/p/Moved.md",
           Design ("Moved", "Ready", "Text.", Created => Early,
                   Updated => Late));
      Add ("designs/p/Back.md",
           Design ("Back", "Ready", "Text.", Created => Late,
                   Updated => Early));
      Add ("notes/Hedge.md",
           Design ("Hedge", "Ready",
                   "It is TBD, as the user pointed out. See [[One]].",
                   "- [[Listed]]", Questions => "- Which way?"));
      Add ("notes/Talk.md", Design ("Talk", "Discussing", "Text."));
      return Result;
   end Notes;

   ---------------------------------------------------------------------------
   --  Schemas
   ---------------------------------------------------------------------------

   function Read_File (Path : String) return String is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Assert (Ada.Directories.Exists (Path), Path & " exists");
      Ada.Streams.Stream_IO.Open (File, Ada.Streams.Stream_IO.In_File, Path);
      declare
         Text : String (1 .. Natural (Ada.Streams.Stream_IO.Size (File)));
      begin
         String'Read (Ada.Streams.Stream_IO.Stream (File), Text);
         Ada.Streams.Stream_IO.Close (File);
         return Text;
      end;
   end Read_File;

   function Document (Source, File : String) return JSON.Value is
      Result : constant Schema_Language.Read_Results.Result :=
        Schema_Language.Read (Source, File);
   begin
      if not Schema_Language.Read_Results.Is_Success (Result) then
         Assert
           (False,
            Source_Errors.Image
              (Schema_Language.Read_Results.Error (Result)));
      end if;
      return
        Schema_Language.To_JSON (Schema_Language.Read_Results.Value (Result));
   end Document;

   function Name_Of (Rule_Entry : JSON.Value) return String is
     (JSON.As_String (JSON.Member_Value (Rule_Entry, "name")));

   --  The rules of Doc under Key that are written in the file, so without
   --  the checks a Field gives.
   function Written (Doc : JSON.Value; Key : String) return Value_Lists.Vector
   is
      Result : Value_Lists.Vector;
   begin
      if not JSON.Has_Member (Doc, Key) then
         return Result;
      end if;
      declare
         Rules : constant JSON.Value := JSON.Member_Value (Doc, Key);
      begin
         for I in 1 .. JSON.Length (Rules) loop
            if Ada.Strings.Fixed.Index
                 (Name_Of (JSON.Element (Rules, I)), "from field ") /= 1
            then
               Result.Append (JSON.Element (Rules, I));
            end if;
         end loop;
      end;
      return Result;
   end Written;

   --  Doc with Rules alone under Key, which is a schema still.
   function With_Rules
     (Doc : JSON.Value; Key : String; Rules : Value_Lists.Vector)
      return JSON.Value
   is
      Members : Member_Lists.Vector;
   begin
      for I in 1 .. JSON.Length (Doc) loop
         if JSON.Member_Key (Doc, I) /= Key then
            Add (Members, JSON.Member_Key (Doc, I), JSON.Member_At (Doc, I));
         end if;
      end loop;
      Add (Members, Key, To_Array (Rules));
      return Result : constant JSON.Value := To_Object (Members) do
         Assert
           (Note_Schema.Check_Results.Is_Success
              (Note_Schema.Validate_Schema
                 (Result, JSON.As_String (JSON.Member_Value (Doc, "id")),
                  Note_Operators.Operators)),
            "a schema with some rules only");
      end return;
   end With_Rules;

   function One (Item : JSON.Value) return Value_Lists.Vector is
     ([Item]);

   --  What a write of Item is refused for, or nothing.
   function Refusal
     (Schema : JSON.Value; Item : Note; Mode : Note_Model.Mode) return String
   is
      Result : constant Note_Schema.Check_Result :=
        Note_Check.Validate_Note
          (Schema, To_String (Item.Text), To_String (Item.Path),
           (Mode => Mode, others => <>));
   begin
      return
        (if Note_Schema.Check_Results.Is_Success (Result) then ""
         else To_String (Note_Schema.Check_Results.Error (Result)));
   end Refusal;

   --  The findings of the only lint of Schema, one to a line. A lint
   --  without a message prints its rule, which differs between the forms, so
   --  each of its findings is a dash.
   function Findings
     (Schema : JSON.Value; Item : Note; Has_Message : Boolean) return String
   is
      Result : Unbounded_String;
   begin
      for Finding of Note_Check.Lint_Note
        (Schema, To_String (Item.Text), To_String (Item.Path))
      loop
         Append
           (Result,
            (if Has_Message then Finding.Message else +"-") & LF);
      end loop;
      return To_String (Result);
   end Findings;

   procedure Compare_Schema (Kind, Old_Rules : String) is
      Path     : constant String :=
        Shipped_Root & "/schema/" & Kind & "/v1.synapse";
      New_Doc  : constant JSON.Value := Document (Read_File (Path), Path);
      Old_Doc  : constant JSON.Value :=
        Document
          ("Schema Old [Version => 1] {" & LF & Quoted (Old_Rules) & "}",
           "old " & Kind);
      All_Notes : constant Note_Vectors.Vector := Notes;

      --  The old rule of the name of Rule_Entry.
      function Old_Of (Key : String; Rule_Entry : JSON.Value)
        return JSON.Value is
      begin
         for Old of Written (Old_Doc, Key) loop
            if Name_Of (Old) = Name_Of (Rule_Entry) then
               return Old;
            end if;
         end loop;
         Assert
           (False,
            Kind & " has no old form of " & Name_Of (Rule_Entry)
            & " in this test");
         return JSON.Null_Value;
      end Old_Of;

      procedure Same (What, Old, Now : String) is
      begin
         Assert
           (Old = Now, What & ": was '" & Old & "', is '" & Now & "'");
      end Same;

      procedure Compare_Check (Rule_Entry : JSON.Value) is
         Name    : constant String := Name_Of (Rule_Entry);
         Old     : constant JSON.Value :=
           With_Rules (New_Doc, "checks", One (Old_Of ("checks", Rule_Entry)));
         Now     : constant JSON.Value :=
           With_Rules (New_Doc, "checks", One (Rule_Entry));
         No_Rule : constant JSON.Value :=
           With_Rules (New_Doc, "checks", Value_Lists.Empty_Vector);
         Broken  : Natural := 0;
         Kept    : Natural := 0;
      begin
         for Item of All_Notes loop
            for Mode in Note_Model.Create .. Note_Model.Update loop
               declare
                  What : constant String :=
                    Kind & " " & Name & " on " & To_String (Item.Path) & ", "
                    & Mode'Image;
                  Was  : constant String := Refusal (Old, Item, Mode);
                  Is_Now : constant String := Refusal (Now, Item, Mode);
               begin
                  if Name = "Links_Listed" then
                     --  Its message names the links now.
                     Assert ((Was = "") = (Is_Now = ""),
                             What & ": was '" & Was & "', is '" & Is_Now
                             & "'");
                  else
                     Same (What, Was, Is_Now);
                  end if;
                  if Refusal (No_Rule, Item, Mode) = "" then
                     if Is_Now = "" then
                        Kept := Kept + 1;
                     else
                        Broken := Broken + 1;
                     end if;
                  end if;
               end;
            end loop;
         end loop;
         Assert (Broken > 0, Kind & " " & Name & " is broken by a note");
         Assert (Kept > 0, Kind & " " & Name & " is kept by a note");
      end Compare_Check;

      procedure Compare_Lint (Rule_Entry : JSON.Value) is
         Name        : constant String := Name_Of (Rule_Entry);
         Has_Message : constant Boolean :=
           JSON.Has_Member (Rule_Entry, "message");
         Old         : constant JSON.Value :=
           With_Rules (New_Doc, "lints", One (Old_Of ("lints", Rule_Entry)));
         Now         : constant JSON.Value :=
           With_Rules (New_Doc, "lints", One (Rule_Entry));
         Broken      : Natural := 0;
         Kept        : Natural := 0;
      begin
         for Item of All_Notes loop
            declare
               Is_Now : constant String := Findings (Now, Item, Has_Message);
            begin
               Same
                 (Kind & " " & Name & " on " & To_String (Item.Path),
                  Findings (Old, Item, Has_Message), Is_Now);
               if Is_Now = "" then
                  Kept := Kept + 1;
               else
                  Broken := Broken + 1;
               end if;
            end;
         end loop;
         Assert (Broken > 0, Kind & " " & Name & " is broken by a note");
         Assert (Kept > 0, Kind & " " & Name & " is kept by a note");
      end Compare_Lint;

      New_Checks : constant Value_Lists.Vector := Written (New_Doc, "checks");
      Old_Checks : constant Value_Lists.Vector := Written (Old_Doc, "checks");
      New_Lints  : constant Value_Lists.Vector := Written (New_Doc, "lints");
   begin
      Assert (Natural (All_Notes.Length) >= 20, "enough notes");
      Assert
        (Natural (New_Checks.Length) = Natural (Old_Checks.Length)
         and then Natural (New_Lints.Length)
                  = Natural (Written (Old_Doc, "lints").Length),
         Kind & " has as many rules as before");
      for Rule_Entry of New_Checks loop
         Compare_Check (Rule_Entry);
      end loop;
      for Rule_Entry of New_Lints loop
         Compare_Lint (Rule_Entry);
      end loop;

      --  All checks together, in their order.
      declare
         Old : constant JSON.Value :=
           With_Rules (New_Doc, "checks", Old_Checks);
         Now : constant JSON.Value :=
           With_Rules (New_Doc, "checks", New_Checks);
      begin
         for Item of All_Notes loop
            for Mode in Note_Model.Create .. Note_Model.Update loop
               Assert
                 ((Refusal (Old, Item, Mode) = "")
                  = (Refusal (Now, Item, Mode) = ""),
                  Kind & " on " & To_String (Item.Path) & ", " & Mode'Image
                  & ": was '" & Refusal (Old, Item, Mode) & "', is '"
                  & Refusal (Now, Item, Mode) & "'");
            end loop;
         end loop;
      end;
   end Compare_Schema;

   procedure The_Plain_Note_Is_As_Before (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Compare_Schema ("vault-note", Old_Note);
   end The_Plain_Note_Is_As_Before;

   procedure The_Task_Note_Is_As_Before (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Compare_Schema ("vault-task-note", Old_Task);
   end The_Task_Note_Is_As_Before;

   procedure The_Design_Note_Is_As_Before (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Compare_Schema ("vault-design-note", Old_Design);
   end The_Design_Note_Is_As_Before;

   --  Every schema folder has its comparison above.
   procedure Every_Schema_Is_Compared (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Ada.Directories;
      Search : Search_Type;
      Found  : Directory_Entry_Type;
   begin
      Start_Search
        (Search, Shipped_Root & "/schema", "",
         [Directory => True, others => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Found);
         Assert
           (Simple_Name (Found) in "." | ".." | "vault-note"
              | "vault-task-note" | "vault-design-note",
            Simple_Name (Found) & " is compared with its old form");
      end loop;
      End_Search (Search);
   end Every_Schema_Is_Compared;

   ---------------------------------------------------------------------------
   --  Views
   ---------------------------------------------------------------------------

   function View_Of (Source, File : String) return Vault_Views.View is
      Result : constant Vault_Views.Read_Results.Result :=
        Vault_Views.Read (Source, File);
   begin
      if not Vault_Views.Read_Results.Is_Success (Result) then
         Assert
           (False,
            Source_Errors.Image (Vault_Views.Read_Results.Error (Result)));
      end if;
      Assert
        (Vault_Views.Read_Results.Value (Result).Kind
         = Vault_Views.View_Definition,
         File & " is a view");
      return Vault_Views.Read_Results.Value (Result).The_View;
   end View_Of;

   procedure The_Views_Are_As_Before (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Ada.Directories;
      Store     : Synapse.Adapters.Fake_Store.Fake_Store;
      Search    : Search_Type;
      Found     : Directory_Entry_Type;
      Compared  : Natural := 0;

      --  The rows of Item, with no limit so that every match is there.
      function Rows (Item : Vault_Views.View) return String is
         Whole  : Vault_Views.View := Item;
         Result : Unbounded_String;
      begin
         Whole.Limit := 0;
         for Row of Vault_Views.Run (Store, Whole).Rows loop
            Append (Result, Row.Path & LF);
         end loop;
         return To_String (Result);
      end Rows;

      function Old_Of (Id : String) return Vault_Views.View is
      begin
         for Source of Old_Views loop
            declare
               Item : constant Vault_Views.View :=
                 View_Of (Quoted (To_String (Source)), "old view");
            begin
               if To_String (Item.Id) = Id then
                  return Item;
               end if;
            end;
         end loop;
         Assert (False, "there is no old form of " & Id & " in this test");
         return (others => <>);
      end Old_Of;

      All_Notes : constant Note_Vectors.Vector := Notes;
   begin
      for Item of All_Notes loop
         Store.Nodes.Insert (To_String (Item.Path), To_String (Item.Text));
      end loop;
      Start_Search
        (Search, Shipped_Root & "/views", "*.synapse",
         [Ordinary_File => True, others => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Found);
         declare
            Now : constant Vault_Views.View :=
              View_Of (Read_File (Full_Name (Found)), Simple_Name (Found));
            Id  : constant String := To_String (Now.Id);
            Was : constant String := Rows (Old_Of (Id));
         begin
            Assert
              (Rows (Now) = Was,
               Id & ": was" & LF & Was & "is" & LF & Rows (Now));
            Assert (Was /= "", Id & " finds a note");
            Assert
              (Id = "Recently_Updated"
               or else Ada.Strings.Fixed.Count (Was, [1 => LF])
                       < Natural (All_Notes.Length),
               Id & " leaves out a note");
            Compared := Compared + 1;
         end;
      end loop;
      End_Search (Search);
      Assert (Compared = Old_Views'Length, "every old view is still there");
   end The_Views_Are_As_Before;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Patterns.Shipped");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Plain_Note_Is_As_Before'Access,
         "The plain note is as before");
      Register_Routine
        (T, The_Task_Note_Is_As_Before'Access, "The task note is as before");
      Register_Routine
        (T, The_Design_Note_Is_As_Before'Access,
         "The design note is as before");
      Register_Routine
        (T, Every_Schema_Is_Compared'Access, "Every schema is compared");
      Register_Routine
        (T, The_Views_Are_As_Before'Access, "The views are as before");
   end Register_Tests;

end Synapse.Core.Patterns.Shipped_Tests;
