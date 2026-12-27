with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Unbounded;

with Synapse.Brain.Source;

--  A Source held entirely in memory, for tests of everything that uses one.

package Synapse.Brain.Memory_Source is

   use Ada.Strings.Unbounded;

   --  The interface that is implemented here.
   package Port renames Synapse.Brain.Source;

   --  A source that holds what is put into it.
   type Memory_Source is limited new Port.Source with private;

   --  Adds the item, or replaces the one with the same locator. Its change
   --  time is It.Changed: the source has no clock. Times are compared as
   --  text, so a test gives all of them with one offset.
   procedure Put
     (S     : in out Memory_Source;
      It    : Port.Item;
      Text  : String := "";
      Names : Port.Name_Vectors.Vector := Port.Name_Vectors.Empty_Vector);

   --  Does nothing when there is no item at Locator.
   procedure Remove (S : in out Memory_Source; Locator : String);

   --  The items changed at Since or later, and the locators of all.
   overriding
   function Changed_Since
     (S : in out Memory_Source; Since : String) return Port.Changes;

   --  The text that was put with the item, or nothing.
   overriding
   function Read
     (S : in out Memory_Source; Locator : String) return Port.Maybe_Text;

   --  The first whole sentences of the item's text.
   overriding
   function Opening
     (S : in out Memory_Source; Locator : String; Most : Positive)
      return Port.Maybe_Text;

   --  An item matches when its title or text holds a word of Query, whatever
   --  the case. More occurrences are better; equals are in the order of their
   --  locators.
   overriding
   function Search
     (S : in out Memory_Source; Query : String; Limit : Positive)
      return Port.Item_Vectors.Vector;

   --  The item at Locator, or nothing.
   overriding
   function Describe
     (S : in out Memory_Source; Locator : String) return Port.Maybe_Item;

   --  The names that were put with the item.
   overriding
   function Names
     (S : in out Memory_Source; Locator : String)
      return Port.Name_Vectors.Vector;

private

   type Held is record
      It    : Port.Item;
      Text  : Unbounded_String;
      Names : Port.Name_Vectors.Vector;
   end record;

   --  By locator.
   package Held_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Held);

   type Memory_Source is limited new Port.Source with record
      Items : Held_Maps.Map;
   end record;

end Synapse.Brain.Memory_Source;
