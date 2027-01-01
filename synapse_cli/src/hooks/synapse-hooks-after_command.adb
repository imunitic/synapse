with Ada.Strings.Fixed;

with Synapse.Brain.Agents.Situations;
with Synapse.Brain.Entries;
with Synapse.Brain.Store;
with Synapse.Brain.Uses;
with Synapse.Core.String_Match;
with Synapse.Core.Text_Lists;
with Synapse.Hooks.Brain_Support;

package body Synapse.Hooks.After_Command is

   use Ada.Strings.Fixed;
   use Ada.Strings.Unbounded;
   use Synapse.Core.String_Match;

   package Entries renames Synapse.Brain.Entries;
   package Situations renames Synapse.Brain.Agents.Situations;
   package Text_Lists renames Synapse.Core.Text_Lists;

   LF : constant Character := Character'Val (10);

   --  What a line of `synapse brain ask` names, or "": the id in
   --  `brain <id> <text>` or `memory <id> <text>`, the path in
   --  `vault <id> <path> "<title>"`.
   function Named_In (Line : String) return String is
      Note_Mark : constant String := "vault ";
      Path_End  : constant String := ".md """;
   begin
      if Starts_With (Line, "brain f-")
        or else Starts_With (Line, "memory e-")
      then
         declare
            Id    : constant Positive := Index (Line, " ") + 1;
            Space : constant Natural := Index (Line, " ", Id);
         begin
            return
              Line (Id .. (if Space = 0 then Line'Last else Space - 1));
         end;
      elsif Starts_With (Line, Note_Mark)
        and then Line'Length > Note_Mark'Length
      then
         declare
            Space : constant Natural :=
              Index (Line, " ", Line'First + Note_Mark'Length);
            Stop  : constant Natural := Index (Line, Path_End);
         begin
            if Space > 0 and then Stop > Space then
               return Line (Space + 1 .. Stop + 2);
            end if;
         end;
      end if;
      return "";
   end Named_In;

   --  What stands for a search that is not known.
   Unknown_Search : constant String := "?";

   --  What Call, a `brain ask`, searches for.
   function Search_Of (Call : Text_Lists.Vector) return String is
      Given : constant String :=
        (if Natural (Call.Length) < 3 then "" else To_String (Call (3)));
   begin
      return
        (if Given = "" or else Index (Given, "$") > 0
         then Unknown_Search
         else Given);
   end Search_Of;

   function Opened_By
     (Result : Common.Tool_Result) return Opening_Vectors.Vector
   is
      Found  : Opening_Vectors.Vector;

      --  What was searched for, or "" when nothing was.
      Search : Unbounded_String;

      procedure Add (Target : String; Found_By : Unbounded_String) is
      begin
         if Target /= ""
           and then not (for some O of Found => O.Target = Target)
         then
            Found.Append
              (Opening'(To_Unbounded_String (Target), Found_By));
         end if;
      end Add;

      Text  : constant String := To_String (Result.Text);
      First : Positive := Text'First;
   begin
      if Result.Failed then
         return Found;
      end if;
      for Call of
        Situations.Synapse_Calls (To_String (Result.Command))
      loop
         if Call (1) = "vault-read" then
            Add (Situations.Note_Of (Call), Null_Unbounded_String);
         elsif Call (1) = "brain" and then Natural (Call.Length) > 1
           and then Call (2) = "ask"
         then
            Search :=
              To_Unbounded_String
                (if Search = "" or else Search = Search_Of (Call)
                 then Search_Of (Call)
                 else Unknown_Search);
         end if;
      end loop;
      while Search /= "" and then First <= Text'Last loop
         declare
            Next : constant Natural := Index (Text, [LF], First);
            Last : constant Natural :=
              (if Next = 0 then Text'Last else Next - 1);
         begin
            Add (Named_In (Text (First .. Last)), Search);
            First := Last + 2;
         end;
      end loop;
      return Found;
   end Opened_By;

   --  Records the uses and looks the command up, unless it is one of the
   --  brain itself.
   procedure Answer
     (Env     : Environment;
      Payload : in out Common.Payload;
      S       : Brain_Support.Session;
      Event   : String;
      Result  : Common.Tool_Result)
   is
      Command : constant String := To_String (Result.Command);
      Opened  : Text_Lists.Vector;
      Items   : Entries.Entry_Vectors.Vector;

      procedure Add_Used (Target, Found_By : Unbounded_String) is
      begin
         Items.Append
           (Entries.Item'
              (Kind     => Entries.Used,
               Target   => Target,
               Found_By => Found_By,
               others   => <>));
      end Add_Used;

      procedure Record_Uses is
         Ignored : Boolean;
      begin
         if not Items.Is_Empty then
            Ignored := Brain_Support.Add (Env, S, Items);
         end if;
      end Record_Uses;

   begin
      for O of Opened_By (Result) loop
         Opened.Append (O.Target);
         Add_Used (O.Target, O.Found_By);
      end loop;
      if Situations.Calls_Brain (Command) then
         Record_Uses;
         return;
      end if;
      declare
         Known : constant Synapse.Brain.Store.Opened :=
           Brain_Support.Open (S);
      begin
         if not Result.Failed and then S.Id /= "" then
            for Id of
              Synapse.Brain.Uses.Acted_On
                (Known.Base, To_String (S.Id), Command)
            loop
               Add_Used (Id, Null_Unbounded_String);
            end loop;
         end if;
         --  Before the lookup, so that a use is not taken for one of what the
         --  lookup shows now.
         Record_Uses;
         Common.Emit_Context
           (Env,
            Payload,
            Event,
            Brain_Support.Look_Up
              (Env,
               S,
               Known,
               Command & LF & To_String (Result.Text),
               Situations.Of_Command
                 (Command, Result.Failed, S.Settings.Irreversible),
               In_View => Opened));
      end;
   end Answer;

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Payload : Common.Payload := Common.Read (Env, Harness);
      Event   : constant Common.Hook_Event := Common.Event (Payload);
      Found   : constant Brain_Support.Maybe_Session :=
        Brain_Support.Session_Of (Env, Event, Harness);
   begin
      if Found.Found and then Length (Event.Command) > 0 then
         Answer
           (Env,
            Payload,
            Found.Value,
            (if Length (Event.Event_Name) > 0
             then To_String (Event.Event_Name)
             else "PostToolUse"),
            (Command => Event.Command,
             Text    => Event.Result_Text,
             Failed  => Event.Failed));
      end if;
   exception
      when others =>
         null;
   end Run;

end Synapse.Hooks.After_Command;
