with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Registry_Store;

package body Synapse.Pipeline.Commands.Info is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Info_Help);

   function Text_Of (Item : JSON.Value; Key : String) return String is
     (if JSON.Has_Member (Item, Key)
        and then JSON.Kind_Of (JSON.Member_Value (Item, Key)) =
                 JSON.JSON_String
      then JSON.As_String (JSON.Member_Value (Item, Key)) else "");

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   --  The run Id in brief for a person, with its name when it has one. The
   --  registry is open.
   function Describe
     (Env : Environment; Id : String; Brief : JSON.Value) return String
   is
      Name   : constant Registry_Store.Maybe_Content :=
        Env.Registry.Read_Name (Id);
      Result : Unbounded_String;
   begin
      Append (Result, "execution  " & Text_Of (Brief, "execution_id") & LF);
      if Name.Found then
         Append (Result, "name       " & To_String (Name.Value) & LF);
      end if;
      Append (Result, "pipeline   " & Text_Of (Brief, "pipeline") & LF);
      Append
        (Result,
         "status     " & Clients.Shown_Status (Env, Id, Brief) & LF);
      Append (Result, "step       " & Text_Of (Brief, "current_step") & LF);
      if JSON.Has_Member (Brief, "parent")
        and then JSON.Kind_Of (JSON.Member_Value (Brief, "parent")) =
                 JSON.JSON_Object
      then
         declare
            Parent : constant JSON.Value :=
              JSON.Member_Value (Brief, "parent");
            Visit  : constant JSON.Value :=
              (if JSON.Has_Member (Parent, "visit")
               then JSON.Member_Value (Parent, "visit")
               else JSON.Null_Value);
         begin
            Append
              (Result,
               "parent     " & Text_Of (Parent, "execution") & " step "
               & Text_Of (Parent, "step") & " visit "
               & (if JSON.Kind_Of (Visit) = JSON.JSON_Integer
                  then JSON.To_String (Visit) else "")
               & LF);
         end;
      end if;
      if JSON.Has_Member (Brief, "steps_run")
        and then JSON.Kind_Of (JSON.Member_Value (Brief, "steps_run")) =
                 JSON.JSON_Integer
      then
         Append
           (Result,
            "steps run  "
            & JSON.To_String (JSON.Member_Value (Brief, "steps_run")) & LF);
      end if;
      if JSON.Has_Member (Brief, "failure")
        and then JSON.Kind_Of (JSON.Member_Value (Brief, "failure")) =
                 JSON.JSON_Object
      then
         declare
            Cause : constant JSON.Value :=
              JSON.Member_Value (Brief, "failure");
         begin
            Append
              (Result,
               "failure    step " & Text_Of (Cause, "step") & " failed: "
               & Text_Of (Cause, "kind") & ": " & Text_Of (Cause, "message")
               & (if Text_Of (Cause, "reset") /= ""
                  then " (resets at " & Text_Of (Cause, "reset") & ")"
                  else "") & LF);
         end;
      end if;
      if JSON.Has_Member (Brief, "can_continue") then
         Append
           (Result, "continue   " & Clients.Continue_Command (Id) & LF);
      end if;
      return To_String (Result);
   end Describe;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Id        : Unbounded_String;
      Format    : Unbounded_String := To_Unbounded_String ("text");
      Query     : Unbounded_String;
      Has_Query : Boolean := False;
      Has_Format : Boolean := False;
      Events    : Boolean := False;
      I         : Positive := Args.First_Index;
   begin
      while I <= Args.Last_Index loop
         declare
            Arg : constant String := To_String (Args (I));
         begin
            if Arg = "--format" or else Arg = "--query" then
               if I = Args.Last_Index
                 or else (Arg = "--format" and then Has_Format)
                 or else (Arg = "--query" and then Has_Query)
               then
                  return Usage_Error (Env, Usage);
               end if;
               I := I + 1;
               if Arg = "--format" then
                  Has_Format := True;
                  Format := Args (I);
               else
                  Has_Query := True;
                  Query := Args (I);
               end if;
            elsif Arg = "--events" then
               if Events then
                  return Usage_Error (Env, Usage);
               end if;
               Events := True;
            elsif Arg'Length >= 2
              and then Arg (Arg'First .. Arg'First + 1) = "--"
            then
               return Usage_Error (Env, Usage);
            elsif Length (Id) > 0 then
               return Usage_Error (Env, Usage);
            else
               Id := Args (I);
            end if;
         end;
         I := I + 1;
      end loop;
      if Length (Id) = 0
        or else (To_String (Format) /= "text"
                 and then To_String (Format) /= "json")
        or else (Events and then (Has_Query or else Has_Format))
      then
         return Usage_Error (Env, Usage);
      end if;

      declare
         Work     : Unbounded_String;
         Found    : Boolean;
         Request  : Unbounded_String :=
           To_Unbounded_String ("{""command"":""info""}");
      begin
         if Has_Query then
            declare
               Rule : constant JSON.Parse_Result :=
                 JSON.Parse (To_String (Query));
            begin
               if not Rule.Ok then
                  Complain (Env, "error: --query is not JSON" & LF);
                  return 1;
               end if;
               Request :=
                 To_Unbounded_String
                   (JSON.To_String
                      (JSON.Make_Object
                         ([Member ("command", JSON.Make_String ("query")),
                           Member ("expression", Rule.Item)])));
            end;
         end if;
         Clients.Work_Directory (Env, Work, Found);
         if not Found then
            return 1;
         end if;
         if Events then
            Env.Registry.Open (To_String (Work));
            declare
               Held : constant Registry_Store.Maybe_Content :=
                 Env.Registry.Read_Events (To_String (Id));
            begin
               if not Held.Found then
                  Complain
                    (Env,
                     "error: no events are recorded for '" & To_String (Id)
                     & "'" & LF);
                  return 1;
               end if;
               Say (Env, To_String (Held.Value));
               return 0;
            end;
         end if;
         declare
            Answered : Boolean;
            Answer   : Unbounded_String;
            Ok       : Boolean;
            Result   : JSON.Value;
            Message  : Unbounded_String;
         begin
            Env.Inspector.Ask
              (Env.Inspector.Endpoint_For (To_String (Work), To_String (Id)),
               To_String (Request), Answered, Answer);
            if not Answered then
               declare
                  Recorded : Boolean;
                  Brief    : JSON.Value;
               begin
                  Clients.Recorded_Brief
                    (Env, To_String (Work), To_String (Id), Recorded, Brief);
                  if not Recorded then
                     Complain
                       (Env,
                        "error: no run named '" & To_String (Id)
                        & "' is listening (" & To_String (Answer) & ")" & LF);
                     return 1;
                  elsif Has_Query then
                     Complain
                       (Env,
                        "error: --query needs a run that is listening; '"
                        & To_String (Id) & "' is not" & LF);
                     return 1;
                  end if;
                  Say
                    (Env,
                     (if To_String (Format) = "json"
                      then JSON.To_String (Brief) & LF
                      else Describe (Env, To_String (Id), Brief)));
                  return 0;
               end;
            end if;
            Clients.Read_Answer (To_String (Answer), Ok, Result, Message);
            if not Ok then
               Complain (Env, "error: " & To_String (Message) & LF);
               return 1;
            end if;
            if To_String (Format) = "json" then
               Say (Env, JSON.To_String (Result) & LF);
            elsif Has_Query then
               Say
                 (Env,
                  (if JSON.Kind_Of (Result) = JSON.JSON_String
                   then JSON.As_String (Result) else JSON.To_String (Result))
                  & LF);
            else
               Env.Registry.Open (To_String (Work));
               Say (Env, Describe (Env, To_String (Id), Result));
            end if;
            return 0;
         end;
      end;
   end Run;

end Synapse.Pipeline.Commands.Info;
