with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Core.JSON;
with Synapse.Pipeline.Harnesses;

package body Synapse.Pipeline.Commands.Requirements is

   use Ada.Strings.Unbounded;

   package Process_Runner renames Synapse.Ports.Process_Runner;

   LF : constant Character := Character'Val (10);
   CR : constant Character := Character'Val (13);

   --  The program of a harness, which is also how an export writes the
   --  harness.
   function Program_Of (Kind : Harnesses.Harness_Kind) return String is
     (Ada.Characters.Handling.To_Lower (Harnesses.Name_Of (Kind)));

   --  Text in double quotes, with control characters escaped: what an export
   --  from somewhere else says may not break a line or reach a terminal as
   --  it is.
   function Quoted (Text : String) return String is
     (Synapse.Core.JSON.To_String (Synapse.Core.JSON.Make_String (Text)));

   --  The parts of Text between separators that are not empty.
   function Parts (Text : String; Separator : Character) return Lists.Vector
   is
      Result : Lists.Vector;
      Start  : Positive := Text'First;
   begin
      for I in Text'First .. Text'Last + 1 loop
         if I > Text'Last or else Text (I) = Separator then
            if I > Start then
               Result.Append (To_Unbounded_String (Text (Start .. I - 1)));
            end if;
            Start := I + 1;
         end if;
      end loop;
      return Result;
   end Parts;

   --  The parts of the variable called Name; none when it is not set.
   function Setting
     (Env : Environment; Name : String; Separator : Character)
      return Lists.Vector
   is
      Found : constant Synapse.Ports.Variables.Maybe_Value :=
        Env.Vars.Get (Name);
   begin
      return
        (if Found.Found then Parts (To_String (Found.Value), Separator)
         else Lists.Vectors.Empty_Vector);
   end Setting;

   --  Whether a directory of PATH has Program, as it is or with an extension
   --  of PATHEXT, which Windows sets.
   function Is_Installed (Env : Environment; Program : String) return Boolean
   is
      Extensions : constant Lists.Vector := Setting (Env, "PATHEXT", ';');
   begin
      for Directory of Setting (Env, "PATH", GNAT.OS_Lib.Path_Separator) loop
         declare
            Path : constant String := To_String (Directory) & "/" & Program;
         begin
            if Env.Files.Is_File (Path)
              or else (for some Extension of Extensions =>
                         Env.Files.Is_File (Path & To_String (Extension)))
            then
               return True;
            end if;
         end;
      end loop;
      return False;
   end Is_Installed;

   --  The models OpenCode lists. Done is False when it is not installed or
   --  cannot say.
   procedure List_Opencode_Models
     (Env : Environment; Models : out Lists.Set; Done : out Boolean)
   is
      Program : constant String := Program_Of (Harnesses.Opencode);
      Args    : Lists.Vector;
   begin
      Models := Lists.Sets.Empty_Set;
      Done := False;
      if not Is_Installed (Env, Program) then
         return;
      end if;
      Args.Append (To_Unbounded_String ("models"));
      declare
         Ended : constant Process_Runner.Result :=
           Env.Runner.Run (Program, Args, (others => <>));
      begin
         if Process_Runner.Succeeded (Ended) then
            for Line of Parts (To_String (Ended.Output), LF) loop
               Models.Include
                 (To_String
                    (if Element (Line, Length (Line)) = CR
                     then Head (Line, Length (Line) - 1)
                     else Line));
            end loop;
            Done := True;
         end if;
      end;
   exception
      when Process_Runner.Process_Failure =>
         Done := False;
   end List_Opencode_Models;

   --  Items in alphabetical order and once, since an export from somewhere
   --  else may repeat one.
   function To_Set (Items : Lists.Vector) return Lists.Set is
   begin
      return Result : Lists.Set do
         for Item of Items loop
            Result.Include (To_String (Item));
         end loop;
      end return;
   end To_Set;

   function Warnings
     (Env : Environment; Item : Exports.Export) return Lists.Vector
   is
      Result : Lists.Vector;

      procedure Warn (Text : String) is
      begin
         Result.Append (To_Unbounded_String (Text));
      end Warn;

      procedure Check_Harness (Name : String) is
      begin
         if not (for some Kind in Harnesses.Harness_Kind =>
                   Program_Of (Kind) = Name)
         then
            Warn
              (Quoted (Name)
               & " is not a harness known here, and the pipeline uses it");
         elsif not Is_Installed (Env, Name) then
            Warn (Name & " is not installed here, and the pipeline uses it");
         end if;
      end Check_Harness;

      procedure Check_Models (Models : Lists.Set) is
         function Is_Opencode (Model : String) return Boolean is
           (Ada.Strings.Fixed.Index (Model, "/") > 0);

         Listed    : Lists.Set;
         Can_List  : Boolean := False;
         Unchecked : Unbounded_String;
      begin
         if (for some Model of Models => Is_Opencode (Model)) then
            List_Opencode_Models (Env, Listed, Can_List);
         end if;
         for Model of Models loop
            if not (Can_List and then Is_Opencode (Model)) then
               Append
                 (Unchecked,
                  (if Length (Unchecked) = 0 then "" else ", ")
                  & Quoted (Model));
            elsif not Listed.Contains (Model) then
               Warn
                 ("opencode does not list the model " & Quoted (Model)
                  & " here, and the pipeline uses it");
            end if;
         end loop;
         if Length (Unchecked) > 0 then
            Warn
              ("these models could not be checked here: "
               & To_String (Unchecked));
         end if;
      end Check_Models;
   begin
      for Name of To_Set (Item.Harnesses) loop
         Check_Harness (Name);
      end loop;
      Check_Models (To_Set (Item.Models));
      Warn
        ("prompts may rely on skills that have to be installed here; they "
         & "cannot be found reliably, so read the prompts");
      return Result;
   end Warnings;

end Synapse.Pipeline.Commands.Requirements;
