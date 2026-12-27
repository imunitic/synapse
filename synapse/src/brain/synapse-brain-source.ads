with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Core.Options;
with Synapse.Core.Text_Lists;

--  Where the brain gets its knowledge from. The brain reaches it only through
--  this interface, so that what a path, an id or a name looks like is known
--  only to the source.

package Synapse.Brain.Source is

   use Ada.Strings.Unbounded;

   --  A text, or nothing.
   subtype Maybe_Text is Synapse.Core.Optional_Text.Option;

   --  One piece of written knowledge, such as a note.
   type Item is record
      Id    : Unbounded_String;
      Title : Unbounded_String;
      Link  : Unbounded_String;

      --  General for an item that has none.
      Topic : Unbounded_String;

      --  What Read takes, and what is opened.
      Locator : Unbounded_String;

      --  When it was last changed, as RFC 3339.
      Changed : Unbounded_String;
   end record;

   --  A list of items.
   package Item_Vectors is new Ada.Containers.Vectors (Positive, Item);

   --  An item that may be missing.
   package Item_Options is new Synapse.Core.Options (Item);

   --  An item, or nothing.
   subtype Maybe_Item is Item_Options.Option;

   --  An exact name names one thing, such as an id or a ticket number. A
   --  descriptive one is a title, of which only the rare words tell anything.
   type Name_Kind is (Exact, Descriptive);

   --  One thing an item is called.
   type Name is record
      Kind : Name_Kind;
      Text : Unbounded_String;
   end record;

   --  The names of one item.
   package Name_Vectors is new Ada.Containers.Vectors (Positive, Name);

   --  What is new in a source since a time.
   type Changes is record
      --  The items changed at the given time or later.
      Changed : Item_Vectors.Vector;

      --  The locator of every item there is now. One that is missing here was
      --  removed.
      Present : Core.Text_Lists.Set;
   end record;

   --  Anything the brain can get its knowledge from.
   type Source is limited interface;

   --  Since is RFC 3339; "" gives every item.
   function Changed_Since
     (S : in out Source; Since : String) return Changes is abstract;

   --  The text of an item, or nothing when there is none at Locator.
   function Read
     (S : in out Source; Locator : String) return Maybe_Text is abstract;

   --  The first sentences of the item at Locator, word for word, in at most
   --  Most bytes. Nothing when there is no item, or when it does not begin
   --  with a whole sentence of that length.
   function Opening
     (S : in out Source; Locator : String; Most : Positive)
      return Maybe_Text is abstract;

   --  The items that match Query, best first, at most Limit.
   function Search
     (S : in out Source; Query : String; Limit : Positive)
      return Item_Vectors.Vector is abstract;

   --  The item at Locator, or nothing when there is none.
   function Describe
     (S : in out Source; Locator : String) return Maybe_Item is abstract;

   --  What the item at Locator is called; empty when there is none.
   function Names
     (S : in out Source; Locator : String) return Name_Vectors.Vector
   is abstract;

end Synapse.Brain.Source;
