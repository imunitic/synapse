with Ada.Containers;
with Ada.Strings.Fixed;

with Synapse.Core.Text_Lists;

package body Synapse.Core.Index_Search is

   use type Ada.Containers.Count_Type;

   --  How well a hit matches, the best first.
   type Match_Rank is (Name_Starts, Name_Contains, Elsewhere, No_Match);

   type Candidate is record
      Rank  : Match_Rank;
      --  What orders candidates of one rank: Size, then Label.
      Size  : Natural;
      Label : Unbounded_String;
      --  Of the area, or of the cluster, which is the file's for a file.
      Place : Positive;
   end record;

   package Candidate_Vectors is new Ada.Containers.Vectors
     (Positive, Candidate);

   function Before (L, R : Candidate) return Boolean is
     (if L.Rank /= R.Rank then L.Rank < R.Rank
      elsif L.Size /= R.Size then L.Size < R.Size
      else L.Label < R.Label);

   package Candidate_Sorting is new Candidate_Vectors.Generic_Sorting (Before);

   --  S with its ASCII letters in lower case. Other bytes stay: they may be
   --  part of a UTF-8 sequence.
   function Lower (S : String) return String is
     ([for C of S =>
         (if C in 'A' .. 'Z' then Character'Val (Character'Pos (C) + 32)
          else C)]);

   --  Where Wanted, in lower case, is in Name; Elsewhere when it is not.
   function Rank_In (Name, Wanted : String) return Match_Rank is
      At_Pos : constant Natural :=
        Ada.Strings.Fixed.Index (Lower (Name), Wanted);
   begin
      return
        (if At_Pos = 0 then Elsewhere
         elsif At_Pos = 1 then Name_Starts
         else Name_Contains);
   end Rank_In;

   function Contains (Text : Unbounded_String; Wanted : String) return Boolean
   is (Ada.Strings.Fixed.Index (Lower (To_String (Text)), Wanted) > 0);

   --  The rank of an area or a cluster.
   function Rank_Of
     (Name   : String; Folder : Unbounded_String; Words : Text_Lists.Vector;
      Wanted : String) return Match_Rank
   is
      In_Name : constant Match_Rank := Rank_In (Name, Wanted);
   begin
      if In_Name /= Elsewhere
        or else Contains (Folder, Wanted)
        or else (for some W of Words => Contains (W, Wanted))
      then
         return In_Name;
      end if;
      return No_Match;
   end Rank_Of;

   function File_Rank (Path, Wanted : String) return Match_Rank is
      Slash : constant Natural :=
        Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
   begin
      if Ada.Strings.Fixed.Index (Lower (Path), Wanted) = 0 then
         return No_Match;
      end if;
      return
        Rank_In
          ((if Slash = 0 then Path else Path (Slash + 1 .. Path'Last)),
           Wanted);
   end File_Rank;

   function Name_Of (C : Code_Index.Cluster) return String is
     (if Length (C.Name) > 0 then To_String (C.Name)
      else Code_Index.Folder_Name (To_String (C.Key)));

   function Name_Of
     (I : Code_Index.Index; A : Code_Index.Area) return String is
     (if Length (A.Name) > 0 then To_String (A.Name)
      else Code_Index.Folder_Name (To_String (A.Folder), I.Boilerplate));

   --  Sorts List and cuts it to Limit; More says whether it was longer.
   procedure Keep_Best
     (List : in out Candidate_Vectors.Vector; Limit : Positive;
      More :    out Boolean)
   is
   begin
      Candidate_Sorting.Sort (List);
      More := List.Length > Ada.Containers.Count_Type (Limit);
      if More then
         List.Set_Length (Ada.Containers.Count_Type (Limit));
      end if;
   end Keep_Best;

   function Positions
     (List : Candidate_Vectors.Vector) return Code_Index.Position_Lists.Vector
   is
      Result : Code_Index.Position_Lists.Vector;
   begin
      for Item of List loop
         Result.Append (Item.Place);
      end loop;
      return Result;
   end Positions;

   function Find
     (I : Code_Index.Index; Text : String; Limit : Positive) return Hits
   is
      Wanted                 : constant String := Lower (Text);
      Files, Areas, Clusters : Candidate_Vectors.Vector;
      Result                 : Hits;
   begin
      for N in 1 .. Natural (I.Clusters.Length) loop
         declare
            C    : Code_Index.Cluster renames I.Clusters (N);
            Rank : constant Match_Rank :=
              Rank_Of (Name_Of (C), C.Folder, C.Words, Wanted);
         begin
            if Rank /= No_Match then
               Clusters.Append (Candidate'(Rank, 0, C.Key, N));
            end if;
            for F of C.Files loop
               declare
                  In_File : constant Match_Rank :=
                    File_Rank (To_String (F), Wanted);
               begin
                  if In_File /= No_Match then
                     Files.Append (Candidate'(In_File, Length (F), F, N));
                  end if;
               end;
            end loop;
         end;
      end loop;
      for N in 1 .. Natural (I.Areas.Length) loop
         declare
            A    : Code_Index.Area renames I.Areas (N);
            Rank : constant Match_Rank :=
              Rank_Of (Name_Of (I, A), A.Folder, A.Words, Wanted);
         begin
            if Rank /= No_Match then
               Areas.Append (Candidate'(Rank, 0, A.Key, N));
            end if;
         end;
      end loop;

      Keep_Best (Files, Limit, Result.More_Files);
      Keep_Best (Areas, Limit, Result.More_Areas);
      Keep_Best (Clusters, Limit, Result.More_Clusters);
      Result.Areas    := Positions (Areas);
      Result.Clusters := Positions (Clusters);
      for Item of Files loop
         declare
            C    : Code_Index.Cluster renames I.Clusters (Item.Place);
            At_A : constant Natural :=
              Code_Index.Area_Of (I, To_String (C.Key));
            Hit  : File_Hit :=
              (Path         => Item.Label, Cluster_Key => C.Key,
               Cluster_Name => To_Unbounded_String (Name_Of (C)),
               others       => <>);
         begin
            if At_A > 0 then
               Hit.Area_Key  := I.Areas (At_A).Key;
               Hit.Area_Name :=
                 To_Unbounded_String (Name_Of (I, I.Areas (At_A)));
            end if;
            Result.Files.Append (Hit);
         end;
      end loop;
      return Result;
   end Find;

end Synapse.Core.Index_Search;
