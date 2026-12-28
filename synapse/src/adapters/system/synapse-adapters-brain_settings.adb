with Ada.Strings.Unbounded;

package body Synapse.Adapters.Brain_Settings is

   use Ada.Strings.Unbounded;

   --  The value of the key, or nothing when nothing sets it.
   function Text_Of (V : Conf_Files.Variables; Key : String) return String is
      Found : constant Conf_Files.Maybe_Path := Conf_Files.Resolve (V, Key);
   begin
      return (if Found.Found then To_String (Found.Value) else "");
   end Text_Of;

   function Switch
     (V : Conf_Files.Variables; Key : String; Default : Boolean)
      return Boolean
   is
      Text : constant String := Text_Of (V, Key);
   begin
      return
        (if Text = "on" then True
         elsif Text = "off" then False
         else Default);
   end Switch;

   function Sleep_Of
     (V : Conf_Files.Variables; Default : Sleep_Kind) return Sleep_Kind
   is
      Text : constant String := Text_Of (V, "SYNAPSE_BRAIN_SLEEP");
   begin
      return
        (if Text = "off" then Off
         elsif Text = "light" then Light
         elsif Text = "deep" then Deep
         else Default);
   end Sleep_Of;

   --  A whole number of at most 9 digits that is not under Least.
   function Number
     (V : Conf_Files.Variables; Key : String; Least, Default : Natural)
      return Natural
   is
      Text : constant String := Text_Of (V, Key);
   begin
      if Text'Length not in 1 .. 9
        or else not (for all C of Text => C in '0' .. '9')
      then
         return Default;
      end if;
      return
        (if Natural'Value (Text) < Least then Default
         else Natural'Value (Text));
   end Number;

   --  What the commas in the value of the key part, without the blanks around
   --  it and without what is empty.
   function List
     (V : Conf_Files.Variables; Key : String) return Core.Text_Lists.Vector
   is
      Text   : constant String := Text_Of (V, Key) & ",";
      Start  : Positive := Text'First;
      Result : Core.Text_Lists.Vector;
   begin
      for I in Text'Range loop
         if Text (I) = ',' then
            declare
               Part : constant Unbounded_String :=
                 Trim
                   (To_Unbounded_String (Text (Start .. I - 1)),
                    Ada.Strings.Both);
            begin
               if Part /= "" then
                  Result.Append (Part);
               end if;
            end;
            Start := I + 1;
         end if;
      end loop;
      return Result;
   end List;

   function Load (V : Conf_Files.Variables) return Settings is
      Usual   : constant Settings := (others => <>);
      Enabled : constant Boolean :=
        Switch (V, "SYNAPSE_BRAIN", Usual.Enabled);
   begin
      return
        (Enabled      => Enabled,
         Lookup       =>
           Enabled and then Switch (V, "SYNAPSE_BRAIN_LOOKUP", Usual.Lookup),
         Stop         =>
           Enabled and then Switch (V, "SYNAPSE_BRAIN_STOP", Usual.Stop),
         Irreversible => List (V, "SYNAPSE_BRAIN_IRREVERSIBLE"),
         Sleep        =>
           (if not Enabled then Off else Sleep_Of (V, Usual.Sleep)),
         Evict        =>
           (if Text_Of (V, "SYNAPSE_BRAIN_EVICT") = "random" then Random
            else Usual.Evict),
         Size         => Number (V, "SYNAPSE_BRAIN_SIZE", 1, Usual.Size),
         Shown        => Number (V, "SYNAPSE_BRAIN_SHOWN", 1, Usual.Shown),
         Sleep_Tokens =>
           Number (V, "SYNAPSE_BRAIN_SLEEP_TOKENS", 0, Usual.Sleep_Tokens),
         Stand_Turns  =>
           Number (V, "SYNAPSE_BRAIN_STAND_TURNS", 0, Usual.Stand_Turns),
         Experience            =>
           Enabled
           and then Switch (V, "SYNAPSE_BRAIN_EXPERIENCE", Usual.Experience),
         Experience_Episode    =>
           Number
             (V, "SYNAPSE_BRAIN_EXPERIENCE_SESSION", 1,
              Usual.Experience_Episode),
         Experience_Size       =>
           Number
             (V, "SYNAPSE_BRAIN_EXPERIENCE_SIZE", 1, Usual.Experience_Size),
         Experience_Days       =>
           Number
             (V, "SYNAPSE_BRAIN_EXPERIENCE_DAYS", 1, Usual.Experience_Days),
         Experience_Small_Days =>
           Number
             (V, "SYNAPSE_BRAIN_EXPERIENCE_SMALL_DAYS", 1,
              Usual.Experience_Small_Days),
         Intention_Size        =>
           Number
             (V, "SYNAPSE_BRAIN_INTENTION_SIZE", 1, Usual.Intention_Size),
         Personality           =>
           Enabled
           and then Switch (V, "SYNAPSE_PERSONALITY", Usual.Personality),
         Personality_Evict     =>
           (if Text_Of (V, "SYNAPSE_PERSONALITY_EVICT") = "random" then Random
            else Usual.Personality_Evict));
   end Load;

end Synapse.Adapters.Brain_Settings;
