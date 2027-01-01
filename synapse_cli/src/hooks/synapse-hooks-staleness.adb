with Ada.Directories;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Adapters.Docstring_Cache;
with Synapse.Adapters.File_Bytes;
with Synapse.Commands.Style_Rubric;
with Synapse.Core.Comment_Style_Rules;
with Synapse.Core.Hashing;
with Synapse.Core.Line_Slice;
with Synapse.Core.Verify;

package body Synapse.Hooks.Staleness is

   use Ada.Strings.Unbounded;

   package Docs renames Synapse.Adapters.Docstring_Cache;
   package Verify renames Synapse.Core.Verify;
   package Slicing renames Synapse.Core.Line_Slice;

   use type Docs.Issue;
   use type Ada.Directories.File_Kind;
   use type Core.Hashing.Digest;

   LF : constant Character := Character'Val (10);

   Largest : constant := 256 * 1_024 * 1_024;

   function Read_Or_None (Path : String) return Common.Maybe_Text is
   begin
      if not Ada.Directories.Exists (Path) then
         return (Found => False);
      end if;
      return
        (Found => True,
         Value =>
           To_Unbounded_String (Adapters.File_Bytes.Read (Path, Largest)));
   exception
      when others =>
         return (Found => False);
   end Read_Or_None;

   function Lines_Of
     (Content : String; First, Last : Natural; Cut : out Boolean) return String
   is
      Bounds : constant Slicing.Maybe_Bounds :=
        Slicing.Bounds (Content, First, Last);
   begin
      Cut := Bounds.Found;
      return
        (if Bounds.Found then Content (Bounds.Value.From .. Bounds.Value.To)
         else "");
   end Lines_Of;

   function Hex_Of (Item : Core.Hashing.Digest) return String is
      Digits_Of : constant String := "0123456789abcdef";
      Result    : String (1 .. 64);
   begin
      for I in Item'Range loop
         Result (2 * I - 1) := Digits_Of (Digits_Of'First + Item (I) / 16);
         Result (2 * I)     := Digits_Of (Digits_Of'First + Item (I) mod 16);
      end loop;
      return Result;
   end Hex_Of;

   ---------------------------------------------------------------------------
   --  Tier 1 of docstring staleness
   ---------------------------------------------------------------------------

   --  Whether the content at the stored range no longer hashes to Want: checked
   --  at the range first, then wherever the same lines went, in case they only
   --  shifted. True only when neither finds a match.
   function Range_Changed
     (Content : String; First, Last : Natural; Want : Core.Hashing.Digest)
      return Boolean
   is
      Cut     : Boolean;
      Current : constant String := Lines_Of (Content, First, Last, Cut);
   begin
      if Cut and then Core.Hashing.Sha256_Raw (Current) = Want then
         return False;
      end if;
      if Last < First or else First = 0 then
         return True;
      end if;
      return
        not Verify.Find_Moved (Content, Last - First + 1, Hex_Of (Want)).Found;
   end Range_Changed;

   function Check_Docstrings
     (Env : Environment; Work, Rel, File : String) return Common.Maybe_Text
   is
      Cache : Docs.Cache;
   begin
      if not Docs.Enabled (Env.Vars.all) then
         return (Found => False);
      end if;
      Docs.Open (Cache, Work & "/_docstring_index.bin");
      --  An index that cannot be read is silence too.
      if Docs.Discarded (Cache) /= Docs.None then
         return (Found => False);
      end if;
      declare
         Entries  : constant Docs.File_Entry_Vectors.Vector :=
           Docs.Entries_For_Path (Cache, Rel);
         Source   : constant Common.Maybe_Text := Read_Or_None (File);
         Findings : Unbounded_String;
      begin
         if Entries.Is_Empty or else not Source.Found then
            return (Found => False);
         end if;
         declare
            Content : constant String := To_String (Source.Value);
         begin
            for E of Entries loop
               declare
                  Doc_Changed  : constant Boolean :=
                    Range_Changed
                      (Content, E.Which.Docstring_Start, E.Which.Docstring_End,
                       E.Which.Docstring_Hash);
                  Decl_Changed : constant Boolean :=
                    Range_Changed
                      (Content, E.Which.Decl_Start, E.Which.Decl_End,
                       E.Which.Decl_Hash);
               begin
                  if Doc_Changed or else Decl_Changed then
                     Append
                       (Findings,
                        "- `" & To_String (E.Name) & "` (" &
                        To_String (E.Kind) & "): " &
                        (if Doc_Changed and then Decl_Changed then
                           "the docstring and the declaration both"
                         elsif Doc_Changed then "the docstring"
                         else "the declaration") &
                        " changed since last checked" & LF);
                     declare
                        Cut     : Boolean;
                        Current : constant String :=
                          Lines_Of
                            (Content, E.Which.Docstring_Start,
                             E.Which.Docstring_End, Cut);
                     begin
                        if Cut then
                           declare
                              Phrase : constant String :=
                                Core.Comment_Style_Rules
                                  .Historian_Plague_Phrase
                                  (Current);
                           begin
                              if Phrase /= "" then
                                 Append
                                   (Findings,
                                    "  historian-plague tell: """ & Phrase &
                                    """" & LF);
                              end if;
                           end;
                        end if;
                     end;
                  end if;
               end;
            end loop;
         end;
         if Length (Findings) = 0 then
            return (Found => False);
         end if;
         declare
            Rubric : constant String  := Commands.Style_Rubric.Text (Env);
            Text   : Unbounded_String :=
              To_Unbounded_String
                ("Docstring staleness: these declarations' docstrings or " &
                 "bodies changed since they were last checked:" & LF) &
              Findings;
         begin
            if Rubric /= "" then
               Append
                 (Text,
                  LF & "Style rubric to judge the affected docstring(s) " &
                  "against:" & LF & Rubric);
            end if;
            return (Found => True, Value => Text);
         end;
      end;
   exception
      when others =>
         return (Found => False);
   end Check_Docstrings;

   ---------------------------------------------------------------------------
   --  The edit
   ---------------------------------------------------------------------------

   --  The physical path of the file's directory, plus its name: the root of
   --  the namespace is already resolved through symlinks and the path a tool
   --  reports may not be.
   function Real_Path (Path : String) return String is
      Slash : Natural := 0;
   begin
      for I in reverse Path'Range loop
         if Path (I) in '/' | GNAT.OS_Lib.Directory_Separator then
            Slash := I;
            exit;
         end if;
      end loop;
      declare
         Dir      : constant String :=
           (if Slash = 0 then "." elsif Slash = Path'First then "/"
            else Path (Path'First .. Slash - 1));
         Base     : constant String :=
           (if Slash = 0 then Path else Path (Slash + 1 .. Path'Last));
         Resolved : constant String :=
           Adapters.File_Bytes.Slashed
             (GNAT.OS_Lib.Normalize_Pathname
                (Dir, Resolve_Links => True, Case_Sensitive => True));
      begin
         return
           (if Resolved = "" then Path elsif Resolved = "/" then "/" & Base
            else Resolved & "/" & Base);
      end;
   exception
      when others =>
         return Path;
   end Real_Path;

   function Build
     (Env : Environment; Raw_File : String) return Common.Maybe_Text
   is
      Slash : Natural := 0;
   begin
      for I in reverse Raw_File'Range loop
         if Raw_File (I) in '/' | GNAT.OS_Lib.Directory_Separator then
            Slash := I;
            exit;
         end if;
      end loop;
      declare
         --  From the edited file's directory and not the working one: the two
         --  need not be in the same repository.
         Found_Ns : constant Common.Maybe_Namespace :=
           Common.Resolve_Namespace
             (Env,
              (if Slash = 0 then "." elsif Slash = Raw_File'First then "/"
               else Raw_File (Raw_File'First .. Slash - 1)));
      begin
         if not Found_Ns.Found then
            return (Found => False);
         end if;
         --  A delete has nothing to hash.
         if not Ada.Directories.Exists (Raw_File)
           or else Ada.Directories.Kind (Raw_File) /=
             Ada.Directories.Ordinary_File
         then
            return (Found => False);
         end if;
         declare
            Ns     : Common.Namespace renames Found_Ns.Value;
            File   : constant String := Real_Path (Raw_File);
            Prefix : constant String := To_String (Ns.Repo_Root) & "/";
         begin
            if File'Length <= Prefix'Length
              or else File (File'First .. File'First + Prefix'Length - 1) /=
                Prefix
            then
               return (Found => False);
            end if;
            declare
               Rel  : constant String            :=
                 File (File'First + Prefix'Length .. File'Last);
               Work : constant Common.Maybe_Text :=
                 Common.Work_Dir (Env, To_String (Ns.Key));
            begin
               if not Work.Found then
                  return (Found => False);
               end if;
               return
                 Check_Docstrings (Env, To_String (Work.Value), Rel, File);
            end;
         end;
      end;
   exception
      when others =>
         return (Found => False);
   end Build;

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Payload : Common.Payload            := Common.Read (Env, Harness);
      File    : constant Unbounded_String :=
        Common.Event (Payload).Edited_File;
   begin
      if Length (File) = 0 then
         return;
      end if;
      declare
         Text : constant Common.Maybe_Text :=
           Build (Env, To_String (File));
      begin
         if Text.Found then
            Common.Emit_Context
              (Env, Payload, "PostToolUse", To_String (Text.Value));
         end if;
      end;
   end Run;

end Synapse.Hooks.Staleness;
