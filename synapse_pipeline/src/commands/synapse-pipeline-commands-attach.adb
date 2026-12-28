with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Process_Ids;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Session_Support;
with Synapse.Pipeline.Terminal_Process;
with Synapse.Pipeline.Waits;

package body Synapse.Pipeline.Commands.Attach is

   use Ada.Strings.Unbounded;
   use type Waits.Reply_Kind;
   use type Waits.Wait_Kind;

   package JSON renames Synapse.Core.JSON;
   package Interactive renames Interactive_Harnesses;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Attach_Help);

   --  How long to wait between two looks at the harness and the reply.
   Poll : constant Duration := 1.0;

   --  What the execution Id waits for, as its record holds it. Found is False
   --  when it waits for nothing, or what it holds is not a wait.
   procedure Waiting_Of
     (Env   : Environment;
      Id    : String;
      Wait  : out Waits.Wait;
      Found : out Boolean)
   is
   begin
      Found := False;
      if not Registry_Store.Is_Plain_Name (Id) then
         return;
      end if;
      declare
         Read : constant Registry_Store.Maybe_Content :=
           Env.Registry.Read_Waiting (Id);
      begin
         if not Read.Found then
            return;
         end if;
         declare
            Parsed : constant JSON.Parse_Result :=
              JSON.Parse (To_String (Read.Value));
         begin
            if not Parsed.Ok then
               return;
            end if;
            declare
               Held : constant Waits.Wait_Results.Result :=
                 Waits.From_JSON (Parsed.Item);
            begin
               if Waits.Wait_Results.Is_Success (Held) then
                  Wait := Waits.Wait_Results.Value (Held);
                  Found := True;
               end if;
            end;
         end;
      end;
   end Waiting_Of;

   --  Whether the record's reply for Id says the step gave its result.
   function Is_Done (Env : Environment; Id : String) return Boolean is
      Read : constant Registry_Store.Maybe_Content :=
        Env.Registry.Read_Reply (Id);
   begin
      if not Read.Found then
         return False;
      end if;
      declare
         Parsed : constant JSON.Parse_Result :=
           JSON.Parse (To_String (Read.Value));
      begin
         if not Parsed.Ok then
            return False;
         end if;
         declare
            Held : constant Waits.Reply_Results.Result :=
              Waits.From_JSON (Parsed.Item);
         begin
            return Waits.Reply_Results.Is_Success (Held)
              and then Waits.Reply_Results.Value (Held).Kind = Waits.Done;
         end;
      end;
   end Is_Done;

   --  The step of Wait as far as reopening its session needs it: its name,
   --  harness, permissions, model and effort.
   function Step_Of (Wait : Waits.Wait) return Resolved.Step is
     (Name        => Wait.Step,
      Harness     => Wait.Harness,
      Model       => Wait.Model,
      Effort      => Wait.Effort,
      Permissions =>
        Synapse.Core.Optional_Text.Of_Value
          (To_Unbounded_String
             (Permission_Levels.Name_Of (Wait.Permissions))),
      others      => <>);

   --  Removes the reply of Id; a removal that fails leaves it to the run.
   procedure Let_Go (Env : Environment; Id : String) is
      Ignored : constant Boolean := Env.Registry.Remove_Reply (Id);
   begin
      null;
   end Let_Go;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
   begin
      if Natural (Args.Length) /= 1 then
         return Usage_Error (Env, Usage);
      end if;
      declare
         Id    : constant String := To_String (Args.First_Element);
         Work  : Unbounded_String;
         Found : Boolean;
         Wait  : Waits.Wait;
      begin
         Clients.Work_Directory (Env, Work, Found);
         if not Found then
            return 1;
         end if;
         Env.Registry.Open (To_String (Work));
         Waiting_Of (Env, Id, Wait, Found);
         if Found and then Wait.Kind = Waits.Command then
            Complain
              (Env,
               "error: the session is still running; use answer" & LF);
            return 1;
         end if;
         if not Found or else not Wait.Session.Found then
            Complain (Env, "error: " & Id & " has no session to open" & LF);
            return 1;
         end if;
         if Env.Registry.Read_Reply (Id).Found then
            Complain
              (Env,
               "error: " & Id & " already has an answer or is attached" & LF);
            return 1;
         end if;
         declare
            Adapter : constant access constant Interactive.Interactive'Class
              := Interactive.For_Harness (Wait.Harness);
            Handle  : constant Interactive.Session_Handle :=
              (Id         => Wait.Session.Value,
               Directory  => Wait.Directory,
               Home       => Wait.Home,
               Day        => Wait.Day,
               Harness_Id => True);
            Made    : constant Harness_Commands.Command_Results.Result :=
              (if Adapter = null
               then Harness_Commands.Command_Results.Failure
                      (To_Unbounded_String
                         (Harnesses.Name_Of (Wait.Harness)
                          & " cannot open a session in a terminal"))
               else Adapter.Reopen (Step_Of (Wait), Handle));
         begin
            if not Harness_Commands.Command_Results.Is_Success (Made) then
               Complain
                 (Env,
                  "error: cannot open the session of " & Id & ": "
                  & To_String (Harness_Commands.Command_Results.Error (Made))
                  & LF);
               return 1;
            end if;
            declare
               Attached : constant Waits.Reply :=
                 (Kind   => Waits.Attached,
                  Pid    => Process_Ids.Current,
                  others => <>);
            begin
               if not Env.Registry.Create_Reply
                        (Id, JSON.To_String (Waits.To_JSON (Attached)))
               then
                  if Env.Registry.Read_Reply (Id).Found then
                     Complain
                       (Env,
                        "error: " & Id
                        & " already has an answer or is attached" & LF);
                  else
                     Complain (Env, "error: cannot attach to " & Id & LF);
                  end if;
                  return 1;
               end if;
            end;
            declare
               Command  : constant Harness_Commands.Command :=
                 Harness_Commands.Command_Results.Value (Made);
               Asked    : Session_Process.Process_Request;
            begin
               Asked.Program := Command.Program;
               Asked.Arguments := Command.Arguments;
               Asked.Environment := Command.Environment;
               Asked.Environment.Append
                 (To_Unbounded_String (Session_Support.No_Brain));
               Asked.Directory := Wait.Directory;
               declare
                  Launched : constant Terminal_Process.Launch :=
                    Env.Terminal.Start (Asked);
               begin
                  if not Launched.Started then
                     Let_Go (Env, Id);
                     Complain
                       (Env,
                        "error: cannot run "
                        & Harnesses.Name_Of (Wait.Harness) & ": "
                        & To_String (Launched.Problem) & LF);
                     return 1;
                  end if;
                  loop
                     declare
                        Now : constant Terminal_Process.Progress :=
                          Env.Terminal.Look (Launched.Id);
                     begin
                        --  The result wins over a harness that ended at the
                        --  same time: the run has already taken it.
                        if Is_Done (Env, Id) then
                           if Now.Running then
                              Env.Terminal.Stop (Launched.Id);
                           end if;
                           Let_Go (Env, Id);
                           Say
                             (Env,
                              "the step gave its result; the run goes on"
                              & LF);
                           return 0;
                        end if;
                        if not Now.Running then
                           declare
                              Left : constant Waits.Reply :=
                                (Kind => Waits.Detached, others => <>);
                              Ignored : constant Boolean :=
                                Env.Registry.Replace_Reply
                                  (Id,
                                   JSON.To_String (Waits.To_JSON (Left)));
                           begin
                              Say
                                (Env,
                                 "left the session; the run waits for an "
                                 & "answer again" & LF);
                              return 0;
                           end;
                        end if;
                     end;
                     delay Poll;
                  end loop;
               end;
            end;
         end;
      end;
   end Run;

end Synapse.Pipeline.Commands.Attach;
