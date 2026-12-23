with Ada.Strings.Fixed;

with Synapse.Brain.Secrets;
with Synapse.Core.Hashing;
with Synapse.Core.UTF8;

package body Synapse.Brain.Fragments is

   HT : constant Character := Character'Val (9);
   LF : constant Character := Character'Val (10);

   function Is_Control (C : Character) return Boolean is
     ((C < ' ' and then C not in HT | LF) or else C = Character'Val (127));

   function Short_Hash (Text : String) return String is
      Whole : constant String := Core.Hashing.Sha256_Hex (Text);
   begin
      return Whole (Whole'First .. Whole'First + 7);
   end Short_Hash;

   function Id_For (T : Trigger; Fragment_Id : String) return String is
      Key : Unbounded_String :=
        To_Unbounded_String (Fragment_Id & LF & T.State'Image);
   begin
      for Term of T.Terms loop
         Append (Key, LF & Term);
      end loop;
      if T.Harness /= Unknown then
         Append (Key, LF & LF & Image (T.Harness));
      end if;
      return "t-" & Short_Hash (To_String (Key));
   end Id_For;

   function Is_Session (Source : String) return Boolean is
     (for some H in Claude .. Harness_Kind'Last =>
        Ada.Strings.Fixed.Index (Source, "session " & Image (H) & " ")
        = Source'First);

   function Why_Not (Text : String) return String is
     (if (for all C of Text => C in ' ' | HT | LF) then "it is empty"
      elsif Text'Length > Max_Text
      then
        "it has" & Integer'Image (Text'Length) & " bytes, more than"
        & Integer'Image (Max_Text)
      elsif not Core.UTF8.Is_Valid (Text) then "it is not UTF-8"
      elsif (for some C of Text => Is_Control (C))
      then "it holds a control character"
      elsif Secrets.Holds_Secret (Text) then "it holds a secret"
      else "");

end Synapse.Brain.Fragments;
