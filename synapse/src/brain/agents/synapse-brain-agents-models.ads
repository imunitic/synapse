with Ada.Strings.Unbounded;

with Synapse.Brain.Store;
with Synapse.Ports.Process_Runner;

--  One question to a model, through the harness that is there: its own
--  default model, in a session of its own that has no tools.

package Synapse.Brain.Agents.Models is

   --  What runs the harness.
   package Process_Runner renames Synapse.Ports.Process_Runner;

   --  The harnesses that can be asked.
   subtype Asked_Harness is Harness_Kind (Found => True);

   --  The most bytes of a prompt. OpenCode takes it as an argument, and Linux
   --  allows an argument 128 KB.
   Largest_Prompt : constant := 100 * 1_024;

   --  What came of one question.
   type Reply (Succeeded : Boolean := False) is record
      --  What the call used, prompt and answer together.
      Tokens : Natural := 0;

      case Succeeded is
         when True =>
            --  Without the code fence, when the whole answer stood in one.
            Answer : Ada.Strings.Unbounded.Unbounded_String;

         when False =>
            --  A quota or a rate limit was reached, so another call now
            --  would fail too.
            Out_Of_Quota : Boolean := False;

            --  Why there is no answer, in a few words.
            Message      : Ada.Strings.Unbounded.Unbounded_String;
      end case;
   end record;

   --  What Ended, the process that asked the question, came to. Prompt_Bytes
   --  is the length of its prompt: when the harness reports no usage, Tokens
   --  is a quarter of the bytes of prompt and answer.
   function Reply_Of
     (Harness      : Asked_Harness;
      Prompt_Bytes : Natural;
      Ended        : Process_Runner.Result) return Reply;

   --  Where the sessions of the model run: an empty folder, so that no
   --  instructions of a project are loaded.
   function Work_Folder (Root : String) return String is
     (Store.Folder (Root) & "/sleep-work");

   --  Asks Prompt and waits for the answer, without a time limit. Root is
   --  that of Store. It never raises: a prompt that is too long and a harness
   --  that cannot be started are replies without an answer and without
   --  tokens. So is a harness whose caller has a command to run first that
   --  gives nothing to use: it is not asked with tools. Whoever calls Ask sets
   --  the Environment of that caller, and SYNAPSE_BRAIN to `off`, so that the
   --  session of the model has no brain and is not recorded.
   function Ask
     (Runner  : in out Process_Runner.Runner'Class;
      Root    : String;
      Harness : Asked_Harness;
      Prompt  : String) return Reply;

end Synapse.Brain.Agents.Models;
