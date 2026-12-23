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
      if T.Origin /= "" then
         Append (Key, LF & LF & T.Origin);
      end if;
      return "t-" & Short_Hash (To_String (Key));
   end Id_For;

   function Is_Session (Source : String) return Boolean is
     (Ada.Strings.Fixed.Index (Source, Session_Word) = Source'First
      and then Ada.Strings.Fixed.Index (Source, ":") > 0);

   procedure Take_Session
     (Source : String; Origin, Id : out Unbounded_String)
   is
      First : constant Positive := Source'First + Session_Word'Length;
      Colon : constant Positive := Ada.Strings.Fixed.Index (Source, ":");
   begin
      Origin := To_Unbounded_String (Source (First .. Colon - 1));
      Id := To_Unbounded_String (Source (Colon + 1 .. Source'Last));
   end Take_Session;

   function Why_Not
     (Text : String; Limit : Positive := Max_Text) return String is
     (if (for all C of Text => C in ' ' | HT | LF) then "it is empty"
      elsif Text'Length > Limit
      then
        "it has" & Integer'Image (Text'Length) & " bytes, more than"
        & Integer'Image (Limit)
      elsif not Core.UTF8.Is_Valid (Text) then "it is not UTF-8"
      elsif (for some C of Text => Is_Control (C))
      then "it holds a control character"
      elsif Secrets.Holds_Secret (Text) then "it holds a secret"
      else "");

end Synapse.Brain.Fragments;
