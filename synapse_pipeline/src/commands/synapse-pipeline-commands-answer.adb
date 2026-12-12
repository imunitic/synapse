with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Waits;

package body Synapse.Pipeline.Commands.Answer is

   use Ada.Strings.Unbounded;
   use type Waits.Wait_Kind;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Answer_Help);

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

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
   begin
      --  `answer <id> -- <text>` is always a text, even `--take`.
      if not (Natural (Args.Length) = 2
              or else (Natural (Args.Length) = 3
                       and then To_String (Args (Args.First_Index + 1))
                                = "--"))
      then
         return Usage_Error (Env, Usage);
      end if;
      declare
         Id   : constant String := To_String (Args.First_Element);
         Text : constant String := To_String (Args.Last_Element);
         Take : constant Boolean :=
           Natural (Args.Length) = 2 and then Text = "--take";
         Work  : Unbounded_String;
         Found : Boolean;
         Wait  : Waits.Wait;
      begin
         if Text = "" then
            Complain (Env, "error: an answer must not be empty" & LF);
            return Usage_Error (Env, Usage);
         end if;
         Clients.Work_Directory (Env, Work, Found);
         if not Found then
            return 1;
         end if;
         Env.Registry.Open (To_String (Work));
         Waiting_Of (Env, Id, Wait, Found);
         if not Found then
            Complain
              (Env, "error: " & Id & " is not waiting for an answer" & LF);
            return 1;
         end if;
         if Take and then Wait.Kind = Waits.Question then
            Complain
              (Env,
               "error: " & Id & " waits for an answer to a question, not on "
               & "an edge; --take is only for an edge" & LF);
            return 1;
         end if;
         if Env.Registry.Read_Reply (Id).Found then
            Complain
              (Env,
               "error: " & Id & " already has an answer or is attached" & LF);
            return 1;
         end if;
         declare
            Reply : constant Waits.Reply :=
              (if Take then (Kind => Waits.Take)
               else (Kind => Waits.Answer,
                     Text => To_Unbounded_String (Text)));
         begin
            if not Env.Registry.Create_Reply
                     (Id, JSON.To_String (Waits.To_JSON (Reply)))
            then
               if Env.Registry.Read_Reply (Id).Found then
                  Complain
                    (Env,
                     "error: " & Id & " already has an answer or is attached"
                     & LF);
               else
                  Complain (Env, "error: cannot answer " & Id & LF);
               end if;
               return 1;
            end if;
         end;
         Say (Env, "answered " & Id & "; the step goes on" & LF);
         return 0;
      end;
   end Run;

end Synapse.Pipeline.Commands.Answer;
