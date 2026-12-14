with Ada.Strings.Unbounded;

with Synapse.Adapters.Disk_Repo_Reader;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Enumerate;
with Synapse.Commands.Graph_Support;
with Synapse.Core.Decimal_Image;
with Synapse.Core.Deps;
with Synapse.Core.Namespace;

package body Synapse.Commands.Declared is

   use Ada.Strings.Unbounded;
   use type Enumerate.Listing_Failure;

   package Support renames Synapse.Commands.Graph_Support;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   type Kind is (Dependencies, Namespaces);

   function Prog (Which : Kind) return String is
     (if Which = Dependencies then "synapse-build-deps"
      else "synapse-build-namespaces");

   function Usage_Text (Which : Kind) return String is
     ("usage: synapse " &
      (if Which = Dependencies then "build-deps" else "build-namespaces") &
      " [--repo <path>] [--out <path>]" & LF & LF &
      "  --repo   the checkout to scan. Default: the one containing $PWD." &
      LF & "  --out    where to write the index. Default <work dir>/" &
      (if Which = Dependencies then "_deps.tsv." else "_namespaces.tsv.") &
      LF);

   --  The rules of Which. False after saying nothing: the caller says why.
   procedure Load_Rules
     (Env :     Environment; Which : Kind; Rules : out Core.Namespace.Registry;
      Ok  : out Boolean)
   is
   begin
      Support.Load_Rule_Registry
        (Env,
         (if Which = Dependencies then "SYNAPSE_DEPENDENCY_RULES_CONF"
          else "SYNAPSE_NAMESPACE_RULES_CONF"),
         (if Which = Dependencies then "synapse-dependency-rules.conf"
          else "synapse-namespace-rules.conf"),
         Rules, Ok);
   end Load_Rules;

   --  The declarations of Which for Paths. Ok is False, with Result empty,
   --  when the rules cannot be read; the caller says why.
   procedure Collect
     (Env    :     Environment; Root : String; Paths : Lists.Vector;
      Which  :     Kind; Result : out Core.Links.Path_Sets.Map;
      Ok     : out Boolean)
   is
      Rules  : Core.Namespace.Registry;
      Reader : Adapters.Disk_Repo_Reader.Reader :=
        Adapters.Disk_Repo_Reader.Create (Root);

      procedure Add (Path, Value : String) is
         Position : constant Core.Links.Path_Sets.Cursor :=
           Result.Find (Path);
      begin
         if Core.Links.Path_Sets.Has_Element (Position) then
            Result.Reference (Position).Include (Value);
         else
            declare
               One : Lists.Set;
            begin
               One.Insert (Value);
               Result.Insert (Path, One);
            end;
         end if;
      end Add;
   begin
      Result.Clear;
      Load_Rules (Env, Which, Rules, Ok);
      if not Ok then
         return;
      end if;
      if Which = Dependencies then
         for Row of Core.Deps.Compute (Reader, Paths, Rules) loop
            Add (To_String (Row.Path), To_String (Row.Library));
         end loop;
      else
         for Row of Core.Namespace.Compute_Per_File (Reader, Paths, Rules) loop
            Add (To_String (Row.Path), To_String (Row.Namespace));
         end loop;
      end if;
   end Collect;

   function Collected
     (Env : Environment; Repo_Root : String; Paths : Lists.Vector;
      Which : Kind) return Core.Links.Path_Sets.Map
   is
      Result : Core.Links.Path_Sets.Map;
      Ok     : Boolean;
   begin
      Collect (Env, Repo_Root, Paths, Which, Result, Ok);
      return Result;
   end Collected;

   function Namespaces
     (Env : Environment; Repo_Root : String; Paths : Lists.Vector)
      return Core.Links.Path_Sets.Map is
     (Collected (Env, Repo_Root, Paths, Namespaces));

   function Deps
     (Env : Environment; Repo_Root : String; Paths : Lists.Vector)
      return Core.Links.Path_Sets.Map is
     (Collected (Env, Repo_Root, Paths, Dependencies));

   function Run_Kind
     (Env : Environment; Args : Lists.Vector; Which : Kind) return Exit_Code
   is
      Repo, Out_Path      : Unbounded_String;
      Have_Repo, Have_Out : Boolean  := False;
      I                   : Positive := 1;
   begin
      while I <= Natural (Args.Length) loop
         declare
            Arg   : constant String := To_String (Args (I));
            Value : Unbounded_String;
            Found : Boolean;
         begin
            if Cli_Args.Is_Help (Arg) then
               Complain (Env, Usage_Text (Which));
               return 0;
            elsif Arg in "--repo" | "--out" then
               Cli_Args.Take_Value (Args, I, Value, Found);
               if not Found then
                  return Usage_Error (Env, Usage_Text (Which));
               end if;
               if Arg = "--repo" then
                  Repo      := Value;
                  Have_Repo := True;
               else
                  Out_Path := Value;
                  Have_Out := True;
               end if;
            else
               return Usage_Error (Env, Usage_Text (Which));
            end if;
         end;
         I := I + 1;
      end loop;

      declare
         Root : constant String :=
           Support.Repo_Root
             (Env, (if Have_Repo then To_String (Repo) else ""));
      begin
         if Root = "" then
            Complain (Env, Prog (Which) & ": not inside a git repo" & LF);
            return 1;
         end if;
         if not Env.Vars.Get ("HOME").Found then
            return 1;
         end if;
         declare
            Ok      : Boolean;
            Target  : Unbounded_String := Out_Path;
            Tracked : Lists.Vector;
            Failure : Enumerate.Listing_Failure;
            Found   : Core.Links.Path_Sets.Map;
            Probe   : Core.Namespace.Registry;
         begin
            Load_Rules (Env, Which, Probe, Ok);
            if not Ok then
               Complain
                 (Env,
                  Prog (Which) & ": cannot read the " &
                  (if Which = Dependencies then "dependency"
                   else "namespace") &
                  "-rules registry" & LF);
               return 1;
            end if;
            if not Have_Out then
               declare
                  Work : constant Support.Maybe_Path :=
                    Support.Work_Dir (Env, Prog (Which), Root);
               begin
                  if not Work.Found then
                     return 1;
                  end if;
                  Target :=
                    Work.Value &
                    (if Which = Dependencies then "/_deps.tsv"
                     else "/_namespaces.tsv");
               end;
            end if;
            Enumerate.Tracked_Files (Env, Root, Tracked, Failure);
            if Failure = Enumerate.Git_Failed then
               Complain
                 (Env, Prog (Which) & ": git ls-files failed in " & Root & LF);
               return 1;
            elsif Failure = Enumerate.Grep_Failed then
               Complain (Env, Prog (Which) & ": grep failed" & LF);
               return 1;
            end if;

            Found :=
              (if Which = Dependencies then Deps (Env, Root, Tracked)
               else Namespaces (Env, Root, Tracked));
            declare
               Out_Text : Unbounded_String;
               Count    : Natural := 0;
            begin
               for Position in Found.Iterate loop
                  for Value of Found (Position) loop
                     Append
                       (Out_Text,
                        Core.Links.Path_Sets.Key (Position) & HT & Value & LF);
                     Count := Count + 1;
                  end loop;
               end loop;
               Support.Write_File (To_String (Target), To_String (Out_Text));
               Complain
                 (Env,
                  Prog (Which) & ": " & Core.Decimal_Image.Image (Count) &
                  (if Which = Dependencies then " edge(s) -> "
                   else " row(s) -> ") &
                  To_String (Target) & LF);
               return 0;
            end;
         end;
      end;
   end Run_Kind;

   function Run_Deps
     (Env : Environment; Args : Lists.Vector) return Exit_Code is
     (Run_Kind (Env, Args, Dependencies));

   function Run_Namespaces
     (Env : Environment; Args : Lists.Vector) return Exit_Code is
     (Run_Kind (Env, Args, Namespaces));

end Synapse.Commands.Declared;
