with Ada.Directories;

with AUnit.Assertions;

with GNAT.OS_Lib;

with Synapse.Pipeline.Process_Ids;
with Synapse.Pipeline.System_Process_Times;

package body Synapse.Pipeline.Process_Times.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Has_Posix return Boolean
   is (Ada.Directories.Exists ("/bin/sh"));

   procedure Descendants_Are_Found_At_Every_Depth
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Every : constant Process_Vectors.Vector :=
        [(Pid => 30, Parent => 20, others => <>),
         (Pid => 10, Parent => 1, others => <>),
         (Pid => 20, Parent => 10, others => <>),
         (Pid => 21, Parent => 10, others => <>),
         (Pid => 40, Parent => 1, others => <>),
         (Pid => 50, Parent => 40, others => <>)];
      Below : constant Process_Vectors.Vector := Descendants (Every, 10);
   begin
      Assert
        (Natural (Below.Length) = 3
         and then (for all Item of Below => Item.Pid in 20 | 21 | 30),
         "its children and theirs, without itself");
      Assert (Descendants (Every, 50).Is_Empty, "one that started nothing");
      Assert (Descendants (Every, 99).Is_Empty, "one that is not there");
   end Descendants_Are_Found_At_Every_Depth;

   procedure A_Circle_Of_Parents_Ends (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Every : constant Process_Vectors.Vector :=
        [(Pid => 10, Parent => 20, others => <>),
         (Pid => 20, Parent => 10, others => <>),
         (Pid => 0, Parent => 0, others => <>)];
   begin
      Assert
        (Natural (Descendants (Every, 10).Length) = 1,
         "ids that were used again make no endless loop");
   end A_Circle_Of_Parents_Ends;

   --  Starts Program with the two arguments, without waiting for it.
   procedure Start (Program, First, Second : String) is
      Found : GNAT.OS_Lib.String_Access :=
        GNAT.OS_Lib.Locate_Exec_On_Path (Program);
      Argv  : GNAT.OS_Lib.Argument_List :=
        [new String'(First), new String'(Second)];
      Pid   : constant GNAT.OS_Lib.Process_Id :=
        GNAT.OS_Lib.Non_Blocking_Spawn (Found.all, Argv);
      use type GNAT.OS_Lib.Process_Id;
   begin
      GNAT.OS_Lib.Free (Found);
      for Item of Argv loop
         GNAT.OS_Lib.Free (Item);
      end loop;
      Assert (Pid /= GNAT.OS_Lib.Invalid_Pid, Program & " was started");
   end Start;

   --  Waits for a program that Start has started.
   procedure Wait_For_It is
      Pid     : GNAT.OS_Lib.Process_Id;
      Success : Boolean;
   begin
      GNAT.OS_Lib.Wait_Process (Pid, Success);
   end Wait_For_It;

   procedure One_That_Works_And_One_That_Sleeps
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Reader : System_Process_Times.System_Reader;

      --  The shell, which works, and the sleep it has started.
      procedure Look (Worker, Sleeper : out Process_Info) is
         Seen : constant Process_Vectors.Vector :=
           Reader.Below (Process_Ids.Current);
      begin
         Worker := (others => <>);
         Sleeper := (others => <>);
         for Item of Seen loop
            if Item.Parent = Process_Ids.Current
              and then (for some Other of Seen => Other.Parent = Item.Pid)
            then
               Worker := Item;
            end if;
         end loop;
         for Item of Seen loop
            if Worker.Pid > 0 and then Item.Parent = Worker.Pid then
               Sleeper := Item;
            end if;
         end loop;
      end Look;

      Worker, Sleeper, Worker_Later, Sleeper_Later : Process_Info;
   begin
      if not Has_Posix then
         return;
      end if;
      --  The shell works until its sleep is over.
      Start
        ("sh", "-c",
         "sleep 6 & while kill -0 $! 2>/dev/null; do i=0; "
         & "while [ $i -lt 10000 ]; do i=$((i + 1)); done; done");
      delay 0.5;
      Look (Worker, Sleeper);
      delay 2.5;
      Look (Worker_Later, Sleeper_Later);
      Wait_For_It;
      Assert
        (Worker.Pid > 0 and then Sleeper.Pid > 0,
         "both are below this program");
      Assert
        (Worker_Later.Pid = Worker.Pid
         and then Worker_Later.Used > Worker.Used,
         "the one that works has used more:" & Worker.Used'Image & " and"
         & Worker_Later.Used'Image);
      Assert
        (Sleeper_Later.Pid = Sleeper.Pid
         and then Sleeper_Later.Used = Sleeper.Used,
         "the one that sleeps has not:" & Sleeper.Used'Image & " and"
         & Sleeper_Later.Used'Image);
      Assert
        (Sleeper.Age <= 3.0 and then Sleeper_Later.Age in 2.0 .. 6.0,
         "and how long it has been there:" & Sleeper.Age'Image & " and"
         & Sleeper_Later.Age'Image);
   end One_That_Works_And_One_That_Sleeps;

   procedure A_Program_On_Windows_Is_Found (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Reader : System_Process_Times.System_Reader;
   begin
      if Has_Posix then
         return;
      end if;
      Start ("cmd.exe", "/c", "ping -n 4 127.0.0.1 >nul");
      delay 1.0;
      declare
         Seen : constant Process_Vectors.Vector :=
           Reader.Below (Process_Ids.Current);
      begin
         Wait_For_It;
         Assert
           ((for some Item of Seen =>
               Item.Parent = Process_Ids.Current and then Item.Age <= 10.0
               and then (for some Other of Seen => Other.Parent = Item.Pid)),
            "the command and what it has started:" & Seen.Length'Image);
      end;
   end A_Program_On_Windows_Is_Found;

   procedure A_Process_That_Is_Not_There_Has_None
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Reader : System_Process_Times.System_Reader;
   begin
      Assert (Reader.Below (Positive'Last).Is_Empty, "nothing is below it");
   end A_Process_That_Is_Not_There_Has_None;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Process_Times");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Descendants_Are_Found_At_Every_Depth'Access,
         "Descendants are found at every depth");
      Register_Routine
        (T, A_Circle_Of_Parents_Ends'Access, "A circle of parents ends");
      Register_Routine
        (T, One_That_Works_And_One_That_Sleeps'Access,
         "A program that works uses time and one that sleeps does not");
      Register_Routine
        (T, A_Program_On_Windows_Is_Found'Access,
         "A program on Windows is found with what it started");
      Register_Routine
        (T, A_Process_That_Is_Not_There_Has_None'Access,
         "A process that is not there has none below it");
   end Register_Tests;

end Synapse.Pipeline.Process_Times.Tests;
