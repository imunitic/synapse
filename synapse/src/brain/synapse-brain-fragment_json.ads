with Ada.Strings.Unbounded;

with Synapse.Brain.Fragments;
with Synapse.Core.JSON.Builders;

--  A fragment and a trigger as JSON, and the members that the lines of the
--  brain's files are made of.

package Synapse.Brain.Fragment_Json is

   use Ada.Strings.Unbounded;

   package JSON renames Synapse.Core.JSON;
   package Builders renames Synapse.Core.JSON.Builders;

   --  A member has the wrong type or a value it cannot have.
   Malformed : exception;

   ---------------------------------------------------------------------------
   --  Writing
   ---------------------------------------------------------------------------

   --  S without the secrets in it.
   function Clean (S : Unbounded_String) return Unbounded_String;

   --  S as a string. A byte that is not UTF-8 becomes U+FFFD.
   function Text_Value (S : Unbounded_String) return JSON.Value;

   --  Each adds a member, unless it has its default value: "" or False.
   procedure Add_Text
     (Members : in out Builders.Member_Lists.Vector;
      Key     : String;
      Text    : Unbounded_String);

   procedure Add_Flag
     (Members : in out Builders.Member_Lists.Vector;
      Key     : String;
      Flag    : Boolean);

   --  Secrets are taken out of the terms, the text, the title and the
   --  version. Ids and locators stay as they are.
   function To_Value (T : Fragments.Trigger) return JSON.Value;
   function To_Value (F : Fragments.Fragment) return JSON.Value;

   ---------------------------------------------------------------------------
   --  Reading, each raises Malformed
   ---------------------------------------------------------------------------

   --  The member Key of the object V, which has to be of the kind Wanted.
   function Needed
     (V : JSON.Value; Key : String; Wanted : JSON.Kind) return JSON.Value;

   --  The default value when there is no such member.
   function Text_Of (V : JSON.Value; Key : String) return Unbounded_String;
   function Flag_Of (V : JSON.Value; Key : String) return Boolean;

   function To_Trigger (V : JSON.Value) return Fragments.Trigger;
   function To_Fragment (V : JSON.Value) return Fragments.Fragment;

end Synapse.Brain.Fragment_Json;
