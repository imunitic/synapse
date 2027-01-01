with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Json_Lines;
with Synapse.Core.Text_Lists;

--  How one harness is asked one question of a model.

package Synapse.Brain.Agents.Model_Callers is

   --  A program to run and what it is given.
   type Call is record
      Program   : Ada.Strings.Unbounded.Unbounded_String;
      Arguments : Core.Text_Lists.Vector;

      --  Empty when the program reads nothing.
      Input     : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   type Maybe_Call (Found : Boolean := False) is record
      case Found is
         when True =>
            Made : Call;

         when False =>
            null;
      end case;
   end record;

   --  A variable of the environment.
   type Variable is record
      Name  : Ada.Strings.Unbounded.Unbounded_String;
      Value : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   package Variable_Vectors is new Ada.Containers.Vectors (Positive, Variable);

   --  What the output of a harness says.
   type Said is record
      Answer   : Ada.Strings.Unbounded.Unbounded_String;

      --  The harness reported a failure, and in what words.
      Failed   : Boolean := False;
      Problem  : Ada.Strings.Unbounded.Unbounded_String;

      --  It gave the status of too many requests.
      Refused  : Boolean := False;

      --  Whether it reported a usage, and which.
      Reported : Boolean := False;
      Tokens   : Natural := 0;
   end record;

   Too_Many_Requests : constant := 429;

   --  The member Key of Item as a count; 0 when it is none.
   function Number
     (Item : Json_Lines.JSON.Value; Key : String) return Natural;

   --  Adds Tokens to the usage that Result reports.
   procedure Count_In (Result : in out Said; Tokens : Natural);

   type Caller is interface;

   --  What the environment of the session has to hold.
   function Environment
     (Item : Caller) return Variable_Vectors.Vector is abstract;

   --  The command to run before the question, in its folder.
   function First_Command (Item : Caller) return Maybe_Call is abstract;

   --  The command that asks Prompt. First_Output is what First_Command
   --  printed, "" without one; nothing when that is not what it has to be.
   function Command_For
     (Item : Caller; Prompt, First_Output : String)
      return Maybe_Call is abstract;

   --  Why there is no question when First_Command gives nothing to use.
   function First_Command_Problem (Item : Caller) return String is abstract;

   --  What Output, what the command of Command_For printed, says.
   function Read (Item : Caller; Output : String) return Said is abstract;

end Synapse.Brain.Agents.Model_Callers;
