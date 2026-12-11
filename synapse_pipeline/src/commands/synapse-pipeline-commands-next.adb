with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Commands.Loading;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Engine;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Inputs;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.States;
with Synapse.Pipeline.Step_Data;

package body Synapse.Pipeline.Commands.Next is

   use Ada.Strings.Unbounded;
   use type States.Run_Status;

   package JSON renames Synapse.Core.JSON;
   use type JSON.Kind;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Next_Help);

   --  What is wrong with Output, a result of the step called Step_Name,
   --  under what that step declares; empty when it is not there.
   function Problems_Of
     (Item : Resolved.Pipeline; Step_Name : String; Output : JSON.Value)
      return Synapse.Core.Text_Lists.Vector is
   begin
      for S of Item.Steps loop
         if To_String (S.Name) = Step_Name then
            return Step_Data.Result_Problems (S, Output);
         end if;
      end loop;
      return Synapse.Core.Text_Lists.Vectors.Empty_Vector;
   end Problems_Of;

   --  What is wrong with Text as a failure, the JSON object {"kind",
   --  "message"} with an optional "child" string; empty when nothing is.
   --  When nothing is, Cause holds its kind and message and Child its child
   --  run, or is empty.
   function Failure_Problem
     (Text  : String;
      Cause : out Failures.Failure;
      Child : out Unbounded_String) return String
   is
      Read : constant JSON.Parse_Result := JSON.Parse (Text);

      --  The string member Key of Item, or a problem for its absence.
      function String_Member
        (Item : JSON.Value; Key : String; Found : out Boolean) return String
      is
      begin
         Found :=
           JSON.Has_Member (Item, Key)
           and then JSON.Kind_Of (JSON.Member_Value (Item, Key))
                    = JSON.JSON_String;
         return
           (if Found then JSON.As_String (JSON.Member_Value (Item, Key))
            else "");
      end String_Member;
   begin
      Cause := (others => <>);
      Child := Null_Unbounded_String;
      if not Read.Ok then
         return "it is not JSON";
      elsif JSON.Kind_Of (Read.Item) /= JSON.JSON_Object then
         return "it is not a JSON object";
      end if;
      declare
         Has_Kind, Has_Message : Boolean;
         Kind_Text : constant String :=
           String_Member (Read.Item, "kind", Has_Kind);
         Message   : constant String :=
           String_Member (Read.Item, "message", Has_Message);
         Kind      : constant Failures.Kind_Options.Option :=
           Failures.Find (Kind_Text);
      begin
         if not Has_Kind then
            return "it has no kind string";
         elsif not Kind.Found then
            return "'" & Kind_Text & "' is not a kind of failure";
         elsif not Has_Message then
            return "it has no message string";
         end if;
         Cause.Kind := Kind.Value;
         Cause.Message := To_Unbounded_String (Message);
      end;
      if JSON.Has_Member (Read.Item, "child") then
         declare
            Given : constant JSON.Value :=
              JSON.Member_Value (Read.Item, "child");
         begin
            if JSON.Kind_Of (Given) /= JSON.JSON_String then
               return "its child is not a string";
            end if;
            Child := To_Unbounded_String (JSON.As_String (Given));
         end;
      end if;
      return "";
   end Failure_Problem;

   --  The text of a file, or of standard input for `-`. Says what is wrong
   --  and leaves Ok False when it cannot be read.
   procedure Read_Source
     (Env   : Environment;
      Path  : String;
      Label : String;
      Text  : out Unbounded_String;
      Ok    : out Boolean) is
   begin
      if Path = "-" then
         Text := To_Unbounded_String (Env.Console.Read_Stdin);
         Ok := True;
         return;
      end if;
      declare
         Found : constant File_System.Maybe_Content := Env.Files.Read (Path);
      begin
         Ok := Found.Found;
         if Found.Found then
            Text := Found.Value;
         else
            Complain
              (Env, "error: " & Label & " " & Path & " cannot be read" & LF);
         end if;
      end;
   end Read_Source;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Name       : Unbounded_String;
      Input_Path : Unbounded_String;
      State_Path : Unbounded_String;
      Result_Path : Unbounded_String;
      Failure_Path : Unbounded_String;
      Answer     : Unbounded_String;
      Has_Input  : Boolean := False;
      Has_State  : Boolean := False;
      Has_Result : Boolean := False;
      Has_Answer : Boolean := False;
      Has_Failure : Boolean := False;
      Has_Instructions : Boolean := False;
      I          : Positive := Args.First_Index;
   begin
      while I <= Args.Last_Index loop
         declare
            Arg : constant String := To_String (Args (I));
         begin
            if Arg in "--input" | "--state" | "--result" | "--answer"
                 | "--instructions" | "--failure"
            then
               if I = Args.Last_Index
                 or else (Arg = "--input" and then Has_Input)
                 or else (Arg = "--state" and then Has_State)
                 or else (Arg = "--result" and then Has_Result)
                 or else (Arg = "--answer" and then Has_Answer)
                 or else (Arg = "--failure" and then Has_Failure)
                 or else (Arg = "--instructions" and then Has_Instructions)
               then
                  return Usage_Error (Env, Usage);
               end if;
               I := I + 1;
               if Arg = "--input" then
                  Has_Input := True;
                  Input_Path := Args (I);
               elsif Arg = "--state" then
                  Has_State := True;
                  State_Path := Args (I);
               elsif Arg = "--result" then
                  Has_Result := True;
                  Result_Path := Args (I);
               elsif Arg = "--answer" then
                  Has_Answer := True;
                  Answer := Args (I);
               elsif Arg = "--failure" then
                  Has_Failure := True;
                  Failure_Path := Args (I);
               else
                  --  The text is for the step's agent, which the caller
                  --  runs; the state only counts that it was given.
                  Has_Instructions := True;
               end if;
            elsif Arg'Length >= 2
              and then Arg (Arg'First .. Arg'First + 1) = "--"
            then
               return Usage_Error (Env, Usage);
            elsif Length (Name) > 0 then
               return Usage_Error (Env, Usage);
            else
               Name := Args (I);
            end if;
         end;
         I := I + 1;
      end loop;
      if Length (Name) = 0
        or else Has_State
                  /= (Has_Result or Has_Answer or Has_Instructions
                      or Has_Failure)
        or else (Has_Result and then Has_Answer)
        or else (Has_Failure
                 and then (Has_Result or Has_Answer or Has_Instructions))
        or else (Has_Instructions and then (Has_Result or Has_Answer))
        or else (Has_Answer
                 and then To_String (Answer) not in "yes" | "no" | "take")
        or else (Has_State and then Has_Input)
        or else (Has_State and then State_Path = Result_Path
                 and then State_Path = "-")
        or else (Has_State and then State_Path = Failure_Path
                 and then State_Path = "-")
      then
         return Usage_Error (Env, Usage);
      end if;

      declare
         Settled : constant Configs.Config_Results.Result :=
           Configs.Resolve (Env.Vars.all, Env.Files.Current_Directory);
         Ok      : Boolean;
         Item    : Resolved.Pipeline;
         File    : Unbounded_String;
         Text    : Unbounded_String;

         --  Prints Next, held to the step ceiling.
         procedure Say_Following (Next : States.State) is
         begin
            Say
              (Env,
               JSON.To_String
                 (States.To_JSON
                    (Engine.Hold_To_Ceiling
                       (Item, Next,
                        Configs.Config_Results.Value (Settled)))) & LF);
         end Say_Following;
      begin
         if not Configs.Config_Results.Is_Success (Settled) then
            Complain
              (Env,
               "error: " & To_String (Configs.Config_Results.Error (Settled))
               & LF);
            return 1;
         end if;
         Loading.Load (Env, To_String (Name), Ok, Item, File);
         if not Ok then
            return 1;
         end if;

         if not Has_State then
            declare
               Input : JSON.Value := JSON.Null_Value;
            begin
               if Has_Input then
                  Loading.Read_Input
                    (Env, To_String (Input_Path), Input, Ok);
                  if not Ok then
                     return 1;
                  end if;
               end if;
               declare
                  Taken : constant Inputs.Acceptance :=
                    Inputs.Accept_Input (Item.Input, Input);
               begin
                  if not Taken.Accepted then
                     for Problem of Taken.Problems loop
                        Complain (Env, "error: " & To_String (Problem) & LF);
                     end loop;
                     return 2;
                  end if;
                  Say
                    (Env,
                     JSON.To_String
                       (States.To_JSON (States.Initial (Item, Taken.Input)))
                     & LF);
                  return 0;
               end;
            end;
         end if;

         declare
            Run_State : States.State;
            Output    : JSON.Value;
         begin
            Read_Source (Env, To_String (State_Path), "--state", Text, Ok);
            if not Ok then
               return 1;
            end if;
            declare
               Read : constant States.State_Results.Result :=
                 States.Parse (To_String (Text));
            begin
               if not States.State_Results.Is_Success (Read) then
                  Complain
                    (Env,
                     "error: --state is not a run state: "
                     & To_String (States.State_Results.Error (Read)) & LF);
                  return 1;
               end if;
               Run_State := States.State_Results.Value (Read);
            end;
            if To_String (Run_State.Pipeline) /= To_String (Name) then
               Complain
                 (Env,
                  "error: --state is a run of '"
                  & To_String (Run_State.Pipeline) & "', not of '"
                  & To_String (Name) & "'" & LF);
               return 1;
            end if;

            if Has_Answer or Has_Instructions then
               if Run_State.Status /= States.Asking then
                  Complain
                    (Env,
                     "error: the run is not asking about an edge, so there is "
                     & "nothing to answer" & LF);
                  return 1;
               end if;
               declare
                  Problem : constant String :=
                    Engine.Question_Problem (Item, Run_State);
               begin
                  if Problem /= "" then
                     Complain
                       (Env,
                        "error: --state asks a question that does not fit the "
                        & "pipeline: " & Problem & LF);
                     return 1;
                  end if;
               end;
               declare
                  Word   : constant String := To_String (Answer);
                  Number : constant String :=
                    Ada.Strings.Fixed.Trim
                      (Natural'Image (Run_State.Asked.Edge - 1),
                       Ada.Strings.Left);
               begin
                  if Run_State.Asked.Ask then
                     if Has_Answer and then Word /= "take" then
                        Complain
                          (Env,
                           "error: the run asks whether to take edge "
                           & Number & "; answer it with --answer take or "
                           & "--instructions <text>" & LF);
                        return 1;
                     end if;
                     Say_Following
                       (if Has_Instructions
                        then Engine.Instruct (Item, Run_State)
                        else Engine.Answer_Question
                               (Item, Run_State, Yes => True));
                  else
                     if Has_Instructions or else Word = "take" then
                        Complain
                          (Env,
                           "error: the run asks about an extension of edge "
                           & Number & "; answer it with --answer yes or no"
                           & LF);
                        return 1;
                     end if;
                     Say_Following
                       (Engine.Answer_Question
                          (Item, Run_State, Yes => Word = "yes"));
                  end if;
               end;
               return 0;
            end if;

            if Run_State.Status /= States.Running then
               Complain
                 (Env,
                  "error: the run is "
                  & (if Run_State.Status = States.Asking
                     then "asking about an edge" else "over")
                  & ", so there is no step to give a result for" & LF);
               return 1;
            end if;

            if Has_Failure then
               Read_Source
                 (Env, To_String (Failure_Path), "--failure", Text, Ok);
               if not Ok then
                  return 1;
               end if;
               declare
                  Failed : States.State := Run_State;
                  Child  : Unbounded_String;
                  Why    : constant String :=
                    Failure_Problem
                      (To_String (Text), Failed.Failure, Child);
               begin
                  if Why /= "" then
                     Complain
                       (Env, "error: --failure is not a failure: " & Why & LF);
                     return 1;
                  end if;
                  Failed.Status := States.Failed;
                  Failed.Failure.Step := Run_State.Current_Step;
                  Say_Following
                    (Engine.Catch (Item, Failed, To_String (Child)));
                  return 0;
               end;
            end if;

            Read_Source (Env, To_String (Result_Path), "--result", Text, Ok);
            if not Ok then
               return 1;
            end if;
            declare
               Read : constant Envelopes.Envelope_Results.Result :=
                 Envelopes.Parse (To_String (Text));
            begin
               if not Envelopes.Envelope_Results.Is_Success (Read) then
                  Complain
                    (Env,
                     "error: --result is not a valid result: "
                     & To_String (Envelopes.Envelope_Results.Error (Read))
                     & LF);
                  return 1;
               end if;
               Output :=
                 Envelopes.To_JSON (Envelopes.Envelope_Results.Value (Read));
               declare
                  Problems : constant Synapse.Core.Text_Lists.Vector :=
                    Problems_Of
                      (Item, To_String (Run_State.Current_Step), Output);
               begin
                  if not Problems.Is_Empty then
                     Complain
                       (Env,
                        "error: --result is not a valid result: "
                        & Step_Data.In_One_Line (Problems) & LF);
                     return 1;
                  end if;
               end;
            end;

            --  A failure in routing, such as a guard that cannot be
            --  evaluated, is the step's failure, caught as run catches it.
            declare
               Advanced : constant States.State :=
                 Engine.Advance (Item, Run_State, Output);
            begin
               if Advanced.Status = States.Failed then
                  Say_Following (Engine.Catch (Item, Advanced));
               else
                  Say_Following (Advanced);
               end if;
            end;
            return 0;
         end;
      end;
   end Run;

end Synapse.Pipeline.Commands.Next;
