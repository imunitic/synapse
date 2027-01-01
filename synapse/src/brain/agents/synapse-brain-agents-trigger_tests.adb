with Synapse.Brain.Agents.Situations;
with Synapse.Brain.Cues;
with Synapse.Brain.Lookups;
with Synapse.Brain.Texts;

package body Synapse.Brain.Agents.Trigger_Tests is

   use type Harness_Kind;

   use type Conversations.Turn_Kind;

   LF : constant Character := Character'Val (10);

   procedure Try
     (Probes        : in out Probe_Vectors.Vector;
      Over          : Session;
      Examples_From : Harness_Kind;
      Own           : Core.Text_Lists.Vector :=
        Core.Text_Lists.Vectors.Empty_Vector)
   is
      Turns : Conversations.Turn_Vectors.Vector renames Over.Turns;

      --  Whether the first turn of the person after Turn is a correction.
      function Is_Corrected (Turn : Positive) return Boolean is
      begin
         for I in Turn + 1 .. Turns.Last_Index loop
            if Turns (I).Kind = Conversations.Person then
               return Over.Corrections.Contains (I);
            end if;
         end loop;
         return False;
      end Is_Corrected;

      --  The notes opened after the turn that is looked at.
      Opened_Later : Core.Text_Lists.Set;

      procedure Look_At
        (Turn : Positive; Text : String; State : Situation; Failed : Boolean)
      is
         Heard   : constant Lookups.Heard := Lookups.Hear (Text);
         Request : constant Lookups.Request :=
           (Origin  => Origin_Of (Over.Harness),
            State   => State,
            Topic   => Over.Topic,
            others  => <>);
         Needed  : constant Boolean := Failed or else Is_Corrected (Turn);
      begin
         for P of Probes loop
            if Lookups.Reaches
                 (P.Trigger, P.Topic, P.Is_Private, Over.Topic)
              and then Lookups.Fits (P.Trigger, Request, Heard)
            then
               P.Fired := P.Fired + 1;
               if Needed or else Opened_Later.Contains (To_String (P.Source))
               then
                  P.Needed := P.Needed + 1;
               elsif Over.Harness = Examples_From
                 and then Natural (P.Examples.Length) < Most_Examples
               then
                  P.Examples.Append
                    (To_Unbounded_String
                       (Texts.Shortened (Text, Longest_Example)));
               end if;
            end if;
         end loop;
      end Look_At;
   begin
      --  From the end, so that Opened_Later only has to grow.
      for I in reverse 1 .. Turns.Last_Index loop
         case Turns (I).Kind is
            when Conversations.Person =>
               Look_At (I, To_String (Turns (I).Text), Neither, False);

            when Conversations.Command =>
               declare
                  Command : constant String := To_String (Turns (I).Text);
                  Has_End : constant Boolean :=
                    I < Turns.Last_Index
                    and then
                      Turns (I + 1).Kind
                      in Conversations.Result | Conversations.Error;
                  Failed  : constant Boolean :=
                    Has_End and then Turns (I + 1).Kind = Conversations.Error;
               begin
                  if not Situations.Calls_Brain (Command) then
                     Look_At
                       (I,
                        Command
                        & (if Has_End
                           then LF & To_String (Turns (I + 1).Text)
                           else ""),
                        Situations.Of_Command (Command, Failed, Own),
                        Failed);
                  end if;
                  for Call of Situations.Synapse_Calls (Command) loop
                     if Call (1) = "vault-read"
                       and then Situations.Note_Of (Call) /= ""
                     then
                        Opened_Later.Include (Situations.Note_Of (Call));
                     end if;
                  end loop;
               end;

            when Conversations.Agent
               | Conversations.Result
               | Conversations.Error =>
               null;
         end case;
      end loop;
   end Try;

   procedure Count_Failures
     (Probes : in out Probe_Vectors.Vector; Over : Session)
   is
      Turns   : Conversations.Turn_Vectors.Vector renames Over.Turns;
      Request : constant Lookups.Request :=
        (Origin  => Origin_Of (Over.Harness),
         State   => After_Error,
         Topic   => Over.Topic,
         others  => <>);
      Counted : array (1 .. Probes.Last_Index) of Boolean :=
        [others => False];
   begin
      for I in 2 .. Turns.Last_Index loop
         if Turns (I).Kind = Conversations.Error
           and then Turns (I - 1).Kind = Conversations.Command
           and then
             not Situations.Calls_Brain (To_String (Turns (I - 1).Text))
         then
            declare
               Heard : constant Lookups.Heard :=
                 Lookups.Hear
                   (To_String (Turns (I - 1).Text) & LF
                    & To_String (Turns (I).Text));
            begin
               for P in Counted'Range loop
                  if not Counted (P)
                    and then
                      Lookups.Reaches
                        (Probes (P).Trigger, Probes (P).Topic,
                         Probes (P).Is_Private, Over.Topic)
                    and then Lookups.Fits (Probes (P).Trigger, Request, Heard)
                  then
                     Counted (P) := True;
                     Probes (P).Failed_In := Probes (P).Failed_In + 1;
                  end if;
               end loop;
            end;
         end if;
      end loop;
   end Count_Failures;

   function Has_Only_Common_Words
     (T : Fragments.Trigger; Common : Core.Text_Lists.Set) return Boolean is
     (for all Term of T.Terms =>
        (for all Word of Cues.Words_Of (To_String (Term)) =>
           Common.Contains (To_String (Word))));

end Synapse.Brain.Agents.Trigger_Tests;
