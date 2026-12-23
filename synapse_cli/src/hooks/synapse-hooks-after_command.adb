with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Situations;
with Synapse.Brain.Entries;
with Synapse.Core.String_Match;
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

   function Opened_By
     (Result : Common.Tool_Result) return Text_Lists.Vector
   is
      Found : Text_Lists.Vector;
      Asked : Boolean := False;

      procedure Add (Target : String) is
         Item : constant Unbounded_String := To_Unbounded_String (Target);
      begin
         if Target /= "" and then not Found.Contains (Item) then
            Found.Append (Item);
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
            Add (Situations.Note_Of (Call));
         elsif Call (1) = "brain" and then Natural (Call.Length) > 1
           and then Call (2) = "ask"
         then
            Asked := True;
         end if;
      end loop;
      while Asked and then First <= Text'Last loop
         declare
            Next : constant Natural := Index (Text, [LF], First);
            Last : constant Natural :=
              (if Next = 0 then Text'Last else Next - 1);
         begin
            Add (Named_In (Text (First .. Last)));
            First := Last + 2;
         end;
      end loop;
      return Found;
   end Opened_By;

   --  Records the uses and looks the command up, unless it is one of the
   --  brain itself.
   procedure Answer
     (Env    : Environment;
      S      : Brain_Support.Session;
      Event  : String;
      Result : Common.Tool_Result)
   is
      Opened  : constant Text_Lists.Vector := Opened_By (Result);
      Command : constant String := To_String (Result.Command);
      Items   : Entries.Entry_Vectors.Vector;
      Ignored : Boolean;
   begin
      for Target of Opened loop
         Items.Append
           (Entries.Item'
              (Kind => Entries.Used, Target => Target, others => <>));
      end loop;
      --  Before the lookup, so that a use is not taken for one of what the
      --  lookup shows now.
      if not Items.Is_Empty then
         Ignored := Brain_Support.Add (Env, S, Items);
      end if;
      if Situations.Calls_Brain (Command) then
         return;
      end if;
      Common.Emit_Context
        (Env,
         Event,
         Brain_Support.Look_Up
           (Env,
            S,
            Command & LF & To_String (Result.Text),
            Situations.Of_Command
              (Command, Result.Failed, S.Settings.Irreversible),
            In_View => Opened));
   end Answer;

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Payload : constant Common.Payload := Common.Read (Env);
      Result  : constant Common.Tool_Result := Common.Shell_Result (Payload);
      Event   : constant Common.Maybe_Text :=
        Common.Str (Payload, "hook_event_name");
      Found   : constant Brain_Support.Maybe_Session :=
        Brain_Support.Session_Of (Env, Payload, Harness);
   begin
      if Found.Found and then Result.Command /= "" then
         Answer
           (Env,
            Found.Value,
            (if Event.Found then To_String (Event.Value) else "PostToolUse"),
            Result);
      end if;
   exception
      when others =>
         null;
   end Run;

end Synapse.Hooks.After_Command;
