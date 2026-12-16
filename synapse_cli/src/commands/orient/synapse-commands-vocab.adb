with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Conf_Files;
with Synapse.Core.Decimal_Image;
with Synapse.Core.Enumerate;
with Synapse.Core.Graph_Model;
with Synapse.Core.Tag_Payload;
with Synapse.Core.Words;

package body Synapse.Commands.Vocab is

   use Ada.Strings.Unbounded;

   package Cache_Adapter renames Synapse.Adapters.Tags_Cache;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   package Count_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (String, Natural, Ada.Strings.Hash, "=");

   procedure Bump
     (Counts : in out Count_Maps.Map; Key : String; Amount : Natural := 1)
   is
   begin
      if Counts.Contains (Key) then
         Counts.Replace (Key, Counts (Key) + Amount);
      else
         Counts.Insert (Key, Amount);
      end if;
   end Bump;

   --  The group of a key such as `group<TAB>word`: up to the first tab.
   function Group_Of_Key (Key : String) return String is
   begin
      for I in Key'Range loop
         if Key (I) = HT then
            return Key (Key'First .. I - 1);
         end if;
      end loop;
      return Key;
   end Group_Of_Key;

   type Tally is record
      Key   : Unbounded_String;
      Count : Natural;
   end record;

   package Tally_Vectors is new Ada.Containers.Vectors (Positive, Tally);

   function Tallies (Counts : Count_Maps.Map) return Tally_Vectors.Vector is
      Result : Tally_Vectors.Vector;
   begin
      for Position in Counts.Iterate loop
         Result.Append
           (Tally'
              (Key   => To_Unbounded_String (Count_Maps.Key (Position)),
               Count => Count_Maps.Element (Position)));
      end loop;
      return Result;
   end Tallies;

   --  The group ascending, then the count descending, then the whole key: a
   --  total order, so two runs over the same input are byte identical.
   function By_Group (A, B : Tally) return Boolean is
      Group_A : constant String := Group_Of_Key (To_String (A.Key));
      Group_B : constant String := Group_Of_Key (To_String (B.Key));
   begin
      if Group_A /= Group_B then
         return Group_A < Group_B;
      elsif A.Count /= B.Count then
         return A.Count > B.Count;
      end if;
      return A.Key < B.Key;
   end By_Group;

   package Group_Sorting is new Tally_Vectors.Generic_Sorting
     ("<" => By_Group);

   --  `group<TAB>word<TAB>count` lines in By_Group order.
   function Group_Table_Text (Pairs : Count_Maps.Map) return String is
      Rows     : Tally_Vectors.Vector := Tallies (Pairs);
      Out_Text : Unbounded_String;
   begin
      Group_Sorting.Sort (Rows);
      for Row of Rows loop
         Append
           (Out_Text,
            Row.Key & HT & Core.Decimal_Image.Image (Row.Count) & LF);
      end loop;
      return To_String (Out_Text);
   end Group_Table_Text;

   --  Bumps `group<TAB>word` in Pairs for each kept word of File's symbols
   --  in Cache, under each of Groups. A file the cache lacks or could not
   --  parse adds nothing.
   procedure Count_Words
     (Cache  : in out Cache_Adapter.Cache; File : String;
      Groups :        Lists.Vector; Stopwords : Core.Text_Lists.Set;
      Pairs  : in out Count_Maps.Map)
   is
      Got : constant Cache_Adapter.Maybe_Value :=
        Cache_Adapter.Get (Cache, File);
   begin
      if Got.Found and then not Got.Value.Unsupported then
         for Tag of Core.Tag_Payload.Decode (To_String (Got.Value.Tags)) loop
            for Word of Core.Words.Split_Words (To_String (Tag.Name)) loop
               if Core.Words.Keep (To_String (Word), Stopwords) then
                  for Group of Groups loop
                     Bump (Pairs, To_String (Group) & HT & To_String (Word));
                  end loop;
               end if;
            end loop;
         end loop;
      end if;
   end Count_Words;

   function Group_Words
     (Env           :        Environment; Cache : in out Cache_Adapter.Cache;
      Path_To_Group :        Core.Clustering.Path_To_Key.Map) return String
   is
      Stopwords : constant Core.Text_Lists.Set :=
        Adapters.Conf_Files.Load_Stopwords (Env.Vars.all);
      Pairs     : Count_Maps.Map;
   begin
      for Position in Path_To_Group.Iterate loop
         declare
            File : constant String :=
              Core.Clustering.Path_To_Key.Key (Position);
         begin
            if not Core.Enumerate.Is_Noise (File) then
               Count_Words
                 (Cache, File,
                  Lists.Vectors.To_Vector
                    (To_Unbounded_String (Path_To_Group (Position)), 1),
                  Stopwords, Pairs);
            end if;
         end;
      end loop;
      return Group_Table_Text (Pairs);
   end Group_Words;

   --  Bumps `group<TAB>word` in Pairs for the words that tell File, as
   --  Telling_Words says. A file the cache lacks or could not parse adds
   --  nothing.
   procedure Count_Telling_Words
     (Cache   : in out Cache_Adapter.Cache; File, Group : String;
      Defined :        Name_Sets.Set; Stopwords : Core.Text_Lists.Set;
      Pairs   : in out Count_Maps.Map)
   is
      use type Core.Graph_Model.Role;

      procedure Count (Word : String; Amount : Positive) is
      begin
         if Core.Words.Keep (Word, Stopwords, Min_Length => 3) then
            Bump (Pairs, Group & HT & Word, Amount);
         end if;
      end Count;

      Got        : constant Cache_Adapter.Maybe_Value :=
        Cache_Adapter.Get (Cache, File);
      Own_Names  : Name_Sets.Set;
      Stem_Words : Core.Text_Lists.Set;
   begin
      if not Got.Found or else Got.Value.Unsupported then
         return;
      end if;
      for Tag of Core.Tag_Payload.Decode (To_String (Got.Value.Tags)) loop
         declare
            Name : constant String := To_String (Tag.Name);
         begin
            if Tag.Which = Core.Graph_Model.Def then
               Own_Names.Include (Name);
            end if;
            if Tag.Which = Core.Graph_Model.Def or else Defined.Contains (Name)
            then
               for Word of Core.Words.Split_Words (Name) loop
                  Count (To_String (Word), 1);
               end loop;
            end if;
         end;
      end loop;
      if not Own_Names.Is_Empty then
         for Word of Core.Words.Split_Words (Core.Clustering.Stem_Of (File))
         loop
            Stem_Words.Include (To_String (Word));
         end loop;
         for Word of Stem_Words loop
            Count
              (Word,
               Positive'Min (Name_Weight_Cap, Natural (Own_Names.Length)));
         end loop;
      end if;
   end Count_Telling_Words;

   function Telling_Words
     (Env           :        Environment; Cache : in out Cache_Adapter.Cache;
      Path_To_Group :        Core.Clustering.Path_To_Key.Map;
      Defined       :        Name_Sets.Set) return String
   is
      Stopwords : constant Core.Text_Lists.Set :=
        Adapters.Conf_Files.Load_Stopwords (Env.Vars.all);
      Pairs     : Count_Maps.Map;
   begin
      for Position in Path_To_Group.Iterate loop
         declare
            File : constant String :=
              Core.Clustering.Path_To_Key.Key (Position);
         begin
            if not Core.Enumerate.Is_Noise (File) then
               Count_Telling_Words
                 (Cache, File, Path_To_Group (Position), Defined, Stopwords,
                  Pairs);
            end if;
         end;
      end loop;
      return Group_Table_Text (Pairs);
   end Telling_Words;

   function Unparseable
     (Cache         : in out Cache_Adapter.Cache;
      Path_To_Group :        Core.Clustering.Path_To_Key.Map)
      return Core.Text_Lists.Set
   is
      Parsed, Result : Core.Text_Lists.Set;
   begin
      for Position in Path_To_Group.Iterate loop
         declare
            Got : constant Cache_Adapter.Maybe_Value :=
              Cache_Adapter.Get
                (Cache, Core.Clustering.Path_To_Key.Key (Position));
         begin
            if Got.Found and then not Got.Value.Unsupported then
               Parsed.Include (Path_To_Group (Position));
            end if;
         end;
      end loop;
      for Group of Path_To_Group loop
         if not Parsed.Contains (Group) then
            Result.Include (Group);
         end if;
      end loop;
      return Result;
   end Unparseable;

end Synapse.Commands.Vocab;
