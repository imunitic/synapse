with Synapse.Core.JSON;

--  Reading what a program wrote as one JSON object per line, and members of
--  a JSON value that may be missing.

package Synapse.Brain.Json_Lines is

   --  The JSON values that lines are read as.
   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;

   --  Calls Each with every line of Text that is a JSON object. Any other
   --  line is skipped, also one that is cut off.
   procedure For_Each_Line
     (Text : String; Each : not null access procedure (Line : JSON.Value));

   --  Null when Item is no object or has no such member.
   function Member (Item : JSON.Value; Key : String) return JSON.Value is
     (if JSON.Kind_Of (Item) = JSON.JSON_Object
        and then JSON.Has_Member (Item, Key)
      then JSON.Member_Value (Item, Key)
      else JSON.Null_Value);

   --  "" when Item is no string.
   function Text_Of (Item : JSON.Value) return String is
     (if JSON.Kind_Of (Item) = JSON.JSON_String then JSON.As_String (Item)
      else "");

   --  The string member Key of Item, or "".
   function Text_Member (Item : JSON.Value; Key : String) return String is
     (Text_Of (Member (Item, Key)));

   --  Whether the member is there and true.
   function Is_Set (Item : JSON.Value; Key : String) return Boolean is
     (JSON.Kind_Of (Member (Item, Key)) = JSON.JSON_Boolean
      and then JSON.As_Boolean (Member (Item, Key)));

   --  The elements of an array; 0 for anything else.
   function Count (Item : JSON.Value) return Natural is
     (if JSON.Kind_Of (Item) = JSON.JSON_Array then JSON.Length (Item)
      else 0);

end Synapse.Brain.Json_Lines;
