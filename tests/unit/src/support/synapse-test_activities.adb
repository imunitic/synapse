with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Last_Actions;

package body Synapse.Test_Activities is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   procedure Expect_Open
     (T : Synapse.Pipeline.Activities.Tracker; Text, Why : String)
   is
      Got : constant Synapse.Core.Optional_Text.Option :=
        Synapse.Pipeline.Activities.Open_Call (T);
   begin
      Assert
        (Got.Found = (Text /= "")
         and then (not Got.Found or else To_String (Got.Value) = Text),
         Why & ": ["
         & (if Got.Found then To_String (Got.Value) else "none") & "]");
   end Expect_Open;

   procedure Expect_Lines
     (T     : Synapse.Pipeline.Activities.Tracker;
      Count : Natural;
      Why   : String)
   is
      Got : constant Natural := Synapse.Pipeline.Activities.Lines (T);
   begin
      Assert (Got = Count, Why & ":" & Got'Image);
   end Expect_Lines;

   function Claude_Uses
     (Id, Tool, Input : String; Parent : String := "null") return String
   is ("{""type"":""assistant"",""message"":{""model"":""claude-opus-5-5"","
       & """id"":""msg_01"",""type"":""message"",""role"":""assistant"","
       & """content"":[{""type"":""tool_use"",""id"":""" & Id
       & """,""name"":""" & Tool & """,""input"":" & Input
       & ",""caller"":{""type"":""direct""}}],""stop_reason"":null},"
       & """parent_tool_use_id"":" & Parent & ",""session_id"":""5f0e""}"
       & LF);

   function Claude_Runs
     (Id, Command : String; Parent : String := "null") return String
   is (Claude_Uses (Id, "Bash", "{""command"":""" & Command & """}", Parent));

   function Claude_Result
     (Id, Content : String; Parent : String := "null") return String
   is ("{""type"":""user"",""message"":{""role"":""user"",""content"":"
       & "[{""tool_use_id"":""" & Id & """,""type"":""tool_result"","
       & """content"":""" & Content & """,""is_error"":false}]},"
       & """parent_tool_use_id"":" & Parent & ",""session_id"":""5f0e""}"
       & LF);

   function Claude_Tool (Tool, Input : String) return String is
     ("{""type"":""assistant"",""message"":{""id"":""msg_01"","
      & """type"":""message"",""role"":""assistant"","
      & """model"":""claude-opus-4"",""content"":[{""type"":""tool_use"","
      & """id"":""toolu_01"",""name"":""" & Tool & """,""input"":" & Input
      & "}],""stop_reason"":null},""parent_tool_use_id"":null,"
      & """session_id"":""5f0e""}" & LF);

   procedure Expect_Action
     (Harness : Synapse.Core.Harnesses.Harness_Kind;
      Text, Expected, Why : String)
   is
      Got : constant String :=
        Synapse.Pipeline.Last_Actions.Of_Transcript (Harness, Text);
   begin
      Assert (Got = Expected, Why & ": [" & Got & "]");
   end Expect_Action;

end Synapse.Test_Activities;
