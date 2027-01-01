package body Synapse.Harness.Opencode.Efforts is

   --  An OpenCode variant: `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`, so it
   --  cannot start with a dash or hold a `#`.
   overriding function Is_Offered (Item : Rules; Value : String) return Boolean
   is
      --  ASCII only: Ada's Is_Alphanumeric also takes Latin-1 letters.
      function Is_Alphanumeric (C : Character) return Boolean is
        (C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9');
   begin
      if Value'Length = 0 or else Value'Length > 64
        or else not Is_Alphanumeric (Value (Value'First))
      then
         return False;
      end if;
      return
        (for all C of Value =>
           Is_Alphanumeric (C) or else C in '.' | '_' | '-');
   end Is_Offered;

   overriding function Names (Item : Rules) return String is ("");

   overriding function Normalized (Item : Rules; Value : String) return String
   is (Value);

   overriding function Model_Need (Item : Rules) return String is
     ("OpenCode takes the variant as part of the model");

end Synapse.Harness.Opencode.Efforts;
