with Ada.Strings.Fixed;

with AUnit.Assertions;

package body Synapse.Brain.Experiences.Tests is

   use AUnit.Assertions;
   use type Maybe_Experience;

   package Vectors renames Experience_Vectors;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Usual : constant Adapters.Brain_Settings.Settings := (others => <>);

   Now : constant String := "2026-12-23T12:00:00Z";

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Holds (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Two_Digits (N : Natural) return String is
      Image : constant String := Integer'Image (100 + N);
   begin
      return Image (Image'Last - 1 .. Image'Last);
   end Two_Digits;

   --  Noon of a day in December 2026.
   function Noon (Day : Positive) return String is
     ("2026-12-" & Two_Digits (Day) & "T12:00:00Z");

   function Source_Of (Episode : String) return Unbounded_String is
     (+("episode claude:" & Episode));

   --  An experience as a command hands it to Remember.
   function Written
     (Matter  : String;
      At_Time : String          := Now;
      Episode : String          := "s-1";
      Kind    : Experience_Kind := Happened;
      Text    : String          := "It was done, because it was needed.";
      Topic   : String          := "demo") return Experience
   is
      Cue    : Fragments.Trigger;
      Result : Experience;
   begin
      Result.Kind         := Kind;
      Result.Made         := +At_Time;
      Result.Changed      := +At_Time;
      Result.What.Text    := +Text;
      Result.What.Topic   := +Topic;
      Result.What.Source  := Source_Of (Episode);
      if Kind /= Stand then
         Result.What.Title := +Matter;
         Cue.Terms.Append (+Matter);
         Result.What.Triggers.Append (Cue);
      end if;
      return Result;
   end Written;

   --  An experience as it is kept.
   function Kept
     (Id      : String;
      Changed : String          := Now;
      Kind    : Experience_Kind := Happened;
      Marked  : String          := "") return Experience
   is
      Result : Experience := Written (Id, Changed, Kind => Kind);
   begin
      Result.What.Id       := +Id;
      Result.First_Episode := Result.What.Source;
      Result.Marked        := +Marked;
      return Result;
   end Kept;

   --  Remembers E and returns its id.
   function Taken
     (Items    : in out Vectors.Vector;
      E        : Experience;
      Replaces : String                           := "";
      Settings : Adapters.Brain_Settings.Settings := Usual) return String
   is
      Id, Why : Unbounded_String;
   begin
      Remember (Items, E, Replaces, Settings, Id, Why);
      Assert (Why = "", "is taken, but: " & To_String (Why));
      return To_String (Id);
   end Taken;

   --  Checks that E is refused with a reason that holds Part.
   procedure Check_Refused
     (Items    : Vectors.Vector;
      E        : Experience;
      Part     : String;
      Replaces : String := "")
   is
      After   : Vectors.Vector := Items;
      Id, Why : Unbounded_String;
   begin
      Remember (After, E, Replaces, Usual, Id, Why);
      Assert (Holds (To_String (Why), Part), "got: " & To_String (Why));
      Assert (Id = "", "no id");
      Assert (Vectors."=" (After, Items), "nothing changed");
   end Check_Refused;

   function Aged_Alone
     (E : Experience; Acts : Act_Maps.Map := Act_Maps.Empty_Map)
      return Vectors.Vector is
     (Aged ([E], Acts, Now, Usual));

   ---------------------------------------------------------------------------

   procedure A_Line_There_And_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for Kind in Experience_Kind loop
         declare
            E : Experience := Kept ("e-00000001", Kind => Kind);
         begin
            E.What.Text := +("Two" & Character'Val (10) & "lines");
            E.Days      := ["2026-12-21", "2026-12-23"];
            E.Marked    := +Noon (22);
            E.Decided   := +Noon (20);
            declare
               Line : constant String := To_Line (E);
            begin
               Assert
                 (From_Line (Line) = (Found => True, Value => E),
                  "is the same: " & Line);
               Assert
                 (not Holds (Line, [1 => Character'Val (10)]), "is one line");
            end;
         end;
      end loop;
   end A_Line_There_And_Back;

   procedure A_Line_That_Is_None (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Line : String) is
      begin
         Assert (not From_Line (Line).Found, "is none: " & Line);
      end Check;

      Rest : constant String := """fragment"":{""triggers"":[]}}";
   begin
      Assert
        (From_Line ("{""kind"":""small"",""days"":[],""new"":1," & Rest).Found,
         "an unknown member is ignored");
      Check ("");
      Check ("[1]");
      Check ("{""kind"":""small"",""da");
      Check ("{""days"":[]," & Rest);
      Check ("{""kind"":""dreamt"",""days"":[]," & Rest);
      Check ("{""kind"":""small""," & Rest);
      Check ("{""kind"":""small"",""days"":[1]," & Rest);
      Check ("{""kind"":""small"",""days"":[],""made"":7," & Rest);
      Check ("{""kind"":""small"",""days"":[]}");
      Check ("{""kind"":""small"",""days"":[],""fragment"":{}}");
   end A_Line_That_Is_None;

   procedure Secrets_Are_Taken_Out (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      E : Experience := Kept ("e-00000001");
   begin
      E.What.Text  := +"use ghp_made0up";
      E.What.Title := +"token: made0up";
      E.What.Triggers (1).Terms.Append (+"glpat-made0up");
      Assert (not Holds (To_Line (E), "made0up"), "got: " & To_Line (E));
   end Secrets_Are_Taken_Out;

   procedure A_New_One (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items : Vectors.Vector;
      Id    : constant String := Taken (Items, Written ("stop hook"));
      E     : constant Experience := Items (1);
   begin
      Assert
        (Id'Length = 10 and then Id (Id'First .. Id'First + 1) = "e-",
         "got: " & Id);
      Assert (E.What.Id = Id, "has the id");
      Assert (E.First_Episode = Source_Of ("s-1"), "its first episode");
      Assert (E.Days.Length in 1 and then E.Days.Contains ("2026-12-23"),
              "its day");
      Assert
        (E.What.Triggers (1).Id
         = Fragments.Id_For (E.What.Triggers (1), Id),
         "its trigger has an id");
   end A_New_One;

   procedure The_Same_Matter (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items : Vectors.Vector;
      Id    : constant String :=
        Taken (Items, Written ("Stop hook", Noon (20)));
   begin
      Items (1).Marked  := +Noon (20);
      Items (1).Decided := +Noon (19);
      Assert
        (Taken
           (Items,
            Written
              ("stop  hook", Noon (22), "s-2", Closed_Point, "Now closed."))
         = Id,
         "keeps the id");
      Assert (Items.Last_Index = 1, "is replaced");
      Assert (Items (1).Kind = Closed_Point, "the new kind");
      Assert (Items (1).What.Text = "Now closed.", "the new text");
      Assert (Items (1).What.Source = Source_Of ("s-2"), "the new episode");
      Assert (Items (1).First_Episode = Source_Of ("s-1"), "the first one");
      Assert (Items (1).Made = Noon (20), "when it was made");
      Assert (Items (1).Changed = Noon (22), "when it was changed");
      Assert (Items (1).Marked = Noon (20), "the mark");
      Assert (Items (1).Decided = Noon (19), "the decision");
      Assert (Items (1).Days.Length in 2, "both days");

      Assert (Taken (Items, Written ("hook stop")) /= Id, "another order");
      Assert
        (Taken (Items, Written ("stop hook", Topic => "other")) /= Id,
         "another project");
   end The_Same_Matter;

   procedure An_Older_One (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items  : Vectors.Vector;
      Id     : constant String := Taken (Items, Written ("hook", Noon (22)));
      Before : Experience := Items (1);
   begin
      Assert
        (Taken (Items, Written ("hook", Noon (20), "s-2", Text => "Old."))
         = Id,
         "is the same one");
      Before.Days.Include ("2026-12-20");
      Assert (Items (1) = Before, "only its day is added");
   end An_Older_One;

   procedure What_A_Episode_Can_Write (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items  : Vectors.Vector;
      Unused : Unbounded_String;
   begin
      Unused := +Taken (Items, Written ("", Kind => Stand));
      Unused := +Taken (Items, Written ("weather", Kind => Small));
      Check_Refused (Items, Written ("lunch", Kind => Small), "weather");
      Unused := +Taken (Items, Written ("weather", Kind => Small));
      for I in 2 .. 5 loop
         Unused := +Taken (Items, Written ("matter" & I'Image));
      end loop;
      Check_Refused
        (Items, Written ("one more"),
         "there are 5 from this episode already, so another one can only"
         & " replace one of them, by writing on the same matter: weather;"
         & " matter 2; matter 3; matter 4; matter 5");
      Unused := +Taken (Items, Written ("matter 5"));
      Unused := +Taken (Items, Written ("one more", Episode => "s-2"));
      Assert (Items.Last_Index = 7, "the stand, five and one of another");
   end What_A_Episode_Can_Write;

   procedure The_Length_Of_A_Text (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items  : Vectors.Vector;
      Unused : Unbounded_String;
   begin
      Check_Refused
        (Items, Written ("", Kind => Stand, Text => [1 .. 1_201 => 'x']),
         "it has 1201 bytes, more than 1200");
      Check_Refused
        (Items, Written ("hook", Text => [1 .. 601 => 'x']),
         "it has 601 bytes, more than 600");
      Unused :=
        +Taken
           (Items, Written ("", Kind => Stand, Text => [1 .. 1_200 => 'x']));
      Unused := +Taken (Items, Written ("hook", Text => [1 .. 600 => 'x']));
   end The_Length_Of_A_Text;

   procedure A_Stand (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function A_Stand
        (Text : String; Day : Positive; Topic : String := "demo")
         return Experience is
        (Written ("", Noon (Day), "s-2", Stand, Text, Topic));

      Items : Vectors.Vector;
      First : constant String := Taken (Items, A_Stand ("Half done.", 20));
   begin
      Check_Refused (Items, A_Stand ("Done.", 21), First & ", and it is");
      Check_Refused (Items, A_Stand ("Done.", 21), "Half done.");
      Check_Refused (Items, A_Stand ("Done.", 21), First, "e-00000000");
      declare
         --  In the same second, so that only what it replaces is different.
         Second : constant String :=
           Taken (Items, A_Stand ("Done.", 20), Replaces => First);
      begin
         Assert (Second /= First, "a new id");
         Assert (Items.Last_Index = 1, "one stand");
         Assert (Items (1).What.Text = "Done.", "the new text");
         Check_Refused (Items, A_Stand ("Late.", 21), Second, First);
      end;
      Assert
        (Taken (Items, A_Stand ("Begun.", 20, "other")) /= First,
         "another topic has its own");
      declare
         use type Core.Text_Lists.Vector;

         Trip : constant String :=
           Taken (Items, A_Stand ("Booked.", 20, "Tax return"));
         E    : Experience := A_Stand ("Paid.", 21, "Tax return");
      begin
         Assert
           ((for some I of Items =>
               I.What.Id = Trip
               and then Natural (I.What.Triggers.Length) = 1
               and then I.What.Triggers (1).Terms
                        = Core.Text_Lists.Vector'[+"tax", +"return"]),
            "the name of its topic is its trigger");
         E.What.Is_Private := True;
         declare
            Closed : constant String := Taken (Items, E, Replaces => Trip);
         begin
            E.What.Is_Private := False;
            E.What.Text := +"Done.";
            declare
               Last : constant String :=
                 Taken (Items, E, Replaces => Closed);
            begin
               Assert
                 ((for some I of Items =>
                     I.What.Id = Last and then I.What.Is_Private),
                  "one that was private stays private");
            end;
         end;
      end;
      Assert (Items.Last_Index = 3, "three stands");
   end A_Stand;

   --  Whether Items hold an experience with this id.
   function Has (Items : Vectors.Vector; Id : String) return Boolean is
     (for some E of Items => E.What.Id = Id);

   procedure The_Oldest_Goes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items  : Vectors.Vector;
      Unused : Unbounded_String;
   begin
      Items.Append (Kept ("stand", Noon (1), Stand));
      Items.Append (Kept ("marked", Noon (2), Marked => Noon (20)));
      for I in 1 .. 98 loop
         Items.Append (Kept ("id" & I'Image, Noon (10)));
         Items (Items.Last_Index).What.Source := Source_Of ("s" & I'Image);
      end loop;
      Items.Insert (50, Kept ("oldest", Noon (9)));
      Assert (Items.Last_Index = 101, "the stand and 100 others");
      Unused := +Taken (Items, Written ("new", Episode => "s-new"));
      Assert (Items.Last_Index = 101, "as many as before");
      Assert (not Has (Items, "oldest"), "the oldest went");
      Assert (Has (Items, "stand"), "the stand is not counted");
      Assert (Has (Items, "marked"), "a candidate goes last");
      Assert (Has (Items, To_String (Unused)), "the new one is there");

      Items := Aged (Items, Act_Maps.Empty_Map, Now, (Experience_Size => 1,
                                                      others          => <>));
      Assert (Items.Last_Index = 2, "the nap makes room too");
      Assert
        (Has (Items, "stand") and then Has (Items, "marked"),
         "for the stand and the candidate");
   end The_Oldest_Goes;

   procedure The_Lifetimes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for Kind in Experience_Kind loop
         declare
            Is_Short : constant Boolean := Kind in Closed_Point | Small;
            Inside   : constant String  :=
              (if Is_Short then Noon (17) else "2026-11-24T12:00:00Z");
            Outside  : constant String  :=
              (if Is_Short then Noon (15) else "2026-11-22T12:00:00Z");
         begin
            Assert
              (Aged_Alone (Kept ("e", Inside, Kind)).Last_Index = 1,
               Kind'Image & " stays until its end");
            Assert
              (Aged_Alone (Kept ("e", Outside, Kind)).Is_Empty,
               Kind'Image & " goes after it");
         end;
      end loop;
      Assert
        (Aged_Alone (Kept ("e", "yesterday", Marked => Noon (22))).Is_Empty,
         "one without a time goes");
      Assert
        (Aged_Alone (Kept ("e", "2026-12-16T13:30:00+02:00", Small)).Is_Empty,
         "times are compared as instants");
      Assert
        (Aged ([Kept ("e", Noon (1), Small)], Act_Maps.Empty_Map, "", Usual)
           .Last_Index
         = 1,
         "without a time of now nothing goes");
   end The_Lifetimes;

   procedure Three_Days_Mark (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      E : Experience := Kept ("e");
   begin
      E.Days := ["2026-12-20", "2026-12-21"];
      Assert (Aged_Alone (E) (1).Marked = "", "two days do not");
      E.Days.Include ("2026-12-23");
      Assert (Aged_Alone (E) (1).Marked = Now, "three do");
      E.Marked := +Noon (22);
      Assert (Aged_Alone (E) (1).Marked = Noon (22), "a mark stays");
      E.Marked := +"";
      E.Kind   := Stand;
      Assert (Aged_Alone (E) (1).Marked = "", "a stand gets none");
   end Three_Days_Mark;

   --  Two uses of the experience "e" by Episode.
   function Two_Acts (Episode : String) return Act_Maps.Map is
     (["e" =>
         [(Source_Of (Episode), +Noon (21)),
          (Source_Of (Episode), +Noon (22))]]);

   procedure Two_Uses_Mark (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      E    : Experience             := Kept ("e");
      Acts : constant Act_Maps.Map := Two_Acts ("s-2");
   begin
      Assert (Aged_Alone (E, Acts) (1).Marked = Now, "two of another episode");
      Assert
        (Aged_Alone (E, Two_Acts ("s-1")) (1).Marked = "",
         "those of the first episode do not count");
      E.Decided := +Noon (21);
      Assert
        (Aged_Alone (E, Acts) (1).Marked = "",
         "only one is later than the decision");
   end Two_Uses_Mark;

   procedure A_Mark_Holds_For_A_Month (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Old : constant String := "2026-11-01T12:00:00Z";
      E   : Experience      := Kept ("e", Old, Marked => Noon (1));
   begin
      Assert (Aged_Alone (E).Last_Index = 1, "it outlives its time");
      E.Marked := +"2026-11-22T12:00:00Z";
      Assert (Aged_Alone (E).Is_Empty, "and goes when the mark is over");
      E.Changed := +Now;
      E.Days    := ["2026-11-20", "2026-11-21", "2026-11-22"];
      Assert (Aged_Alone (E) (1).Marked = "", "the mark goes");
      Assert (Aged_Alone (E) (1).Days.Is_Empty, "with the days");
      Assert (Aged_Alone (E) (1).Decided = Now, "as decided now");
   end A_Mark_Holds_For_A_Month;

   procedure After_Unmark (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items : Vectors.Vector := [Kept ("e", Marked => Noon (22))];
      Found : Boolean;
   begin
      Items (1).Days := ["2026-12-20", "2026-12-21", "2026-12-22"];
      Unmark (Items, "other", Now, Found);
      Assert (not Found, "there is no such one");
      Assert (Items (1).Marked = Noon (22), "the mark is still there");
      Unmark (Items, "e", Now, Found);
      Assert (Found, "is found");
      Assert (Items (1).Marked = "", "the mark is gone");
      Assert
        (Aged (Items, Two_Acts ("s-2"), Now, Usual) (1).Marked = "",
         "the days and uses of before do not mark it again");
   end After_Unmark;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Experiences");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Line_There_And_Back'Access,
         "A line there and back");
      Register_Routine
        (T, A_Line_That_Is_None'Access,
         "A line that is no experience");
      Register_Routine
        (T, Secrets_Are_Taken_Out'Access,
         "Secrets are taken out");
      Register_Routine
        (T, A_New_One'Access,
         "A new one gets an id and its day");
      Register_Routine
        (T, The_Same_Matter'Access,
         "The same matter replaces and keeps the id");
      Register_Routine
        (T, An_Older_One'Access,
         "An older one adds only its day");
      Register_Routine
        (T, What_A_Episode_Can_Write'Access,
         "An episode writes five and one small one");
      Register_Routine
        (T, The_Length_Of_A_Text'Access,
         "A stand may be longer than the others");
      Register_Routine
        (T, A_Stand'Access,
         "A stand is replaced only by its id");
      Register_Routine
        (T, The_Oldest_Goes'Access,
         "The oldest goes when there is no room");
      Register_Routine
        (T, The_Lifetimes'Access,
         "Each kind has its lifetime");
      Register_Routine
        (T, Three_Days_Mark'Access,
         "Three days make a candidate");
      Register_Routine
        (T, Two_Uses_Mark'Access,
         "Two uses by another episode make a candidate");
      Register_Routine
        (T, A_Mark_Holds_For_A_Month'Access,
         "A mark holds for a month");
      Register_Routine
        (T, After_Unmark'Access,
         "What was before the decision marks no more");
   end Register_Tests;

end Synapse.Brain.Experiences.Tests;
