with Synapse.Core.Frontmatter;
with Synapse.Core.JSON_Logic;
with Synapse.Core.Note_Blocks;
with Synapse.Core.Note_Model;
with Synapse.Core.Patterns;
with Synapse.Core.Schema_Rules;

package body Synapse.Core.Vault_Query is

   use type JSON.Kind;
   use type JSON.Member_Array;

   --  Evaluates Rule against Data; the three ways an evaluation can fail are
   --  one answer: it could not be done.
   procedure Evaluate_Against
     (Rule :     JSON.Value; Data : JSON.Value; Result : out JSON.Value;
      Done : out Boolean)
   is
   begin
      Result := JSON_Logic.Evaluate (Rule, (Data => Data, others => <>));
      Done   := True;
   exception
      when JSON_Logic.Unknown_Operator | JSON_Logic.Invalid_Arguments
        | JSON_Logic.Pattern_Too_Complex =>
         Result := JSON.Null_Value;
         Done   := False;
   end Evaluate_Against;

   function Path_Object (Name : String) return JSON.Value is
     (JSON.Make_Object
        ([
         1 =>
           (Key  => To_Unbounded_String ("path"),
            Item => JSON.Make_String (Name))]));

   function Path_Matches (Filter : JSON.Value; Name : String) return Boolean is
      Matched : JSON.Value;
      Done    : Boolean;
   begin
      Evaluate_Against (Filter, Path_Object (Name), Matched, Done);
      return Done and then JSON_Logic.Truthy (Matched);
   end Path_Matches;

   --  Whether evaluating Rule never looks at anything but `path`, so it gives
   --  the same answer against `{path}` as against the whole tree. Looks for a
   --  `{"var": X}` anywhere in the rule, and X must be exactly the string
   --  `path`: the array form with a default, or a non-string argument, count
   --  as not path only, since no query written here needs either.
   function References_Only_Path (Rule : JSON.Value) return Boolean is
   begin
      case JSON.Kind_Of (Rule) is
         when JSON.JSON_Object =>
            if JSON.Length (Rule) = 1
              and then JSON.Member_Key (Rule, 1) = "var"
            then
               declare
                  Argument : constant JSON.Value := JSON.Member_At (Rule, 1);
               begin
                  return
                    JSON.Kind_Of (Argument) = JSON.JSON_String
                    and then JSON.As_String (Argument) = "path";
               end;
            end if;
            for I in 1 .. JSON.Length (Rule) loop
               if not References_Only_Path (JSON.Member_At (Rule, I)) then
                  return False;
               end if;
            end loop;
            return True;

         when JSON.JSON_Array =>
            for I in 1 .. JSON.Length (Rule) loop
               if not References_Only_Path (JSON.Element (Rule, I)) then
                  return False;
               end if;
            end loop;
            return True;

         when others =>
            return True;
      end case;
   end References_Only_Path;

   --  The clauses of Filter that only ever mention `path`. For a top-level
   --  `and`, its children that qualify: `and` stops at the first falsy child,
   --  which is what makes a failing path-only child proof the row cannot
   --  match (`or` is not symmetric, and nothing here writes that shape). For
   --  anything else the whole filter is one clause when it qualifies, so a
   --  bare `glob` is skipped as well as one wrapped in an `and`.
   function Path_Only_Clauses (Filter : JSON.Value) return Value_Vectors.Vector
   is
      Result : Value_Vectors.Vector;
   begin
      if JSON.Kind_Of (Filter) = JSON.JSON_Object
        and then JSON.Length (Filter) = 1
        and then JSON.Member_Key (Filter, 1) = "and"
      then
         declare
            Children : constant JSON.Value := JSON.Member_At (Filter, 1);
         begin
            if JSON.Kind_Of (Children) = JSON.JSON_Array then
               for I in 1 .. JSON.Length (Children) loop
                  if References_Only_Path (JSON.Element (Children, I)) then
                     Result.Append (JSON.Element (Children, I));
                  end if;
               end loop;
            elsif References_Only_Path (Children) then
               Result.Append (Children);
            end if;
            return Result;
         end;
      end if;
      if References_Only_Path (Filter) then
         Result.Append (Filter);
      end if;
      return Result;
   end Path_Only_Clauses;

   --  Whether Path is Prefix or starts with Prefix and a dot.
   function Path_Under (Path, Prefix : String) return Boolean
   is (Path = Prefix
       or else (Path'Length > Prefix'Length
                and then Path (Path'First .. Path'First + Prefix'Length - 1) =
                  Prefix
                and then Path (Path'First + Prefix'Length) = '.'));

   --  Whether the JsonLogic rule Filter reads `body.blocks` or
   --  `body.sections`. With Fields_Read_Blocks, the only case worth parsing
   --  the body for.
   function Reads_Blocks (Filter : JSON.Value) return Boolean is
     (Schema_Rules.References_Var_Prefix (Filter, "body.blocks")
      or else Schema_Rules.References_Var_Prefix (Filter, "body.sections"));

   --  Whether a field reads either.
   function Fields_Read_Blocks (Fields : Text_Lists.Vector) return Boolean is
   begin
      for Field of Fields loop
         if Path_Under (To_String (Field), "body.blocks")
           or else Path_Under (To_String (Field), "body.sections")
         then
            return True;
         end if;
      end loop;
      return False;
   end Fields_Read_Blocks;

   --  `{blocks, sections}` of Text's body, each `line` counted in the whole
   --  note: the body starts on 1 plus the line feeds before it.
   function Body_Data (Text : String) return JSON.Value is
      LF         : constant Character := Character'Val (10);
      Body_Span  : constant Frontmatter.Span := Frontmatter.Body_After (Text);
      Body_Text  : constant String :=
        Text (Text'First + Body_Span.First .. Text'First + Body_Span.Stop - 1);
      First_Line : Positive := 1;
   begin
      for I in Text'First .. Text'First + Body_Span.First - 1 loop
         if Text (I) = LF then
            First_Line := First_Line + 1;
         end if;
      end loop;
      return
        JSON.Make_Object
          ([(Key  => To_Unbounded_String ("blocks"),
             Item => Note_Blocks.Blocks_JSON (Body_Text, First_Line)),
            (Key  => To_Unbounded_String ("sections"),
             Item => Note_Blocks.Sections_JSON (Body_Text, First_Line))]);
   end Body_Data;

   function Note_Data
     (Path, Text : String; With_Blocks : Boolean := False) return JSON.Value
   is
      Frontmatter : constant JSON.Value :=
        Note_Model.Frontmatter_As_JSON (Text);
      Tags        : constant JSON.Value :=
        (if JSON.Has_Member (Frontmatter, "tags") then
           JSON.Member_Value (Frontmatter, "tags")
         else JSON.Make_Array (JSON.Value_Array'(1 .. 0 => JSON.Null_Value)));
      Plain       : constant JSON.Member_Array :=
        [(Key  => To_Unbounded_String ("path"),
          Item => JSON.Make_String (Path)),
         (Key  => To_Unbounded_String ("content"),
          Item => JSON.Make_String (Text)),
         (Key => To_Unbounded_String ("frontmatter"), Item => Frontmatter),
         (Key => To_Unbounded_String ("tags"), Item => Tags),
         (Key  => To_Unbounded_String ("created_epoch"),
          Item => Note_Model.Epoch_Of (Text, "created")),
         (Key  => To_Unbounded_String ("updated_epoch"),
          Item => Note_Model.Epoch_Of (Text, "updated"))];
   begin
      if not With_Blocks then
         return JSON.Make_Object (Plain);
      end if;
      return
        JSON.Make_Object
          (Plain
           & JSON.Member'
               (Key  => To_Unbounded_String ("body"),
                Item => Body_Data (Text)));
   end Note_Data;

   --  The value of each of Fields in Data, null for one that cannot be read.
   function Projected
     (Data : JSON.Value; Fields : Text_Lists.Vector)
      return Value_Vectors.Vector
   is
      Result : Value_Vectors.Vector;
   begin
      for Field of Fields loop
         declare
            Rule  : constant JSON.Value :=
              JSON.Make_Object
                ([
                 1 =>
                   (Key  => To_Unbounded_String ("var"),
                    Item => JSON.Make_String (To_String (Field)))]);
            Value : JSON.Value;
            Read  : Boolean;
         begin
            Evaluate_Against (Rule, Data, Value, Read);
            Result.Append (if Read then Value else JSON.Null_Value);
         end;
      end loop;
      return Result;
   end Projected;

   --  The rows of the nodes whose name May_Match and whose data Matches; a
   --  node whose name does not is never read.
   function Matching_Rows
     (Source    : in out Synapse.Ports.Store.Store'Class;
      Fields    :        Text_Lists.Vector; With_Blocks : Boolean;
      May_Match : not null access function (Name : String) return Boolean;
      Matches   : not null access function (Data : JSON.Value) return Boolean)
      return Row_Vectors.Vector
   is
      Names  : constant Text_Lists.Vector := Source.List;
      Result : Row_Vectors.Vector;
   begin
      for Name_Item of Names loop
         declare
            Name : constant String := To_String (Name_Item);
         begin
            if May_Match (Name) then
               declare
                  Content : constant Synapse.Ports.Store.Maybe_Text :=
                    Source.Read (Name);
               begin
                  if Content.Found then
                     declare
                        Data : constant JSON.Value :=
                          Note_Data
                            (Name, To_String (Content.Value), With_Blocks);
                     begin
                        if Matches (Data) then
                           Result.Append
                             (Row'(Path   => Name_Item,
                                   Values => Projected (Data, Fields)));
                        end if;
                     end;
                  end if;
               end;
            end if;
         end;
      end loop;
      return Result;
   end Matching_Rows;

   --  Query with a JsonLogic rule.
   function Query_Logic
     (Source : in out Synapse.Ports.Store.Store'Class; Filter : JSON.Value;
      Fields :        Text_Lists.Vector) return Row_Vectors.Vector
   is
      Path_Only : constant Value_Vectors.Vector := Path_Only_Clauses (Filter);

      --  A clause that fails on the name alone proves the row cannot match.
      function May_Match (Name : String) return Boolean is
        (for all Clause of Path_Only => Path_Matches (Clause, Name));

      function Matches (Data : JSON.Value) return Boolean is
         Matched : JSON.Value;
         Done    : Boolean;
      begin
         Evaluate_Against (Filter, Data, Matched, Done);
         return Done and then JSON_Logic.Truthy (Matched);
      end Matches;
   begin
      return
        Matching_Rows
          (Source, Fields,
           Reads_Blocks (Filter) or else Fields_Read_Blocks (Fields),
           May_Match'Access, Matches'Access);
   end Query_Logic;

   --  Query with patterns.
   function Query_Patterns
     (Source : in out Synapse.Ports.Store.Store'Class; Rule : Patterns.Rule;
      Fields :        Text_Lists.Vector) return Row_Vectors.Vector
   is
      Path_Only : constant Patterns.Rule := Patterns.Path_Only (Rule);

      function May_Match (Name : String) return Boolean is
        (Patterns.Fits (Path_Only, Path_Object (Name)));

      function Matches (Data : JSON.Value) return Boolean is
        (Patterns.Fits (Rule, Data));
   begin
      return
        Matching_Rows
          (Source, Fields,
           Patterns.Reads_Body (Rule) or else Fields_Read_Blocks (Fields),
           May_Match'Access, Matches'Access);
   end Query_Patterns;

   function Query
     (Source : in out Synapse.Ports.Store.Store'Class; Filter : JSON.Value;
      Fields :        Text_Lists.Vector) return Row_Vectors.Vector
   is
   begin
      if JSON.Kind_Of (Filter) /= JSON.JSON_Array then
         return Query_Logic (Source, Filter, Fields);
      end if;
      declare
         Read : constant Patterns.Rule_Results.Result :=
           Patterns.From_JSON (Filter, Patterns.Note_Rule);
      begin
         if not Patterns.Rule_Results.Is_Success (Read) then
            return Row_Vectors.Empty_Vector;
         end if;
         return
           Query_Patterns (Source, Patterns.Rule_Results.Value (Read), Fields);
      end;
   end Query;

end Synapse.Core.Vault_Query;
