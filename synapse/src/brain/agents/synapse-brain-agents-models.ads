with Ada.Strings.Unbounded;

with Synapse.Brain.Store;
with Synapse.Core.Text_Lists;
with Synapse.Ports.Process_Runner;

--  One question to a model, through the harness that is there: its own
--  default model, in a session of its own that has no tools.

package Synapse.Brain.Agents.Models is

   --  What runs the harness.
   package Process_Runner renames Synapse.Ports.Process_Runner;

   --  The harnesses that can be asked.
   subtype Asked_Harness is Harness_Kind range Claude .. Opencode;

   --  The most bytes of a prompt. OpenCode takes it as an argument, and Linux
   --  allows an argument 128 KB.
   Largest_Prompt : constant := 100 * 1_024;

   --  What OPENCODE_CONFIG_CONTENT has to be when OpenCode is asked. It has
   --  no option that takes the tools away, so every permission is denied.
   --  Whoever calls Ask sets it, and SYNAPSE_BRAIN to `off`, so that the
   --  session of the model has no brain and is not recorded.
   Opencode_Settings : constant String := "{""permission"":{""*"":""deny""}}";

   --  A program to run and what it is given.
   type Call is record
      Program   : Ada.Strings.Unbounded.Unbounded_String;
      Arguments : Core.Text_Lists.Vector;

      --  Empty when the prompt is an argument.
      Input     : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  The command that asks Prompt. Codex has no option that leaves out all
   --  MCP servers and still takes the person's model, so each one is switched
   --  off by its name: Servers are those of Servers_In. The others need none.
   function Command_For
     (Harness : Asked_Harness;
      Prompt  : String;
      Servers : Core.Text_Lists.Vector :=
        Core.Text_Lists.Vectors.Empty_Vector) return Call
   with Pre => Prompt'Length <= Largest_Prompt;

   --  The command that lists the MCP servers Codex would start. It has to run
   --  in the folder of the question, because a project can have its own.
   function Server_List return Call;

   --  The MCP servers Codex would start, when their list could be read.
   type Maybe_Servers (Found : Boolean := False) is record
      case Found is
         when True =>
            Names : Core.Text_Lists.Vector;

         when False =>
            null;
      end case;
   end record;

   --  The names in Output, what Server_List printed; nothing when it is not
   --  such a list.
   function Servers_In (Output : String) return Maybe_Servers;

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

   --  What Ended, the process of Command_For, came to. Prompt_Bytes is the
   --  length of its prompt: when the harness reports no usage, Tokens is a
   --  quarter of the bytes of prompt and answer.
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
   --  tokens. So is Codex when its MCP servers cannot be listed: it is not
   --  asked with tools.
   function Ask
     (Runner  : in out Process_Runner.Runner'Class;
      Root    : String;
      Harness : Asked_Harness;
      Prompt  : String) return Reply;

end Synapse.Brain.Agents.Models;
