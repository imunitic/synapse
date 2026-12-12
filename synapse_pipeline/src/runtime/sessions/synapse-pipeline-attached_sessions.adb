package body Synapse.Pipeline.Attached_Sessions is

   use Ada.Strings.Unbounded;

   package Interactive renames Interactive_Harnesses;

   --  How long the command that prints a transcript may take.
   Export_Seconds : constant := 30;

   --  The whole transcript of Handle as far as it is written, empty when
   --  there is none yet or it cannot be read. It is read whole, since the
   --  count of finished turns is over all of it.
   function Transcript_Of
     (Files   : File_System.File_System'Class;
      Process : access Session_Process.Process'Class;
      Adapter : Interactive.Interactive'Class;
      Handle  : Interactive.Session_Handle) return String
   is
      Source : constant Interactive.Transcript_Source :=
        Adapter.Locate (Handle, Files);
   begin
      case Source.Kind is
         when Interactive.Not_Yet =>
            return "";
         when Interactive.From_File =>
            declare
               Read : constant File_System.Maybe_Content :=
                 Files.Read_All (To_String (Source.Path));
            begin
               return (if Read.Found then To_String (Read.Value) else "");
            end;
         when Interactive.From_Command =>
            if Process = null then
               return "";
            end if;
            declare
               Asked : Session_Process.Process_Request;
               Ended : Session_Process.Process_Outcome;
            begin
               Asked.Program := Source.Run.Program;
               Asked.Arguments := Source.Run.Arguments;
               Asked.Environment := Source.Run.Environment;
               Asked.Timeout_Seconds := Export_Seconds;
               Ended := Process.Run (Asked);
               return (if Ended.Started and then Ended.Exit_Code = 0
                       then To_String (Ended.Output) else "");
            end;
      end case;
   end Transcript_Of;

   function Finished_Turns
     (Files   : File_System.File_System'Class;
      Process : access Session_Process.Process'Class;
      Harness : Harnesses.Harness_Kind;
      Handle  : Interactive_Harnesses.Session_Handle) return Natural
   is
      Adapter : constant access constant Interactive.Interactive'Class :=
        Interactive.For_Harness (Harness);
   begin
      if Adapter = null then
         return 0;
      end if;
      return Adapter.Read_Turns
        (Transcript_Of (Files, Process, Adapter.all, Handle)).Finished_Turns;
   end Finished_Turns;

   function Watch
     (Files        : File_System.File_System'Class;
      Process      : access Session_Process.Process'Class;
      Harness      : Harnesses.Harness_Kind;
      Handle       : Interactive_Harnesses.Session_Handle;
      Turns_Before : Natural;
      Stop         : not null access function return Boolean;
      Poll         : Duration := 1.0) return Watched
   is
      Adapter : constant access constant Interactive.Interactive'Class :=
        Interactive.For_Harness (Harness);
      Turns   : Natural := Turns_Before;
   begin
      if Adapter = null then
         return (Found => False, Final => Null_Unbounded_String,
                 Turns => Turns_Before);
      end if;
      loop
         if Stop.all then
            return (Found => False, Final => Null_Unbounded_String,
                    Turns => Turns);
         end if;
         declare
            Turn : constant Interactive.Turn_State :=
              Adapter.Read_Turns
                (Transcript_Of (Files, Process, Adapter.all, Handle));
         begin
            if Turn.Finished and then Turn.Finished_Turns > Turns_Before then
               return (Found => True, Final => Turn.Final,
                       Turns => Turn.Finished_Turns);
            end if;
            Turns := Natural'Max (Turns, Turn.Finished_Turns);
         end;
         delay Poll;
      end loop;
   end Watch;

end Synapse.Pipeline.Attached_Sessions;
