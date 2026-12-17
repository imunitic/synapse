with Ada.Directories;
with Ada.IO_Exceptions;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Text_Lists;

package body Synapse.Pipeline.Registry_Contract is

   use AUnit.Assertions;
   use type Registry_Store.Create_Result;
   use type Registry_Store.Hold_Result;
   use type Registry_Store.Holder;

   LF : constant Character := Character'Val (10);

   function Text_Of (Item : Registry_Store.Maybe_Content) return String is
     (if Item.Found
      then Ada.Strings.Unbounded.To_String (Item.Value)
      else "<none>");

   function Has_Id
     (S : Registry_Store.Store'Class; Id : String) return Boolean is
   begin
      for Held of S.Ids loop
         if Ada.Strings.Unbounded.To_String (Held) = Id then
            return True;
         end if;
      end loop;
      return False;
   end Has_Id;

   --  The whole of the file at Path.
   function File_Text (Path : String) return String is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Ada.Streams.Stream_IO.Open
        (File, Ada.Streams.Stream_IO.In_File, Path);
      declare
         Text : String (1 .. Natural (Ada.Streams.Stream_IO.Size (File)));
      begin
         String'Read (Ada.Streams.Stream_IO.Stream (File), Text);
         Ada.Streams.Stream_IO.Close (File);
         return Text;
      end;
   end File_Text;

   --  Whether the store turns the path of a definition away.
   function Refuses
     (S : in out Registry_Store.Store'Class; Id, Path : String) return Boolean
   is (not S.Write_Definition (Id, Path, "x"));

   procedure Check
     (S      : in out Registry_Store.Store'Class;
      Prefix : String)
   is
      A : constant String := Prefix & "-a";
      B : constant String := Prefix & "-b";
   begin
      Assert (S.Create (A) = Registry_Store.Created, "a new id is created");
      Assert
        (S.Create (A) = Registry_Store.Already_Exists,
         "a taken id is reported as taken");
      Assert (Has_Id (S, A), "the execution is listed");
      Assert (not Has_Id (S, B), "an execution not made is not listed");

      Assert
        (not S.Read_Summary (A).Found and then not S.Last_Write (A).Found,
         "a fresh execution has no summary");
      Assert (not S.Read_Events (A).Found, "and no events");
      Assert (S.Transcript_Names (A).Is_Empty, "and no transcripts");
      Assert (S.Patch_Names (A).Is_Empty, "and no patches");

      Assert (S.Replace_Summary (A, "one"), "a summary is written");
      Assert (Text_Of (S.Read_Summary (A)) = "one", "and read back");
      Assert (S.Last_Write (A).Found, "its write time is known");
      Assert (S.Replace_Summary (A, "two"), "a summary is replaced");
      Assert
        (Text_Of (S.Read_Summary (A)) = "two",
         "the new summary is all there is: " & Text_Of (S.Read_Summary (A)));

      Assert (S.Append_Event (A, "e1"), "an event is appended");
      Assert (S.Append_Event (A, "e2"), "and another");
      Assert
        (Text_Of (S.Read_Events (A)) = "e1" & LF & "e2" & LF,
         "the events are in order, each ended by a line break");

      Assert
        (S.Write_Transcript (A, "Review-1.jsonl", "r1"),
         "a transcript is written");
      Assert (S.Write_Transcript (A, "Develop-1.jsonl", "d1"), "and another");
      Assert
        (S.Write_Transcript (A, "Review-1.jsonl", "r1 again"),
         "a transcript of the same name is replaced");
      declare
         Names : constant Synapse.Core.Text_Lists.Vector :=
           S.Transcript_Names (A);
      begin
         Assert
           (Natural (Names.Length) = 2
            and then Ada.Strings.Unbounded.To_String (Names.First_Element) =
                     "Develop-1.jsonl"
            and then Ada.Strings.Unbounded.To_String (Names.Last_Element) =
                     "Review-1.jsonl",
            "the transcripts are listed in alphabetical order");
      end;
      Assert
        (S.Append_Transcript (A, "Develop-1.jsonl", " d2" & LF),
         "a transcript is appended to");
      Assert
        (S.Append_Transcript (A, "Review-1.jsonl", ""),
         "and appending nothing works");
      Assert
        (not S.Append_Transcript (A, "../x.jsonl", "x")
         and then not S.Append_Transcript (A, ".hidden", "x"),
         "a transcript name that could leave the directory is refused");
      declare
         Path : constant String := S.Transcript_Path (A, "Develop-1.jsonl");

         --  Whether Path names a file; see the output's path below.
         function Is_File return Boolean is
         begin
            return Ada.Directories.Exists (Path);
         exception
            when Ada.IO_Exceptions.Name_Error =>
               return False;
         end Is_File;
      begin
         --  A store that keeps its transcripts in files: the file holds what
         --  was written, then what was appended.
         if Is_File then
            Assert
              (File_Text (Path) = "d1 d2" & LF,
               "the appended text follows what was written: "
               & File_Text (Path));
         end if;
      end;
      Assert
        (S.Append_Transcript (A, "Plan-1.jsonl", "p1")
         and then Natural (S.Transcript_Names (A).Length) = 3,
         "appending to a transcript that is not there makes it");

      Assert
        (not S.Read_Description (A).Found,
         "a fresh execution has no description");
      Assert (S.Write_Description (A, "d1"), "a description is written");
      Assert (S.Write_Description (A, "d2"), "a description is replaced");
      Assert
        (Text_Of (S.Read_Description (A)) = "d2",
         "the new description is all there is: "
         & Text_Of (S.Read_Description (A)));

      Assert
        (not S.Read_Definition (A, "synapse-pipeline/P.synapse").Found,
         "a fresh execution has no definitions");
      Assert
        (S.Write_Definition (A, "synapse-pipeline/P.synapse", "p1"),
         "a definition is written");
      Assert
        (S.Write_Definition (A, "synapse-pipeline/skills/s/SKILL.md", "k"),
         "one in a directory of its own is written");
      Assert
        (S.Write_Definition (A, "synapse-pipeline/P.synapse", "p2"),
         "a definition is replaced");
      Assert
        (Text_Of (S.Read_Definition (A, "synapse-pipeline/P.synapse")) = "p2"
         and then Text_Of
                    (S.Read_Definition
                       (A, "synapse-pipeline/skills/s/SKILL.md")) = "k",
         "each definition is read back by its path");
      Assert
        (not S.Read_Definition (A, "synapse-pipeline/Q.synapse").Found,
         "and one that was not written is not there");
      Assert
        (not S.Read_Patch (A, "1-Step-1.patch").Found,
         "a fresh execution has no patch");
      Assert
        (S.Write_Patch (A, "1-Step-1.patch", "p1"), "a patch is written");
      Assert
        (S.Write_Patch (A, "2-Step-1.patch", "q"),
         "one of another visit is written");
      Assert
        (S.Write_Patch (A, "1-Step-1.patch", "p2"), "a patch is replaced");
      Assert
        (Text_Of (S.Read_Patch (A, "1-Step-1.patch")) = "p2"
         and then Text_Of (S.Read_Patch (A, "2-Step-1.patch")) = "q",
         "each patch is read back by its name");
      Assert
        (Natural (S.Patch_Names (A).Length) = 2
         and then Ada.Strings.Unbounded.To_String
                    (S.Patch_Names (A).First_Element) = "1-Step-1.patch",
         "the names of the patches are listed in order");
      for Name of S.Transcript_Names (A) loop
         Assert
           (Ada.Strings.Unbounded.Index (Name, ".patch") = 0,
            "and a patch is not a transcript");
      end loop;
      Assert
        (not S.Write_Patch (A, "../x", "x")
         and then not S.Write_Patch (A, "a/b", "x")
         and then not S.Write_Patch (A, ".hidden", "x")
         and then not S.Read_Patch (A, "../execution.json").Found,
         "a patch name that could leave the directory is refused");
      Assert
        (not S.Read_Output (A, "1-Step-1.json").Found,
         "a fresh execution has no output");
      Assert
        (S.Write_Output (A, "1-Step-1.json", "o1"), "an output is written");
      Assert
        (Text_Of (S.Read_Output (A, "1-Step-1.json")) = "o1",
         "and read back whole");
      Assert
        (S.Write_Output (A, "1-Step-1.json", "o2"), "an output is replaced");
      Assert
        (Text_Of (S.Read_Output (A, "1-Step-1.json")) = "o2",
         "the new output is all there is: "
         & Text_Of (S.Read_Output (A, "1-Step-1.json")));
      Assert
        (not S.Write_Output (A, "../x.json", "x")
         and then not S.Write_Output (A, "a/b.json", "x")
         and then not S.Read_Output (A, "../execution.json").Found,
         "an output name that could leave the directory is refused");
      Assert
        (S.Write_Output (A, "1-Build-1-child-input.json", "{""x"": 1}"),
         "a child's input is written as an output");
      declare
         Path : constant String :=
           S.Output_Path (A, "1-Build-1-child-input.json");

         --  Whether Path names a file. A store that keeps its outputs in
         --  memory gives a path such as "memory:x-a/...", which Windows
         --  refuses as a file name rather than reporting it absent.
         function Is_File return Boolean is
         begin
            return Ada.Directories.Exists (Path);
         exception
            when Ada.IO_Exceptions.Name_Error =>
               return False;
         end Is_File;
      begin
         Assert
           (Path'Length > 27
            and then Ada.Strings.Fixed.Tail (Path, 27)
                     = "/1-Build-1-child-input.json"
            and then Path /= S.Output_Path (A, "1-Step-1.json")
            and then Path /= S.Output_Path (B, "1-Build-1-child-input.json"),
            "an output has a path of its own: " & Path);
         --  A store that keeps its outputs in files: the file at the path
         --  holds what was written.
         if Is_File then
            Assert
              (File_Text (Path) = "{""x"": 1}",
               "the file at the output's path holds it: " & File_Text (Path));
         end if;
      end;
      Assert
        (Refuses (S, A, "../x") and then Refuses (S, A, "/x")
         and then Refuses (S, A, "a//b") and then Refuses (S, A, ".hidden")
         and then Refuses (S, A, "a/../b") and then Refuses (S, A, "a\b")
         and then Refuses (S, A, "c:x") and then Refuses (S, A, "")
         and then Refuses (S, A, "a/"),
         "a path that could leave the directory is refused");
      Assert
        (not S.Read_Definition (A, "../execution.json").Found,
         "and cannot be read either");

      --  A name is written, read back and replaced.
      Assert (not S.Read_Name (A).Found, "a fresh execution has no name");
      Assert (S.Replace_Name (A, "Fix login"), "a name is written");
      Assert
        (Text_Of (S.Read_Name (A)) = "Fix login",
         "and read back: " & Text_Of (S.Read_Name (A)));
      Assert (S.Replace_Name (A, "Second try"), "a name is replaced");
      Assert
        (Text_Of (S.Read_Name (A)) = "Second try",
         "the new name is all there is: " & Text_Of (S.Read_Name (A)));

      --  An empty name removes the name file.
      Assert (S.Replace_Name (A, ""), "an empty name is written");
      Assert (not S.Read_Name (A).Found, "and leaves no name");
      Assert (S.Replace_Name (A, ""), "removing a name that is gone works");
      Assert (S.Replace_Name (A, "Kept"), "a name is written again");

      --  What the run waits for is written, read back and removed.
      Assert
        (not S.Read_Waiting (A).Found, "a fresh execution waits for nothing");
      Assert
        (S.Replace_Waiting (A, "{""question"":""Which?""}"),
         "what the run waits for is written");
      Assert
        (Text_Of (S.Read_Waiting (A)) = "{""question"":""Which?""}",
         "and read back: " & Text_Of (S.Read_Waiting (A)));
      Assert (S.Remove_Waiting (A), "it is removed");
      Assert (not S.Read_Waiting (A).Found, "and is gone");
      Assert
        (S.Remove_Waiting (A), "removing what is already gone works");

      --  The reply is written, replaced whole, read back and removed.
      Assert (not S.Read_Reply (A).Found, "a fresh execution has no reply");
      Assert
        (S.Replace_Reply (A, "{""answer"":""the long first reply""}"),
         "a reply is written");
      Assert
        (Text_Of (S.Read_Reply (A)) = "{""answer"":""the long first reply""}",
         "and read back: " & Text_Of (S.Read_Reply (A)));
      Assert (S.Replace_Reply (A, "{""answer"":""B""}"), "it is replaced");
      Assert
        (Text_Of (S.Read_Reply (A)) = "{""answer"":""B""}",
         "the new reply is all there is: " & Text_Of (S.Read_Reply (A)));
      Assert (S.Remove_Reply (A), "it is removed");
      Assert (not S.Read_Reply (A).Found, "and is gone");
      Assert (S.Remove_Reply (A), "removing a reply that is gone works");
      Assert
        (S.Create_Reply (A, "{""attached"":42}"),
         "a reply is created when there is none");
      Assert
        (not S.Create_Reply (A, "{""answer"":""C""}"),
         "but not over one already there");
      Assert
        (Text_Of (S.Read_Reply (A)) = "{""attached"":42}",
         "which stays: " & Text_Of (S.Read_Reply (A)));
      Assert (S.Remove_Reply (A), "it is removed again");

      --  The request to pause is written, replaced whole, read back and
      --  removed.
      Assert
        (not S.Read_Pause (A).Found,
         "nobody asked a fresh execution to pause");
      Assert
        (S.Replace_Pause (A, "{""paused"":true,""by"":""claude""}"),
         "a request to pause is written");
      Assert
        (Text_Of (S.Read_Pause (A)) = "{""paused"":true,""by"":""claude""}",
         "and read back: " & Text_Of (S.Read_Pause (A)));
      Assert (S.Replace_Pause (A, "{""paused"":false}"), "it is replaced");
      Assert
        (Text_Of (S.Read_Pause (A)) = "{""paused"":false}",
         "the new request is all there is: " & Text_Of (S.Read_Pause (A)));
      Assert
        (not S.Read_Reply (A).Found and then not S.Read_Waiting (A).Found,
         "and it is kept apart from the reply and what the run waits for");
      Assert (S.Remove_Pause (A), "it is removed");
      Assert (not S.Read_Pause (A).Found, "and is gone");
      Assert
        (S.Remove_Pause (A), "removing a request that is gone works");

      Assert
        (not S.Replace_Summary (B, "x") and then not S.Append_Event (B, "x")
         and then not S.Replace_Name (B, "x")
         and then not S.Replace_Waiting (B, "x")
         and then not S.Replace_Reply (B, "x")
         and then not S.Create_Reply (B, "x")
         and then not S.Replace_Pause (B, "x")
         and then not S.Write_Transcript (B, "t", "x")
         and then not S.Append_Transcript (B, "t", "x")
         and then not S.Write_Description (B, "x")
         and then not S.Write_Patch (B, "1-S-1.patch", "x")
         and then not S.Write_Output (B, "1-S-1.json", "x")
         and then not S.Write_Definition (B, "synapse-pipeline/P", "x"),
         "nothing is written for an execution that was not made");
      Assert
        (not S.Read_Summary (B).Found and then not S.Read_Events (B).Found
         and then S.Transcript_Names (B).Is_Empty
         and then S.Patch_Names (B).Is_Empty
         and then not S.Read_Patch (B, "1-S-1.patch").Found
         and then not S.Read_Output (B, "1-S-1.json").Found
         and then not S.Read_Description (B).Found
         and then not S.Read_Name (B).Found
         and then not S.Read_Waiting (B).Found
         and then not S.Read_Reply (B).Found
         and then not S.Read_Pause (B).Found
         and then not S.Read_Definition (B, "synapse-pipeline/P.synapse").Found,
         "and nothing is read for it");

      Assert (S.Remove (A), "an execution is removed");
      Assert (not Has_Id (S, A), "and is no longer listed");
      Assert (not S.Read_Summary (A).Found, "with nothing left to read");
      Assert
        (not S.Read_Description (A).Found
         and then not S.Read_Patch (A, "1-Step-1.patch").Found
         and then not S.Read_Output (A, "1-Step-1.json").Found
         and then S.Patch_Names (A).Is_Empty
         and then not S.Read_Definition (A, "synapse-pipeline/P.synapse").Found,
         "of what it ran and changed as well");
      Assert
        (not S.Read_Name (A).Found, "a removed execution has no name");
      Assert (S.Remove (A), "removing it again is not a failure");
      Assert
        (S.Create (A) = Registry_Store.Created,
         "an id that was removed can be made again");
      Assert (S.Remove (A), "and removed");
   end Check;

   procedure Check_Holding
     (S             : in out Registry_Store.Store'Class;
      Id            : String;
      Other_Holds   : not null access procedure;
      Other_Lets_Go : not null access procedure) is
   begin
      Assert
        (S.Hold (Id) = Registry_Store.Failed
         and then S.Is_Held (Id) = Registry_Store.Unknown,
         "an execution that was not made cannot be held");
      Assert (S.Create (Id) = Registry_Store.Created, "it is made");
      Assert
        (S.Is_Held (Id) = Registry_Store.Unknown,
         "a record without a lock does not say who holds it");

      Other_Holds.all;
      Assert
        (S.Is_Held (Id) = Registry_Store.Yes, "another program holds it");
      Assert (S.Hold (Id) = Registry_Store.Taken, "so this one cannot");
      Assert
        (S.Is_Held (Id) = Registry_Store.Yes, "and the other still does");

      Other_Lets_Go.all;
      Assert
        (S.Is_Held (Id) = Registry_Store.No, "the other has let go of it");
      Assert (S.Hold (Id) = Registry_Store.Held, "so this one can hold it");
      Assert
        (S.Is_Held (Id) = Registry_Store.Yes, "it sees that it is held");
      Assert
        (S.Hold (Id) = Registry_Store.Held, "and holding it twice is fine");

      Assert (S.Remove (Id), "an execution that is held can be removed");
      Assert
        (S.Is_Held (Id) = Registry_Store.Unknown, "and nobody holds it then");
      Assert
        (S.Create (Id) = Registry_Store.Created
         and then S.Is_Held (Id) = Registry_Store.Unknown
         and then S.Hold (Id) = Registry_Store.Held,
         "one made again is held anew");
      Assert (S.Remove (Id), "and removed");
   end Check_Holding;

end Synapse.Pipeline.Registry_Contract;
