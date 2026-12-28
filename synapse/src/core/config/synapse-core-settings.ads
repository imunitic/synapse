--  The settings of `synapse.conf`: each key with what it holds, what it is
--  when nothing sets it and whether a variable of the same name can set it.
--  The one list of them, for a command that shows or changes them.

package Synapse.Core.Settings is

   --  What a value is: a path, a comma-separated list of names, a whole
   --  number, a toggle that any non-empty value turns on, a switch that is
   --  `on` or `off`, or one word of a fixed list.
   type Kind is
     (Path_Kind, List_Kind, Number_Kind, Toggle_Kind, Switch_Kind,
      Choice_Kind);

   --  A constant text of the settings table.
   type Text_Access is access constant String;

   --  What is said about one setting.
   type Setting is record
      Name        : Text_Access;
      Description : Text_Access;

      --  What the setting is when nothing sets it; empty when it has no value
      --  then.
      Default     : Text_Access;
      What        : Kind;

      --  Nothing works until it is set.
      Required    : Boolean;

      --  A variable of the same name sets it too. Not so for a setting that
      --  only the text of the file carries.
      Environment : Boolean;

      --  The words a Choice_Kind takes, comma-separated; empty for every
      --  other kind.
      Choices     : Text_Access;
   end record;

   Count : constant := 26;

   --  The position of a setting in the list.
   subtype Index is Positive range 1 .. Count;

   --  The setting at position I.
   function Item (I : Index) return Setting;

   --  The index of the key, or zero for a name that is not a setting.
   function Find (Name : String) return Natural;

end Synapse.Core.Settings;
