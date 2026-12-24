
with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Sessions;

--  What a runner of sessions does the same way however the session is run:
--  the prompt a step is started with, the environment it runs in, a failure
--  in the shape the engine reads, the transcript kept in the registry, an
--  answer read as the envelope, a last message checked as the step's result,
--  and the id and day a kept session is started with.

package Synapse.Pipeline.Session_Support is

   --  The failure of the session of Request, with the step named.
   function Failed_Session
     (Request : Sessions.Session_Request;
      Kind    : Failures.Failure_Kind;
      Message : String;
      Used    : Sessions.Usage_Report := (others => <>))
      return Sessions.Session_Result;

   --  Item, with Transcript as the file its transcript was kept in.
   function With_Transcript
     (Item       : Sessions.Session_Result;
      Transcript : Synapse.Core.Optional_Text.Option)
      return Sessions.Session_Result;

   --  The file name the transcript of the session of Request is kept under:
   --  `<visit>-<step>-<attempt>.jsonl`.
   function Transcript_Name
     (Request : Sessions.Session_Request) return String;

   --  Creates the transcript of the session of Request empty, so a runner can
   --  write into it while the session runs, and says where it is. Empty when
   --  the request names no execution or the file could not be made.
   function Begin_Transcript
     (Registry : in out Registry_Store.Store'Class;
      Request  : Sessions.Session_Request) return String;

   --  Keeps Output as the transcript of the session of Request, when there is
   --  an execution to keep it under, and says where it went.
   function Keep_Transcript
     (Registry : in out Registry_Store.Store'Class;
      Request  : Sessions.Session_Request;
      Output   : String) return Synapse.Core.Optional_Text.Option;

   --  An answer without the code fence a model sometimes puts round it.
   function Unfenced (Text : String) return String;

   --  What a message the agent ended a turn with comes to as the step's
   --  result: the envelope, when it is a sound one whose outcome and data
   --  are what the step declares; else the problems with it, and what to
   --  tell a person of it: why the result is refused, for a message meant
   --  as one (it starts with `{`), else the start of what the agent said.
   type Checked_Result (Valid : Boolean := False) is record
      case Valid is
         when True =>
            Result   : Envelopes.Envelope;
         when False =>
            Problems : Synapse.Core.Text_Lists.Vector;
            Reason   : Ada.Strings.Unbounded.Unbounded_String;
      end case;
   end record;

   --  Text, without a code fence round it, checked as the result of the step
   --  of Request.
   function Result_Of
     (Request : Sessions.Session_Request;
      Text    : String) return Checked_Result
   with Pre => Text'Last < Positive'Last;

   --  A random UUID, version 4: the id a kept session is given.
   function New_Id return String;

   --  The local date as `YYYY/MM/DD`, as Codex names the folder of a day.
   function Today return String;

   --  The prompt the session of Request is started with: the step's role and
   --  assignment as they were resolved, and what every step is told.
   --  Answering says who can answer the agent.
   function Prompt_Of
     (Request   : Sessions.Session_Request;
      Answering : Prompts.Answer_Mode) return String;

   --  Switches the brain off in a session of a step: its hooks look nothing
   --  up and record nothing, so that what an agent does in a step does not
   --  become a memory of the person's own sessions.
   No_Brain : constant String := "SYNAPSE_BRAIN=off";

   --  Adds the variables the configuration gives sessions to Into, as
   --  `NAME=value`, and No_Brain after them: the last of two values counts,
   --  so a configured one does not win.
   procedure Add_Settings
     (Into     : in out Synapse.Core.Text_Lists.Vector;
      Settings : Configs.Config);

end Synapse.Pipeline.Session_Support;
