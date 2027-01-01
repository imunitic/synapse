with Ada.Directories;

with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Git_Identity;
with Synapse.Adapters.Work_Dirs;
with Synapse.Core.Node_Query;
with Synapse.Harness.Registry;
with Synapse.Ports.Variables;

package body Synapse.Hooks.Common is

   use type Ada.Directories.File_Kind;

   function Read
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind)
      return Payload
   is
      Text    : constant String := Env.Console.Read_Stdin;
      Dialect : constant Synapse.Ports.Hook_Dialect.Dialect'Class :=
        Synapse.Harness.Registry.Dialect_For (Harness);
   begin
      return
        (Text    => To_Unbounded_String (Text),
         Said    => Dialect.Read (Text),
         Dialect => Dialect_Holders.To_Holder (Dialect));
   end Read;

   function Event (P : Payload) return Hook_Event is (P.Said);

   function Vault (Env : Environment) return Maybe_Text is
      Dir : constant Maybe_Text :=
        Adapters.Conf_Files.Vault_Dir (Env.Vars.all);
   begin
      if Dir.Found and then Ada.Directories.Exists (To_String (Dir.Value))
        and then Ada.Directories.Kind (To_String (Dir.Value)) =
          Ada.Directories.Directory
      then
         return Dir;
      end if;
      return (Found => False);
   exception
      when others =>
         return (Found => False);
   end Vault;

   function Non_Empty (Env : Environment; Name : String) return Maybe_Text is
      Got : constant Ports.Variables.Maybe_Value := Env.Vars.Get (Name);
   begin
      if Got.Found and then Length (Got.Value) > 0 then
         return (Found => True, Value => Got.Value);
      end if;
      return (Found => False);
   end Non_Empty;

   function Resolve_Namespace
     (Env : Environment; Cwd : String) return Maybe_Namespace
   is
      Key    : constant Maybe_Text := Non_Empty (Env, "SYNAPSE_NAMESPACE");
      Root   : constant Maybe_Text := Non_Empty (Env, "SYNAPSE_REPO_ROOT");
      Branch : constant Maybe_Text := Non_Empty (Env, "SYNAPSE_BRANCH");
   begin
      if Key.Found and then Root.Found and then Branch.Found then
         --  An empty remote is a real configuration and not an absence.
         declare
            Remote : constant Ports.Variables.Maybe_Value :=
              Env.Vars.Get ("SYNAPSE_REMOTE");
         begin
            return
              (Found => True,
               Value =>
                 (Key    => Key.Value, Repo_Root => Root.Value,
                  Branch => Branch.Value,
                  Remote =>
                    (if Remote.Found then Remote.Value
                     else Null_Unbounded_String)));
         end;
      end if;
      declare
         Id : constant Core.Identity.Resolved :=
           Adapters.Git_Identity.Resolve (Cwd);
      begin
         return
           (Found => True,
            Value =>
              (Key    => Id.Key, Repo_Root => Id.Where.Repo_Root,
               Branch => Id.Branch_Key, Remote => Id.Remote));
      end;
   exception
      when others =>
         return (Found => False);
   end Resolve_Namespace;

   function Work_Dir (Env : Environment; Key : String) return Maybe_Text is
      Where : constant String :=
        Synapse.Adapters.Work_Dirs.Of_Namespace (Env.Vars.all, Key);
   begin
      if Where = "" then
         return (Found => False);
      end if;
      return (Found => True, Value => To_Unbounded_String (Where));
   end Work_Dir;

   function Index_Agrees (Index_Text : String; Ns : Namespace) return Boolean
   is
      Remote : constant Core.Node_Query.Maybe_Text :=
        Core.Node_Query.Field (Index_Text, "remote");
      Branch : constant Core.Node_Query.Maybe_Text :=
        Core.Node_Query.Field (Index_Text, "branch");
   begin
      return
        Remote.Found and then Length (Remote.Value) > 0
        and then Remote.Value = Ns.Remote and then Branch.Found
        and then Length (Branch.Value) > 0 and then Branch.Value = Ns.Branch;
   end Index_Agrees;

   function Namespace_Matches (Vault : String; Ns : Namespace) return Boolean
   is
   begin
      return
        Index_Agrees
          (Adapters.File_Bytes.Read
             (Vault & "/synapse/" & To_String (Ns.Key) & "/Index.md",
              64 * 1_024 * 1_024),
           Ns);
   exception
      when others =>
         return False;
   end Namespace_Matches;

   procedure Emit_Context
     (Env : Environment; To : in out Payload; Event_Name, Text : String) is
   begin
      if Text'Length = 0 then
         return;
      end if;
      Say
        (Env,
         To.Dialect.Reference.Context
           (To_String (To.Text), Event_Name, Text));
   end Emit_Context;

   procedure Emit_Denial
     (Env : Environment; To : in out Payload; Reason : String) is
   begin
      Say (Env, To.Dialect.Reference.Refusal (To_String (To.Text), Reason));
   end Emit_Denial;

   function Synapse_Program (Env : Environment) return String is
      Argv0 : constant String := To_String (Env.Argv0);
   begin
      for I in reverse Argv0'Range loop
         if Argv0 (I) = '/' then
            declare
               Beside : constant String :=
                 (if I = Argv0'First then "" else Argv0 (Argv0'First .. I - 1))
                 & "/synapse";
            begin
               if Ada.Directories.Exists (Beside) then
                  return Beside;
               end if;
            end;
            exit;
         end if;
      end loop;
      return "synapse";
   end Synapse_Program;

end Synapse.Hooks.Common;
