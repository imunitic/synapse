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
         Sleep        =>
           Enabled and then Switch (V, "SYNAPSE_BRAIN_SLEEP", Usual.Sleep),
         Evict        =>
           (if Text_Of (V, "SYNAPSE_BRAIN_EVICT") = "random" then Random
            else Usual.Evict),
         Size         => Number (V, "SYNAPSE_BRAIN_SIZE", 1, Usual.Size),
         Shown        => Number (V, "SYNAPSE_BRAIN_SHOWN", 1, Usual.Shown),
         Sleep_Tokens =>
           Number (V, "SYNAPSE_BRAIN_SLEEP_TOKENS", 0, Usual.Sleep_Tokens),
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
         Personality           =>
           Enabled
           and then Switch (V, "SYNAPSE_PERSONALITY", Usual.Personality),
         Personality_Evict     =>
           (if Text_Of (V, "SYNAPSE_PERSONALITY_EVICT") = "random" then Random
            else Usual.Personality_Evict));
   end Load;

end Synapse.Adapters.Brain_Settings;
