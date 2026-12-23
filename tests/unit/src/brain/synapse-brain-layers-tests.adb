with AUnit.Assertions;

package body Synapse.Brain.Layers.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure The_Facts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      L : constant Layer := Described (Facts);
   begin
      Assert (L.Forgets = By_Use, "forgotten by the order of use");
      Assert (L.Comes_Up (On_Waking), "the pinned ones at the start");
      Assert (L.Comes_Up (By_Cue), "by a trigger");
      Assert (L.Comes_Up (When_Asked), "when asked for");
      Assert (not L.Comes_Up (By_Event), "by nothing that happens");
   end The_Facts;

   procedure The_Experience (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      L : constant Layer := Described (Experience);
   begin
      Assert (L.Forgets = By_Time, "forgotten by time");
      Assert (L.Comes_Up (On_Waking), "the stand at the start");
      Assert (L.Comes_Up (By_Cue), "by a trigger");
      Assert (L.Comes_Up (When_Asked), "when asked for");
      Assert (not L.Comes_Up (By_Event), "by nothing that happens");
      Assert (Facts < Experience, "after the facts");
   end The_Experience;

   procedure The_Limit (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Described (Facts).Limit = Usual.Size, "the default");
      Assert
        (Described (Facts, (Size => 7, others => <>)).Limit = 7,
         "from the settings");
      Assert
        (Described (Experience).Limit = Usual.Experience_Size,
         "the default of experience");
      Assert
        (Described (Experience, (Experience_Size => 8, others => <>)).Limit
         = 8,
         "that of experience from the settings");
   end The_Limit;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Layers");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Facts'Access, "How the facts are forgotten and come up");
      Register_Routine
        (T, The_Experience'Access,
         "How experience is forgotten and comes up");
      Register_Routine
        (T, The_Limit'Access, "The limit comes from the settings");
   end Register_Tests;

end Synapse.Brain.Layers.Tests;
