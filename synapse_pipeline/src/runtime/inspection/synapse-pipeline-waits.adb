package body Synapse.Pipeline.Waits is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;
   package Optional_Text renames Synapse.Core.Optional_Text;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   function Text (Item : Unbounded_String) return JSON.Value is
     (JSON.Make_String (To_String (Item)));

   function Optional_JSON (Item : Optional_Text.Option) return JSON.Value is
     (if Item.Found then JSON.Make_String (To_String (Item.Value))
      else JSON.Null_Value);

   function Number (N : Positive) return JSON.Value is
     (JSON.Make_Integer (Long_Long_Integer (N)));

   function Kind_Name (Item : Wait_Kind) return String is
     (case Item is
        when Question => "question",
        when Edge     => "edge",
        when Command  => "command",
        when Steps    => "steps");

   function To_JSON (Item : Wait) return JSON.Value is
     (JSON.Make_Object
        ([Member ("kind", JSON.Make_String (Kind_Name (Item.Kind))),
          Member ("step", Text (Item.Step)),
          Member ("visit", Number (Item.Visit)),
          Member ("attempt", Number (Item.Attempt)),
          Member ("question", Text (Item.Question)),
          Member
            ("harness", JSON.Make_String (Harnesses.Name_Of (Item.Harness))),
          Member
            ("permissions",
             JSON.Make_String (Permission_Levels.Name_Of (Item.Permissions))),
          Member ("model", Optional_JSON (Item.Model)),
          Member ("effort", Optional_JSON (Item.Effort)),
          Member ("session", Optional_JSON (Item.Session)),
          Member ("directory", Text (Item.Directory)),
          Member ("home", Text (Item.Home)),
          Member ("day", Text (Item.Day)),
          Member ("since", Text (Item.Since))]));

   function From_JSON (Document : JSON.Value) return Wait_Results.Result is
      Result      : Wait;
      Failed_Read : Boolean := False;
      Problem     : Unbounded_String;

      procedure Fail (Where, What : String) is
      begin
         if not Failed_Read then
            Failed_Read := True;
            Problem := To_Unbounded_String (Where & ": " & What);
         end if;
      end Fail;

      function Field (Key : String) return JSON.Value is
      begin
         if Failed_Read then
            null;
         elsif JSON.Kind_Of (Document) /= JSON.JSON_Object then
            Fail ("document", "expected an object");
         elsif not JSON.Has_Member (Document, Key) then
            Fail ("document", "'" & Key & "' is missing");
         else
            return JSON.Member_Value (Document, Key);
         end if;
         return JSON.Null_Value;
      end Field;

      function String_Field (Key : String) return String is
         Item : constant JSON.Value := Field (Key);
      begin
         if Failed_Read then
            return "";
         elsif JSON.Kind_Of (Item) /= JSON.JSON_String then
            Fail ("document." & Key, "expected a string");
            return "";
         end if;
         return JSON.As_String (Item);
      end String_Field;

      function Text_Field (Key : String) return Unbounded_String is
        (To_Unbounded_String (String_Field (Key)));

      function Optional_Field (Key : String) return Optional_Text.Option is
         Item : constant JSON.Value := Field (Key);
      begin
         if Failed_Read or else JSON.Kind_Of (Item) = JSON.JSON_Null then
            return Optional_Text.None;
         elsif JSON.Kind_Of (Item) /= JSON.JSON_String then
            Fail ("document." & Key, "expected a string or null");
            return Optional_Text.None;
         end if;
         return Optional_Text.Of_Value
           (To_Unbounded_String (JSON.As_String (Item)));
      end Optional_Field;

      function Ordinal_Field (Key : String) return Positive is
         Item : constant JSON.Value := Field (Key);
      begin
         if Failed_Read then
            return 1;
         elsif JSON.Kind_Of (Item) /= JSON.JSON_Integer
           or else JSON.As_Integer (Item) not in 1 .. 2_000_000_000
         then
            Fail ("document." & Key, "expected a whole number, 1 or more");
            return 1;
         end if;
         return Positive (JSON.As_Integer (Item));
      end Ordinal_Field;

      Kind_Text : constant String := String_Field ("kind");
   begin
      if Failed_Read then
         null;
      elsif Kind_Text = "question" then
         Result.Kind := Question;
      elsif Kind_Text = "edge" then
         Result.Kind := Edge;
      elsif Kind_Text = "command" then
         Result.Kind := Command;
      elsif Kind_Text = "steps" then
         Result.Kind := Steps;
      else
         Fail
           ("document.kind",
            "expected 'question', 'edge', 'command' or 'steps'");
      end if;
      Result.Step := Text_Field ("step");
      Result.Visit := Ordinal_Field ("visit");
      Result.Attempt := Ordinal_Field ("attempt");
      Result.Question := Text_Field ("question");
      declare
         Name  : constant String := String_Field ("harness");
         Found : constant Harnesses.Kind_Options.Option :=
           Harnesses.Find (Name);
      begin
         if Found.Found then
            Result.Harness := Found.Value;
         elsif not Failed_Read then
            Fail
              ("document.harness",
               "expected one of " & Harnesses.Names);
         end if;
      end;
      declare
         Name  : constant String := String_Field ("permissions");
         Found : constant Permission_Levels.Level_Options.Option :=
           Permission_Levels.Find (Name);
      begin
         if Found.Found then
            Result.Permissions := Found.Value;
         elsif not Failed_Read then
            Fail
              ("document.permissions",
               "expected one of " & Permission_Levels.Names);
         end if;
      end;
      Result.Model := Optional_Field ("model");
      Result.Effort := Optional_Field ("effort");
      Result.Session := Optional_Field ("session");
      Result.Directory := Text_Field ("directory");
      Result.Home := Text_Field ("home");
      Result.Day := Text_Field ("day");
      Result.Since := Text_Field ("since");
      if Failed_Read then
         return Wait_Results.Failure (Problem);
      end if;
      return Wait_Results.Success (Result);
   end From_JSON;

   --  What is wrong with Name as the `by` of a document; empty when nothing
   --  is.
   function By_Problem (Name : JSON.Value) return String is
     (if JSON.Kind_Of (Name) /= JSON.JSON_String
      then "document.by: expected a string"
      elsif not Registry_Store.Is_Run_Name (JSON.As_String (Name))
      then "document.by: expected one line of 1 to 120 characters, "
           & "not only spaces"
      else "");

   function To_JSON (Item : Reply) return JSON.Value is
      Said : constant JSON.Member :=
        (case Item.Kind is
           when Answer   => Member ("answer", Text (Item.Text)),
           when Take     => Member ("take", JSON.Make_Boolean (True)),
           when Attached => Member ("attached", Number (Item.Pid)),
           when Detached => Member ("detached", JSON.Make_Boolean (True)),
           when Done     => Member ("done", JSON.Make_Boolean (True)));
   begin
      if Item.By.Found then
         return JSON.Make_Object ([Said, Member ("by", Text (Item.By.Value))]);
      end if;
      return JSON.Make_Object ([1 => Said]);
   end To_JSON;

   function From_JSON (Document : JSON.Value) return Reply_Results.Result is

      By : Optional_Text.Option;

      function Refused (What : String) return Reply_Results.Result is
        (Reply_Results.Failure (To_Unbounded_String (What)));

      --  A member that can only say yes, and the reply it makes.
      function Flag
        (Key : String; Item : JSON.Value; Made : Reply)
         return Reply_Results.Result is
        (if JSON.Kind_Of (Item) /= JSON.JSON_Boolean
           or else not JSON.As_Boolean (Item)
         then Refused ("document." & Key & ": expected true")
         else Reply_Results.Success (Made));

      --  Where the member that says what the reply is stands: the first one,
      --  or the second when `by` comes before it.
      Said_At : Positive := 1;
   begin
      if JSON.Kind_Of (Document) /= JSON.JSON_Object then
         return Refused ("document: expected an object");
      elsif JSON.Length (Document) /= 1
        and then not (JSON.Length (Document) = 2
                      and then JSON.Has_Member (Document, "by"))
      then
         return Refused
           ("document: expected exactly one of 'answer', 'take', "
            & "'attached', 'detached' or 'done'");
      end if;
      if JSON.Length (Document) = 2 then
         if JSON.Member_Key (Document, 1) = "by" then
            Said_At := 2;
         end if;
         declare
            Key  : constant String := JSON.Member_Key (Document, Said_At);
            Name : constant JSON.Value := JSON.Member_Value (Document, "by");
         begin
            if Key not in "answer" | "take" then
               return Refused
                 ("document: 'by' goes only with 'answer' or 'take'");
            elsif By_Problem (Name) /= "" then
               return Refused (By_Problem (Name));
            end if;
            By := Optional_Text.Of_Value
              (To_Unbounded_String (JSON.As_String (Name)));
         end;
      end if;
      declare
         Key  : constant String := JSON.Member_Key (Document, Said_At);
         Item : constant JSON.Value := JSON.Member_At (Document, Said_At);
      begin
         if Key = "answer" then
            if JSON.Kind_Of (Item) /= JSON.JSON_String then
               return Refused ("document.answer: expected a string");
            elsif JSON.As_String (Item)'Length = 0 then
               return Refused ("document.answer: is empty");
            end if;
            return Reply_Results.Success
              ((Kind => Answer,
                By   => By,
                Text => To_Unbounded_String (JSON.As_String (Item))));
         elsif Key = "attached" then
            if JSON.Kind_Of (Item) /= JSON.JSON_Integer
              or else JSON.As_Integer (Item)
                        not in 1 .. Long_Long_Integer (Positive'Last)
            then
               return Refused
                 ("document.attached: expected a process id, 1 or more");
            end if;
            return Reply_Results.Success
              ((Kind => Attached,
                By   => Optional_Text.None,
                Pid  => Positive (JSON.As_Integer (Item))));
         elsif Key = "take" then
            return Flag (Key, Item, (Kind => Take, By => By));
         elsif Key = "detached" then
            return Flag (Key, Item, (Kind => Detached, others => <>));
         elsif Key = "done" then
            return Flag (Key, Item, (Kind => Done, others => <>));
         end if;
         return Refused ("document: '" & Key & "' is not a reply");
      end;
   end From_JSON;

   function To_JSON (Item : Pause_Request) return JSON.Value is
      Paused : constant JSON.Member :=
        Member ("paused", JSON.Make_Boolean (Item.Paused));
      Since  : constant JSON.Member := Member ("since", Text (Item.Since));
   begin
      if Item.By.Found then
         return JSON.Make_Object
           ([Paused, Member ("by", Text (Item.By.Value)), Since]);
      end if;
      return JSON.Make_Object ([Paused, Since]);
   end To_JSON;

   function From_JSON (Document : JSON.Value) return Pause_Results.Result is

      function Refused (What : String) return Pause_Results.Result is
        (Pause_Results.Failure (To_Unbounded_String (What)));

      Result : Pause_Request;
   begin
      if JSON.Kind_Of (Document) /= JSON.JSON_Object then
         return Refused ("document: expected an object");
      elsif not JSON.Has_Member (Document, "paused") then
         return Refused ("document: 'paused' is missing");
      elsif not JSON.Has_Member (Document, "since") then
         return Refused ("document: 'since' is missing");
      end if;
      declare
         Paused : constant JSON.Value :=
           JSON.Member_Value (Document, "paused");
         Since  : constant JSON.Value :=
           JSON.Member_Value (Document, "since");
      begin
         if JSON.Kind_Of (Paused) /= JSON.JSON_Boolean then
            return Refused ("document.paused: expected true or false");
         elsif JSON.Kind_Of (Since) /= JSON.JSON_String then
            return Refused ("document.since: expected a string");
         end if;
         Result.Paused := JSON.As_Boolean (Paused);
         Result.Since := To_Unbounded_String (JSON.As_String (Since));
      end;
      if JSON.Has_Member (Document, "by") then
         declare
            Name : constant JSON.Value := JSON.Member_Value (Document, "by");
         begin
            if By_Problem (Name) /= "" then
               return Refused (By_Problem (Name));
            end if;
            Result.By := Optional_Text.Of_Value
              (To_Unbounded_String (JSON.As_String (Name)));
         end;
      end if;
      return Pause_Results.Success (Result);
   end From_JSON;

   function Pause_Asked
     (Registry : Registry_Store.Store'Class; Id : String)
      return Pause_Options.Option
   is
      Read : constant Registry_Store.Maybe_Content :=
        Registry.Read_Pause (Id);
   begin
      if not Read.Found then
         return Pause_Options.None;
      end if;
      declare
         Parsed : constant JSON.Parse_Result :=
           JSON.Parse (To_String (Read.Value));
      begin
         if not Parsed.Ok then
            return Pause_Options.None;
         end if;
         declare
            Request : constant Pause_Results.Result :=
              From_JSON (Parsed.Item);
         begin
            return
              (if Pause_Results.Is_Success (Request)
               then Pause_Options.Of_Value (Pause_Results.Value (Request))
               else Pause_Options.None);
         end;
      end;
   end Pause_Asked;

end Synapse.Pipeline.Waits;
