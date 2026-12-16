package body Synapse.Pipeline.Fake_Terminal is

   use Ada.Strings.Unbounded;

   overriding
   function Start
     (T       : in out Fake_Terminal;
      Request : Session_Process.Process_Request)
      return Terminal_Process.Launch is
   begin
      T.Requests.Append (Request);
      if Length (T.Refusal) > 0 then
         return (Started => False, Problem => T.Refusal);
      end if;
      return (Started => True, Id => 1);
   end Start;

   overriding
   function Look
     (T  : in out Fake_Terminal;
      Id : Terminal_Process.Handle) return Terminal_Process.Progress
   is
      pragma Unreferenced (Id);
   begin
      T.Looks := T.Looks + 1;
      if T.Stopped then
         return (Running => False, Exit_Code => 143);
      end if;
      if T.Looks > Natural (T.Ticks.Length) then
         return (Running => True);
      end if;
      declare
         Now  : constant Tick := T.Ticks (T.Looks);
         Path : constant String := To_String (Now.Path);
      begin
         if Path /= "" and then T.Files /= null then
            --  Joined on the heap: a test may hold more than a stack does.
            declare
               Grown : Unbounded_String;
            begin
               if T.Files.Files.Contains (Path) then
                  Append (Grown, T.Files.Files.Element (Path));
               end if;
               Append (Grown, Now.Text);
               T.Files.Add_File (Path, To_String (Grown));
            end;
         end if;
         if Now.Ends then
            return (Running => False, Exit_Code => Now.Code);
         end if;
         return (Running => True);
      end;
   end Look;

   overriding
   procedure Stop
     (T  : in out Fake_Terminal;
      Id : Terminal_Process.Handle)
   is
      pragma Unreferenced (Id);
   begin
      T.Stopped := True;
   end Stop;

   overriding
   procedure Ready_For_Answer (T : in out Fake_Terminal) is
   begin
      T.Uses.Append (Readied);
   end Ready_For_Answer;

   overriding
   function Read_Line
     (T : in out Fake_Terminal) return Synapse.Core.Optional_Text.Option is
   begin
      T.Uses.Append (Line_Read);
      if T.Lines.Is_Empty then
         return Synapse.Core.Optional_Text.None;
      end if;
      return Line : constant Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.Of_Value (T.Lines.First_Element)
      do
         T.Lines.Delete_First;
      end return;
   end Read_Line;

end Synapse.Pipeline.Fake_Terminal;
