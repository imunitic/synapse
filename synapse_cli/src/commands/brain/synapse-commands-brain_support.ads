with Ada.Strings.Unbounded;

with Synapse.Brain.Agents;

--  What `synapse brain` and `synapse personality` read and print the same way.

package Synapse.Commands.Brain_Support is

   --  Text with every line break and other control character as a space.
   function One_Line (Text : String) return String;

   --  Text without white space around it.
   function Trimmed (Text : String) return String;

   --  Whether Text has the form of `2026-01-31`, so that it can be part of a
   --  path.
   function Is_Date (Text : String) return Boolean is
     (Text'Length = 10
      and then
        (for all I in Text'Range =>
           (if I - Text'First in 4 | 7 then Text (I) = '-'
            else Text (I) in '0' .. '9')));

   --  Takes `<harness>:<id>` apart. Ok is False when it is not that.
   procedure Take_Session
     (Text    : String;
      Harness : out Synapse.Brain.Agents.Harness_Kind;
      Session : out Ada.Strings.Unbounded.Unbounded_String;
      Ok      : out Boolean);

end Synapse.Commands.Brain_Support;
