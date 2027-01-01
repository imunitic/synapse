with Ada.Containers.Indefinite_Holders;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Hook_Payloads;
with Synapse.Brain.Agents;
with Synapse.Core.Identity;
with Synapse.Core.Optional_Text;
with Synapse.Ports.Hook_Dialect;

--  What the hooks share: the payload on standard input and the answer to it,
--  the vault and the namespace.
package Synapse.Hooks.Common is

   use Ada.Strings.Unbounded;

   --  A text, or none.
   subtype Maybe_Text is Synapse.Core.Optional_Text.Option;

   subtype Hook_Event is Synapse.Ports.Hook_Dialect.Hook_Event;

   --  The payload on standard input, and the dialect of the harness that
   --  sent it.
   type Payload is private;

   --  Reads standard input as Harness writes it.
   function Read
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind)
      return Payload;

   --  What the payload says. A payload that changes shape degrades to the
   --  hook doing nothing: every field is optional and every absent one is an
   --  early exit.
   function Event (P : Payload) return Hook_Event;

   --  A shell command and what came of it.
   type Tool_Result is record
      Command : Unbounded_String;

      --  Output and error together.
      Text    : Unbounded_String;

      Failed  : Boolean := False;
   end record;

   --  The vault directory when it is configured and is a directory.
   function Vault (Env : Environment) return Maybe_Text;

   --  A checkout's namespace: `{repo}@{branch}`, its root, branch and
   --  remote.
   type Namespace is record
      Key       : Unbounded_String;
      Repo_Root : Unbounded_String;
      Branch    : Unbounded_String;
      Remote    : Unbounded_String;
   end record;

   --  A Namespace, or none.
   type Maybe_Namespace (Found : Boolean := False) is record
      case Found is
         when True =>
            Value : Namespace;

         when False =>
            null;
      end case;
   end record;

   --  From the environment when all of `SYNAPSE_NAMESPACE`,
   --  `SYNAPSE_REPO_ROOT` and `SYNAPSE_BRANCH` are set, so a second
   --  resolution cannot disagree with the first; otherwise asked of git for
   --  the repository containing Cwd. A detached head or no repository is an
   --  ordinary state and none.
   function Resolve_Namespace
     (Env : Environment; Cwd : String) return Maybe_Namespace;

   --  The namespace's folder in the work directory root, which
   --  `SYNAPSE_WORK_DIR` names or else is under the home's cache; none without
   --  either.
   function Work_Dir (Env : Environment; Key : String) return Maybe_Text;

   --  Whether the namespace's index names this repository and this branch.
   --  A field that is absent is a mismatch and not a match of empty against
   --  empty: absent provenance is not permission to write.
   function Index_Agrees (Index_Text : String; Ns : Namespace) return Boolean;

   --  Index_Agrees for the `Index.md` of Ns in Vault; False when it cannot be
   --  read.
   function Namespace_Matches (Vault : String; Ns : Namespace) return Boolean;

   --  Gives Text to the agent, in the harness's shape, on standard output.
   --  Context and not a block: it is for the next turn and no reason to stop.
   --  Nothing for an empty text.
   procedure Emit_Context
     (Env : Environment; To : in out Payload; Event_Name, Text : String);

   --  Stops the command a PreToolUse hook was asked about, with Reason, which
   --  the agent reads.
   procedure Emit_Denial
     (Env : Environment; To : in out Payload; Reason : String);

   --  The `synapse` beside this program, else the one on `PATH`: a hook
   --  installed with its own binaries runs the `synapse` it shipped with.
   function Synapse_Program (Env : Environment) return String;

   --  A JSON string literal.
   function Json_String (Text : String) return String renames
     Synapse.Adapters.Hook_Payloads.Json_String;

private

   package Dialect_Holders is new Ada.Containers.Indefinite_Holders
     (Synapse.Ports.Hook_Dialect.Dialect'Class,
      Synapse.Ports.Hook_Dialect."=");

   type Payload is record
      Text    : Unbounded_String;
      Said    : Hook_Event;
      Dialect : Dialect_Holders.Holder;
   end record;

end Synapse.Hooks.Common;
