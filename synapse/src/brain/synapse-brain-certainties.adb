with Ada.Strings.Fixed;

with Synapse.Brain.Cues;
with Synapse.Core.Text_Lists;

package body Synapse.Brain.Certainties is

   Others_Wrote : constant String := "others wrote it";
   Irreversible : constant String := "can't be taken back";

   --  Adds Reason to those in Why.
   procedure Add (Why : in out Unbounded_String; Reason : String) is
   begin
      if Reason /= "" then
         Append (Why, (if Why = "" then "" else "; ") & Reason);
      end if;
   end Add;

   --  C before something irreversible: what is Sure has to be checked first
   --  then, because nobody would have. The others keep their level: what was
   --  looked up is known, however weak the memory of it was.
   function Lowered (C : Certainty; State : Situation) return Certainty is
      Result : Certainty := C;
   begin
      if State = Before_Irreversible and then C.Level > Guess then
         Result.Level := Check_First;
         Add (Result.Why, Irreversible);
      end if;
      return Result;
   end Lowered;

   ---------------------------------------------------------------------------
   --  The version a text names
   ---------------------------------------------------------------------------

   --  The most characters of a version number, such as the seven of 2.1.357.
   --  Something longer that is made of digits and dots is taken for something
   --  else, such as a time stamp or the number of an account.
   Longest_Number : constant := 20;

   --  The version number that Word is, without a leading "v" and without what
   --  follows a "-" or "+", or "" when it is none.
   function Number_In (Word : String) return String is
      First : constant Positive :=
        (if Word /= "" and then Word (Word'First) = 'v' then Word'First + 1
         else Word'First);
      Last  : Natural := First - 1;
   begin
      while Last < Word'Last and then Word (Last + 1) not in '-' | '+' loop
         Last := Last + 1;
      end loop;
      declare
         Number : String renames Word (First .. Last);
      begin
         return
           (if Number'Length in 1 .. Longest_Number
              and then (for all C of Number => C in '0' .. '9' | '.')
              and then Number (Number'First) /= '.'
              and then Number (Number'Last) /= '.'
              and then Ada.Strings.Fixed.Index (Number, "..") = 0
            then Number
            else "");
      end;
   end Number_In;

   --  Whether Word is a version number also without a word that says so,
   --  unlike the 3 in "3 times".
   function Is_Clear_Number (Word : String) return Boolean is
     (Number_In (Word) /= ""
      and then
        (Word (Word'First) = 'v'
         or else Ada.Strings.Fixed.Index (Number_In (Word), ".") > 0));

   --  Whether Word announces a version.
   function Announces (Word : Unbounded_String) return Boolean is
     (Word = "version" or else Word = "--version" or else Word = "-version"
      or else Word = "-v");

   --  Whether one of the two is the other in more detail, as 2.1.357 is 2.1.
   function Is_Same (Left, Right : String) return Boolean is
     (Left = Right
      or else Ada.Strings.Fixed.Index (Left, Right & ".") = Left'First
      or else Ada.Strings.Fixed.Index (Right, Left & ".") = Right'First);

   --  The version numbers that Text gives for one of Names, in their order.
   function Numbers_Of
     (Text : String; Names : Core.Text_Lists.Set)
      return Core.Text_Lists.Vector
   is
      Words  : constant Core.Text_Lists.Vector := Cues.Words_Of (Text);
      Result : Core.Text_Lists.Vector;

      function Is_Name (Place : Integer) return Boolean is
        (Place >= 1 and then Names.Contains (To_String (Words (Place))));
   begin
      for I in 1 .. Words.Last_Index loop
         declare
            Word : constant String  := To_String (Words (I));
            Sign : constant Natural :=
              Ada.Strings.Fixed.Index (Word, "@", Ada.Strings.Backward);
            Rest : String renames Word (Sign + 1 .. Word'Last);
         begin
            if Sign > 0 then
               if Names.Contains (Word (1 .. Sign - 1))
                 and then Is_Clear_Number (Rest)
               then
                  Result.Append (To_Unbounded_String (Number_In (Rest)));
               end if;
            elsif (Is_Name (I - 1) and then Is_Clear_Number (Word))
              or else
                (Is_Name (I - 2) and then Announces (Words (I - 1))
                 and then Number_In (Word) /= "")
            then
               Result.Append (To_Unbounded_String (Number_In (Word)));
            end if;
         end;
      end loop;
      return Result;
   end Numbers_Of;

   --  Says that Text names another version than the one F holds for, or "".
   function Other_Version (F : Fragments.Fragment; Text : String) return String
   is
      Own   : Core.Text_Lists.Vector;
      Names : Core.Text_Lists.Set;
   begin
      for Word of Cues.Words_Of (To_String (F.Version)) loop
         if Number_In (To_String (Word)) /= "" then
            Own.Append (To_Unbounded_String (Number_In (To_String (Word))));
         elsif not Announces (Word) then
            Names.Include (To_String (Word));
         end if;
      end loop;
      if Own.Is_Empty then
         return "";
      end if;
      if Names.Is_Empty then
         for T of F.Triggers loop
            for Term of T.Terms loop
               for Word of Cues.Words_Of (To_String (Term)) loop
                  if not Announces (Word) then
                     Names.Include (To_String (Word));
                  end if;
               end loop;
            end loop;
         end loop;
      end if;
      declare
         Named : constant Core.Text_Lists.Vector := Numbers_Of (Text, Names);
      begin
         return
           (if Named.Is_Empty
              or else
                (for some N of Named =>
                   (for some O of Own =>
                      Is_Same (To_String (N), To_String (O))))
            then ""
            else
              --  Never the whole Version, which is free text.
              "it holds for version " & To_String (Own.First_Element)
              & ", not " & To_String (Named.First_Element));
      end;
   end Other_Version;

   ---------------------------------------------------------------------------
   --  Reasons
   ---------------------------------------------------------------------------

   --  Says what contradicts F, or "". What may not come up at Here is not
   --  named.
   function Opposed
     (B : Base.Base; F : Fragments.Fragment; Here : Unbounded_String)
      return String is
   begin
      for C of B.Open loop
         if C.Target = F.Id or else C.Other = F.Id then
            declare
               Other : constant String :=
                 To_String (if C.Target = F.Id then C.Other else C.Target);
            begin
               return
                 (if B.Fragments.Contains (Other)
                    and then May_Come_Up
                               (B.Fragments (Other).Topic,
                                B.Fragments (Other).Is_Private, Here)
                  then "it contradicts " & Other
                  else "something else contradicts it");
            end;
         end if;
      end loop;
      return "";
   end Opposed;

   --  Whether the note of F changed after F was made from it.
   function Is_Outdated
     (B : Base.Base; F : Fragments.Fragment) return Boolean
   is
      Id     : constant String := To_String (F.Id);
      Source : constant String := To_String (F.Source);
   begin
      if not B.Items.Contains (Source) or else not B.Pasts.Contains (Id) then
         return False;
      end if;
      declare
         Changed : constant Unbounded_String := B.Items (Source).Changed;
         Made    : constant Unbounded_String := B.Pasts (Id).Made;
      begin
         return
           Changed /= "" and then Made /= ""
           and then Experiences.Instant (Changed) > Experiences.Instant (Made);
      end;
   end Is_Outdated;

   --  Whether enough episodes used F, the one that made it not counted.
   function Is_Proven (B : Base.Base; F : Fragments.Fragment) return Boolean is
      Id    : constant String := To_String (F.Id);
      Count : Natural := 0;
   begin
      if B.Pasts.Contains (Id) then
         for User of B.Pasts (Id).Users loop
            if F.Source /= User then
               Count := Count + 1;
            end if;
         end loop;
      end if;
      return Count >= Uses_To_Be_Sure;
   end Is_Proven;

   function Of_Fragment
     (B     : Base.Base;
      F     : Fragments.Fragment;
      Text  : String;
      Here  : Unbounded_String;
      State : Situation) return Certainty
   is
      Id     : constant String := To_String (F.Id);
      Result : Certainty;
   begin
      if B.Pins.Contains (Id) then
         Result.Is_Rule  := True;
         Result.Severity := B.Pins (Id);
         Add (Result.Why, Opposed (B, F, Here));
         return Result;
      end if;

      Add (Result.Why, (if F.Guess then "from a dream" else ""));
      Add (Result.Why, Opposed (B, F, Here));
      if Result.Why /= "" then
         Result.Level := Guess;
         Add (Result.Why, (if F.Foreign then Others_Wrote else ""));
         return Result;
      end if;

      Add (Result.Why, (if F.Foreign then Others_Wrote else ""));
      if Is_Outdated (B, F) then
         Add (Result.Why, "its note changed since");
      end if;
      Add (Result.Why, Other_Version (F, Text));
      if F.Source = "" then
         Add
           (Result.Why, (if Is_Proven (B, F) then "" else "its note is gone"));
      elsif Fragments.Is_Episode (To_String (F.Source)) then
         Add (Result.Why, (if Is_Proven (B, F) then "" else "learned once"));
      end if;
      if Result.Why /= "" then
         Result.Level := Check_First;
      end if;
      return Lowered (Result, State);
   end Of_Fragment;

   function Of_Experience
     (E : Experiences.Experience; State : Situation) return Certainty
   is
      Day    : constant String := To_String (Head (E.Changed, 10));
      Result : Certainty := (Level => Check_First, others => <>);
   begin
      Add
        (Result.Why,
         (case E.Kind is
            when Experiences.Stand                        =>
              "where "
              & (if E.What.Topic = "" then "things"
                 else To_String (E.What.Topic))
              & " stood on ",
            when Experiences.Happened | Experiences.Small => "a memory of ",
            when Experiences.Open_Point                   =>
              "an open point of ",
            when Experiences.Closed_Point                 =>
              "a closed point of ")
         & Day);
      Add (Result.Why, (if E.What.Foreign then Others_Wrote else ""));
      return Lowered (Result, State);
   end Of_Experience;

   function Of_Intention
     (I : Intentions.Intention; State : Situation) return Certainty
   is
      Result : Certainty := (Level => Check_First, others => <>);
   begin
      Add (Result.Why, "an intention of " & To_String (Head (I.Made, 10)));
      return Lowered (Result, State);
   end Of_Intention;

   function Mark (C : Certainty) return String is
      Words : constant String :=
        (if C.Is_Rule
         then
           (case C.Severity is
              when Warn => "Take care",
              when Ask  => "A rule, ask before you break it")
         else
           (case C.Level is
              when Guess       => "A guess",
              when Check_First => "Check first",
              when Sure        => ""));
   begin
      return
        (if Words = "" then ""
         else
           Words
           & (if C.Why = "" then "" else " (" & To_String (C.Why) & ")")
           & ": ");
   end Mark;

end Synapse.Brain.Certainties;
