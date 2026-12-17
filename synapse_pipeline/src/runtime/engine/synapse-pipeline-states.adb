with Synapse.Core.Optional_Text;

package body Synapse.Pipeline.States is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;

   function Initial
     (Item : Resolved.Pipeline; Input : JSON.Value) return State
   is
      Result : State;
   begin
      Result.Pipeline := Item.Name;
      for S of Item.Steps loop
         if not S.Is_Handler then
            Result.Current_Step := S.Name;
            exit;
         end if;
      end loop;
      Result.Initial_Input := Input;
      for Ignored of Item.Edges loop
         Result.Fired.Append (0);
      end loop;
      return Result;
   end Initial;

   function Status_Name (Item : Run_Status) return String is
     (case Item is
        when Running   => "running",
        when Asking    => "asking",
        when Completed => "completed",
        when Failed    => "failed");

   function Reported_Status (Item : State) return String is
     (Status_Name
        (if Item.Status = Asking then Running else Item.Status));

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   function Optional_JSON (Item : Synapse.Core.Optional_Text.Option)
      return JSON.Value is
     (if Item.Found then JSON.Make_String (To_String (Item.Value))
      else JSON.Null_Value);

   function Failure_JSON (Item : State) return JSON.Value is
   begin
      if Item.Status /= Failed then
         return JSON.Null_Value;
      end if;
      return JSON.Make_Object
        ([Member
            ("kind", JSON.Make_String (Failures.Name_Of (Item.Failure.Kind))),
         Member ("step", JSON.Make_String (To_String (Item.Failure.Step))),
         Member
           ("message", JSON.Make_String (To_String (Item.Failure.Message))),
         Member ("reset", Optional_JSON (Item.Failure.Reset))]);
   end Failure_JSON;

   function Number (N : Natural) return JSON.Value is
     (JSON.Make_Integer (Long_Long_Integer (N)));

   function Caught_JSON (Item : Caught_Failure) return JSON.Value is
     (JSON.Make_Object
        ([Member
            ("kind", JSON.Make_String (Failures.Name_Of (Item.Failure.Kind))),
          Member ("step", JSON.Make_String (To_String (Item.Failure.Step))),
          Member ("visit", Number (Item.Visit)),
          Member
            ("message", JSON.Make_String (To_String (Item.Failure.Message))),
          Member
            ("child",
             (if Length (Item.Child) = 0 then JSON.Null_Value
              else JSON.Make_String (To_String (Item.Child))))]))
   with Pre => Item.Present;

   function Counts_JSON (Counts : Routing.Count_Vectors.Vector)
      return JSON.Value
   is
      Items : JSON.Value_Array (1 .. Natural (Counts.Length));
   begin
      for I in Items'Range loop
         Items (I) := Number (Counts (I));
      end loop;
      return JSON.Make_Array (Items);
   end Counts_JSON;

   function Question_Members (Item : Question) return JSON.Member_Array is
     (if Item.Ask
      then
        [Member ("edge", Number (Item.Edge - 1)),
         Member ("from", JSON.Make_String (To_String (Item.From))),
         Member ("to", JSON.Make_String (To_String (Item.To))),
         Member ("ask", JSON.Make_Boolean (True))]
      else
        [Member ("edge", Number (Item.Edge - 1)),
         Member ("from", JSON.Make_String (To_String (Item.From))),
         Member ("to", JSON.Make_String (To_String (Item.To))),
         Member ("extension", Number (Item.Extension)),
         Member ("max_extensions", Number (Item.Max_Extensions))]);

   function To_JSON (Item : State) return JSON.Value is
      use type JSON.Member_Array;

      Last : JSON.Value_Array (1 .. Natural (Item.Last_Values.Length));

      --  One member, or none: what is written only by a run that has
      --  something to say with it.
      function Written_If
        (Present : Boolean; Key : String; Value : JSON.Value)
         return JSON.Member_Array
      is
         One : constant JSON.Member_Array (1 .. 1) :=
           [1 => Member (Key, Value)];
      begin
         return One (1 .. (if Present then 1 else 0));
      end Written_If;
   begin
      for I in Last'Range loop
         Last (I) :=
           (if Item.Last_Values (I).Found
            then JSON.Make_Integer (Item.Last_Values (I).Value)
            else JSON.Null_Value);
      end loop;
      declare
         Head : constant JSON.Member_Array :=
           [Member ("format", JSON.Make_String (Format)),
            Member
              ("pipeline", JSON.Make_String (To_String (Item.Pipeline))),
            Member
              ("status", JSON.Make_String (Status_Name (Item.Status))),
            Member
              ("current_step",
               JSON.Make_String (To_String (Item.Current_Step))),
            Member ("initial_input", Item.Initial_Input),
            Member ("previous_output", Item.Previous_Output),
            Member ("fired", Counts_JSON (Item.Fired)),
            Member ("steps_run", Number (Item.Steps_Run))];
         Kept : constant JSON.Member_Array :=
           Written_If
             (Last'Length > 0, "last_values", JSON.Make_Array (Last));
         Free : constant JSON.Member_Array :=
           Written_If
             (Item.Uncounted_Steps > 0, "uncounted_steps",
              Number (Item.Uncounted_Steps));
         Used : constant JSON.Member_Array :=
           Written_If
             (not Item.Extensions.Is_Empty, "extensions",
              Counts_JSON (Item.Extensions));
         Told : constant JSON.Member_Array :=
           Written_If
             (Item.Instructed > 0, "instructed", Number (Item.Instructed));
         More : constant JSON.Member_Array :=
           Written_If
             (Item.Extra_Steps > 0, "extra_steps", Number (Item.Extra_Steps));
         Open : constant JSON.Member_Array :=
           Written_If
             (Item.Status = Asking, "asking",
              JSON.Make_Object (Question_Members (Item.Asked)));
         Tail : constant JSON.Member_Array (1 .. 1) :=
           [1 => Member ("failure", Failure_JSON (Item))];
         Held : constant JSON.Member_Array :=
           Written_If
             (Item.Caught.Present, "caught",
              (if Item.Caught.Present then Caught_JSON (Item.Caught)
               else JSON.Null_Value));
      begin
         return JSON.Make_Object
           (Head & Kept & Free & Used & Told & More & Open & Tail & Held);
      end;
   end To_JSON;

   function To_Text (Item : State) return String is
     (JSON.To_String (To_JSON (Item)));

   function From_JSON (Document : JSON.Value) return State_Results.Result is
      Result  : State;
      Failed_Read : Boolean := False;
      Problem : Unbounded_String;

      procedure Fail (Where, What : String) is
      begin
         if not Failed_Read then
            Failed_Read := True;
            Problem := To_Unbounded_String (Where & ": " & What);
         end if;
      end Fail;

      function Image (N : Natural) return String is
         Text : constant String := Natural'Image (N);
      begin
         return Text (Text'First + 1 .. Text'Last);
      end Image;

      function Field
        (Object : JSON.Value; Key, Where : String) return JSON.Value is
      begin
         if JSON.Kind_Of (Object) /= JSON.JSON_Object then
            Fail (Where, "expected an object");
         elsif not JSON.Has_Member (Object, Key) then
            Fail (Where, "'" & Key & "' is missing");
         else
            return JSON.Member_Value (Object, Key);
         end if;
         return JSON.Null_Value;
      end Field;

      function String_Field
        (Object : JSON.Value; Key, Where : String) return String
      is
         Item : constant JSON.Value := Field (Object, Key, Where);
      begin
         if Failed_Read then
            return "";
         elsif JSON.Kind_Of (Item) /= JSON.JSON_String then
            Fail (Where & "." & Key, "expected a string");
            return "";
         end if;
         return JSON.As_String (Item);
      end String_Field;

      function Count_Of (Item : JSON.Value; Where : String) return Natural is
      begin
         if JSON.Kind_Of (Item) /= JSON.JSON_Integer
           or else JSON.As_Integer (Item) not in 0 .. 2_000_000_000
         then
            Fail (Where, "expected a whole number, 0 or more");
            return 0;
         end if;
         return Natural (JSON.As_Integer (Item));
      end Count_Of;

      --  A whole number, 1 or more.
      function Ordinal_Field
        (Object : JSON.Value; Key, Where : String) return Positive
      is
         Item  : constant JSON.Value := Field (Object, Key, Where);
         Count : Natural := 0;
      begin
         if not Failed_Read then
            Count := Count_Of (Item, Where & "." & Key);
         end if;
         if not Failed_Read and then Count = 0 then
            Fail (Where & "." & Key, "expected a whole number, 1 or more");
         end if;
         return Positive'Max (Count, 1);
      end Ordinal_Field;

      --  The list Item, of one count per edge, appended to Into.
      procedure Read_Counts
        (Item  : JSON.Value;
         Where : String;
         Into  : in out Routing.Count_Vectors.Vector) is
      begin
         if JSON.Kind_Of (Item) /= JSON.JSON_Array then
            Fail (Where, "expected a list");
            return;
         end if;
         for I in 1 .. JSON.Length (Item) loop
            Into.Append
              (Count_Of
                 (JSON.Element (Item, I), Where & "[" & Image (I) & "]"));
            exit when Failed_Read;
         end loop;
      end Read_Counts;

      procedure Read_Question (Item : JSON.Value; Into : out Question) is
         Where : constant String := "document.asking";
         Index : constant JSON.Value := Field (Item, "edge", Where);
      begin
         Into := (others => <>);
         if not Failed_Read then
            Into.Edge := Count_Of (Index, Where & ".edge") + 1;
         end if;
         Into.From :=
           To_Unbounded_String (String_Field (Item, "from", Where));
         Into.To := To_Unbounded_String (String_Field (Item, "to", Where));
         if not Failed_Read and then JSON.Has_Member (Item, "ask") then
            declare
               Ask : constant JSON.Value := JSON.Member_Value (Item, "ask");
            begin
               if JSON.Kind_Of (Ask) /= JSON.JSON_Boolean
                 or else not JSON.As_Boolean (Ask)
               then
                  Fail (Where & ".ask", "expected true");
               elsif JSON.Has_Member (Item, "extension")
                 or else JSON.Has_Member (Item, "max_extensions")
               then
                  Fail
                    (Where,
                     "a question about an edge with Ask has no extension");
               else
                  Into.Ask := True;
               end if;
            end;
            return;
         end if;
         Into.Extension := Ordinal_Field (Item, "extension", Where);
         Into.Max_Extensions :=
           Ordinal_Field (Item, "max_extensions", Where);
         if not Failed_Read and then Into.Extension > Into.Max_Extensions
         then
            Fail (Where & ".extension", "more than max_extensions");
         end if;
      end Read_Question;

      Status_Text : Unbounded_String;
   begin
      if String_Field (Document, "format", "document") /= Format
        and then not Failed_Read
      then
         Fail ("format", "expected '" & Format & "'");
      end if;
      Result.Pipeline :=
        To_Unbounded_String (String_Field (Document, "pipeline", "document"));
      Status_Text :=
        To_Unbounded_String (String_Field (Document, "status", "document"));
      if not Failed_Read then
         if To_String (Status_Text) = "running" then
            Result.Status := Running;
         elsif To_String (Status_Text) = "asking" then
            Result.Status := Asking;
         elsif To_String (Status_Text) = "completed" then
            Result.Status := Completed;
         elsif To_String (Status_Text) = "failed" then
            Result.Status := Failed;
         else
            Fail
              ("document.status",
               "expected 'running', 'asking', 'completed' or 'failed'");
         end if;
      end if;
      Result.Current_Step :=
        To_Unbounded_String
          (String_Field (Document, "current_step", "document"));
      Result.Initial_Input := Field (Document, "initial_input", "document");
      Result.Previous_Output :=
        Field (Document, "previous_output", "document");
      Result.Steps_Run :=
        Count_Of (Field (Document, "steps_run", "document"),
                  "document.steps_run");
      declare
         Fired : constant JSON.Value := Field (Document, "fired", "document");
      begin
         if not Failed_Read then
            Read_Counts (Fired, "document.fired", Result.Fired);
         end if;
      end;
      if not Failed_Read and then JSON.Has_Member (Document, "extensions")
      then
         Read_Counts
           (JSON.Member_Value (Document, "extensions"), "document.extensions",
            Result.Extensions);
      end if;
      if not Failed_Read and then JSON.Has_Member (Document, "instructed")
      then
         Result.Instructed :=
           Count_Of (JSON.Member_Value (Document, "instructed"),
                     "document.instructed");
      end if;
      if not Failed_Read and then JSON.Has_Member (Document, "extra_steps")
      then
         Result.Extra_Steps :=
           Count_Of (JSON.Member_Value (Document, "extra_steps"),
                     "document.extra_steps");
      end if;
      if not Failed_Read then
         if Result.Status = Asking then
            declare
               Asked : constant JSON.Value :=
                 Field (Document, "asking", "document");
            begin
               if not Failed_Read then
                  Read_Question (Asked, Result.Asked);
               end if;
            end;
         elsif JSON.Has_Member (Document, "asking") then
            Fail ("document.asking", "a run that is not asking has none");
         end if;
      end if;
      if not Failed_Read
        and then JSON.Has_Member (Document, "uncounted_steps")
      then
         Result.Uncounted_Steps :=
           Count_Of (JSON.Member_Value (Document, "uncounted_steps"),
                     "document.uncounted_steps");
         if not Failed_Read
           and then Result.Uncounted_Steps > Result.Steps_Run
         then
            Fail ("document.uncounted_steps", "more than steps_run");
         end if;
      end if;
      if not Failed_Read and then JSON.Has_Member (Document, "last_values")
      then
         declare
            Last : constant JSON.Value :=
              JSON.Member_Value (Document, "last_values");
         begin
            if JSON.Kind_Of (Last) /= JSON.JSON_Array then
               Fail ("document.last_values", "expected a list");
            else
               for I in 1 .. JSON.Length (Last) loop
                  declare
                     Item : constant JSON.Value := JSON.Element (Last, I);
                  begin
                     if JSON.Kind_Of (Item) = JSON.JSON_Integer then
                        Result.Last_Values.Append
                          (Routing.Compared'
                             (Found => True, Value => JSON.As_Integer (Item)));
                     elsif JSON.Kind_Of (Item) = JSON.JSON_Null then
                        Result.Last_Values.Append
                          (Routing.Compared'(Found => False));
                     else
                        Fail
                          ("document.last_values[" & Image (I) & "]",
                           "expected a whole number or null");
                     end if;
                  end;
                  exit when Failed_Read;
               end loop;
            end if;
         end;
      end if;
      declare
         Cause : constant JSON.Value :=
           Field (Document, "failure", "document");
      begin
         if Failed_Read then
            null;
         elsif Result.Status = Failed then
            declare
               Kind_Text : constant String :=
                 String_Field (Cause, "kind", "document.failure");
               Kind      : constant Failures.Kind_Options.Option :=
                 Failures.Find (Kind_Text);
            begin
               if not Failed_Read and then not Kind.Found then
                  Fail
                    ("document.failure.kind",
                     "'" & Kind_Text & "' is not a kind of failure");
               elsif Kind.Found then
                  Result.Failure.Kind := Kind.Value;
                  Result.Failure.Step :=
                    To_Unbounded_String
                      (String_Field (Cause, "step", "document.failure"));
                  Result.Failure.Message :=
                    To_Unbounded_String
                      (String_Field (Cause, "message", "document.failure"));
                  declare
                     Reset : constant JSON.Value :=
                       Field (Cause, "reset", "document.failure");
                  begin
                     if not Failed_Read
                       and then JSON.Kind_Of (Reset) = JSON.JSON_String
                     then
                        Result.Failure.Reset :=
                          Synapse.Core.Optional_Text.Of_Value
                            (To_Unbounded_String (JSON.As_String (Reset)));
                     elsif not Failed_Read
                       and then JSON.Kind_Of (Reset) /= JSON.JSON_Null
                     then
                        Fail
                          ("document.failure.reset",
                           "expected a string or null");
                     end if;
                  end;
               end if;
            end;
         elsif JSON.Kind_Of (Cause) /= JSON.JSON_Null then
            Fail ("document.failure", "a run that has not failed has none");
         end if;
      end;
      if not Failed_Read and then JSON.Has_Member (Document, "caught") then
         declare
            Where     : constant String := "document.caught";
            Held      : constant JSON.Value :=
              JSON.Member_Value (Document, "caught");
            Kind_Text : constant String := String_Field (Held, "kind", Where);
            Kind      : constant Failures.Kind_Options.Option :=
              Failures.Find (Kind_Text);
            Caught    : Caught_Failure (Present => True);
         begin
            if not Failed_Read and then not Kind.Found then
               Fail
                 (Where & ".kind",
                  "'" & Kind_Text & "' is not a kind of failure");
            elsif Kind.Found then
               Caught.Failure.Kind := Kind.Value;
            end if;
            Caught.Failure.Step :=
              To_Unbounded_String (String_Field (Held, "step", Where));
            Caught.Visit := Ordinal_Field (Held, "visit", Where);
            Caught.Failure.Message :=
              To_Unbounded_String (String_Field (Held, "message", Where));
            declare
               Child : constant JSON.Value := Field (Held, "child", Where);
            begin
               if Failed_Read then
                  null;
               elsif JSON.Kind_Of (Child) = JSON.JSON_String then
                  Caught.Child := To_Unbounded_String (JSON.As_String (Child));
               elsif JSON.Kind_Of (Child) /= JSON.JSON_Null then
                  Fail (Where & ".child", "expected a string or null");
               end if;
            end;
            Result.Caught := Caught;
         end;
      end if;
      if Failed_Read then
         return State_Results.Failure (Problem);
      end if;
      return State_Results.Success (Result);
   end From_JSON;

   function Parse (Text : String) return State_Results.Result is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      if not Parsed.Ok then
         return State_Results.Failure
           (To_Unbounded_String
              ("not JSON: " & JSON.Parse_Error_Kind'Image (Parsed.Error)
               & " at byte" & Natural'Image (Parsed.Offset)));
      end if;
      return From_JSON (Parsed.Item);
   end Parse;

end Synapse.Pipeline.States;
