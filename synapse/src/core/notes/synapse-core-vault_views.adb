with Ada.Containers;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;

with Synapse.Core.Language;
with Synapse.Core.Patterns;
with Synapse.Core.Text_Lists;

package body Synapse.Core.Vault_Views is

   use Ada.Strings.Unbounded;

   package Language renames Synapse.Core.Language;
   package Parser renames Synapse.Core.Language.Parser;

   use type Language.Value_Kind;
   use type Synapse.Core.JSON.Kind;

   function Vault_Grammar return Parser.Grammar is
      Result : Parser.Grammar;
   begin
      Result.Kinds.Append
        (Parser.Kind_Rule'(Keyword  => To_Unbounded_String ("View"),
                           Has_Body => False,
                           others   => <>));
      Result.Kinds.Append
        (Parser.Kind_Rule'(Keyword  => To_Unbounded_String ("Report"),
                           Has_Body => True,
                           others   => <>));
      Result.Item_Noun := To_Unbounded_String ("section");
      Result.Allows_Chains := False;
      Result.Reserved.Append (To_Unbounded_String ("View"));
      Result.Reserved.Append (To_Unbounded_String ("Report"));
      return Result;
   end Vault_Grammar;

   Grammar : constant Parser.Grammar := Vault_Grammar;

   function Kind_Name (Kind : Language.Value_Kind) return String is
     (case Kind is
        when Language.Name_Value    => "a name",
        when Language.String_Value  => "a string",
        when Language.Integer_Value => "an integer",
        when Language.JSON_Value    => "a JSON value",
        when Language.Pattern_Value => "a list of patterns");

   function At_Name
     (Item : Language.Attribute; Message : String)
      return Source_Errors.Source_Error
   is (Source_Errors.Make (Message, Item.Name.Line, Item.Name.Column));

   function At_Value
     (Item : Language.Attribute; Message : String)
      return Source_Errors.Source_Error
   is (Source_Errors.Make (Message, Item.Item.Line, Item.Item.Column));

   function At_Reference
     (Where : Language.Reference; Message : String)
      return Source_Errors.Source_Error
   is (Source_Errors.Make (Message, Where.Line, Where.Column));

   --  `Ready_Without_Task` read as "Ready Without Task".
   function Default_Title (Id : String) return String is
     (Ada.Strings.Fixed.Translate
        (Id, Ada.Strings.Maps.To_Mapping ("_", " ")));

   --  Where a definition or a section is checked: what it is called in
   --  messages, and which attributes it takes.
   type Context is (View_Context, Report_Context, Section_Context);

   function Noun (Where : Context) return String is
     (case Where is
        when View_Context    => "a view",
        when Report_Context  => "a report",
        when Section_Context => "a section");

   --  The attributes of a view, which an inline section takes too.
   function Is_View_Attribute (Name : String) return Boolean is
     (Name in "Where" | "Fields" | "Sort" | "Order" | "Limit");

   function Takes (Where : Context; Name : String) return Boolean is
     (case Where is
        when View_Context    =>
          Name = "Description" or else Is_View_Attribute (Name),
        when Report_Context  => Name = "Description",
        when Section_Context =>
          Name in "View" | "Title" or else Is_View_Attribute (Name));

   --  The kind of value Name takes. Where also takes patterns; see
   --  Check_Names.
   function Wanted (Name : String) return Language.Value_Kind is
     (if Name in "Where" | "Fields" then Language.JSON_Value
      elsif Name in "Order" | "View" then Language.Name_Value
      elsif Name = "Limit" then Language.Integer_Value
      else Language.String_Value);

   --  The first problem with the attribute list Items, read in Where, or
   --  none. Each attribute must be known there, given once and of the right
   --  kind of value.
   function Check_Names
     (Items : Language.Attribute_Vectors.Vector; Where : Context)
      return Error_Options.Option
   is
   begin
      for I in Items.First_Index .. Items.Last_Index loop
         declare
            Item : constant Language.Attribute := Items (I);
            Name : constant String := To_String (Item.Name.Name);
         begin
            if not Takes (Where, Name) then
               return Error_Options.Of_Value
                 (At_Name
                    (Item,
                     "'" & Name & "' is not an attribute of "
                     & Noun (Where)));
            end if;
            for J in Items.First_Index .. I - 1 loop
               if Items (J).Name.Name = Item.Name.Name then
                  return Error_Options.Of_Value
                    (At_Name (Item, "'" & Name & "' is given twice"));
               end if;
            end loop;
            if Name = "Where" then
               if Item.Item.Kind /= Language.Pattern_Value
                 and then
                   (Item.Item.Kind /= Language.JSON_Value
                    or else Synapse.Core.JSON.Kind_Of (Item.Item.Json)
                            /= Synapse.Core.JSON.JSON_Object)
               then
                  return Error_Options.Of_Value
                    (At_Value
                       (Item,
                        "'Where' takes a list of patterns or a JSON object, "
                        & "a JsonLogic rule"));
               end if;
            elsif Item.Item.Kind /= Wanted (Name) then
               return Error_Options.Of_Value
                 (At_Value
                    (Item,
                     "'" & Name & "' takes " & Kind_Name (Wanted (Name))
                     & ", not " & Kind_Name (Item.Item.Kind)));
            end if;
         end;
      end loop;
      return Error_Options.None;
   end Check_Names;

   --  Whether Items has an attribute called Name.
   function Has (Items : Language.Attribute_Vectors.Vector; Name : String)
      return Boolean
   is
   begin
      for Item of Items loop
         if To_String (Item.Name.Name) = Name then
            return True;
         end if;
      end loop;
      return False;
   end Has;

   --  Reads the view attributes of Items (already checked by Check_Names)
   --  into Into, checking their values. Owner is where a missing `Where` or
   --  `Fields` is reported, Owner_Noun what it is called.
   function Read_View_Attributes
     (Items      : Language.Attribute_Vectors.Vector;
      Owner      : Language.Reference;
      Owner_Noun : String;
      Into       : in out View) return Error_Options.Option
   is
   begin
      for Item of Items loop
         declare
            Name : constant String := To_String (Item.Name.Name);
         begin
            if Name = "Description" then
               Into.Description := Item.Item.Text;

            elsif Name = "Where" then
               if Item.Item.Kind = Language.Pattern_Value then
                  declare
                     Rule : constant Patterns.Rule_Results.Result :=
                       Patterns.Read (Item.Item.Terms, Patterns.Note_Rule);
                  begin
                     if not Patterns.Rule_Results.Is_Success (Rule) then
                        return Error_Options.Of_Value
                          (Patterns.Rule_Results.Error (Rule));
                     end if;
                     Into.Where :=
                       Patterns.To_JSON (Patterns.Rule_Results.Value (Rule));
                  end;
               else
                  Into.Where := Item.Item.Json;
               end if;

            elsif Name = "Fields" then
               declare
                  List : constant Synapse.Core.JSON.Value := Item.Item.Json;
                  Bad  : Boolean :=
                    Synapse.Core.JSON.Kind_Of (List)
                    /= Synapse.Core.JSON.JSON_Array;
               begin
                  if not Bad then
                     for K in 1 .. Synapse.Core.JSON.Length (List) loop
                        declare
                           Field : constant Synapse.Core.JSON.Value :=
                             Synapse.Core.JSON.Element (List, K);
                        begin
                           if Synapse.Core.JSON.Kind_Of (Field)
                              /= Synapse.Core.JSON.JSON_String
                             or else
                               Synapse.Core.JSON.As_String (Field) = ""
                           then
                              Bad := True;
                              exit;
                           end if;
                           Into.Fields.Append
                             (To_Unbounded_String
                                (Synapse.Core.JSON.As_String (Field)));
                        end;
                     end loop;
                  end if;
                  if Bad then
                     return Error_Options.Of_Value
                       (At_Value
                          (Item,
                           "'Fields' takes a JSON array of field paths, "
                           & "each a non-empty string"));
                  end if;
               end;

            elsif Name = "Sort" then
               if Length (Item.Item.Text) = 0 then
                  return Error_Options.Of_Value
                    (At_Value (Item, "'Sort' takes a field path, not """""));
               end if;
               Into.Sort := Item.Item.Text;

            elsif Name = "Order" then
               if To_String (Item.Item.Name) = "Ascending" then
                  Into.Order := Ascending;
               elsif To_String (Item.Item.Name) = "Descending" then
                  Into.Order := Descending;
               else
                  return Error_Options.Of_Value
                    (At_Value
                       (Item,
                        "'Order' takes Ascending or Descending, not '"
                        & To_String (Item.Item.Name) & "'"));
               end if;

            elsif Name = "Limit" then
               --  A limit only trims the output, so it has no upper bound
               --  but the one that keeps it a Natural.
               if Item.Item.Number
                 not in 1 .. Long_Long_Integer (Natural'Last)
               then
                  return Error_Options.Of_Value
                    (At_Value
                       (Item,
                        "'Limit' takes a whole number of 1 or more, not"
                        & Item.Item.Number'Image));
               end if;
               Into.Limit := Natural (Item.Item.Number);
            end if;
         end;
      end loop;
      if not Has (Items, "Where") then
         return Error_Options.Of_Value
           (At_Reference (Owner, Owner_Noun & " needs 'Where'"));
      elsif not Has (Items, "Fields") then
         return Error_Options.Of_Value
           (At_Reference (Owner, Owner_Noun & " needs 'Fields'"));
      end if;
      return Error_Options.None;
   end Read_View_Attributes;

   function Read_Section
     (Item : Language.Item; File : String; Into : out Section)
      return Error_Options.Option
   is
      Problem : Error_Options.Option := Check_Names (Item.Attributes,
                                                     Section_Context);
      Id      : constant String := To_String (Item.Name.Name);
   begin
      Into := (Id => Item.Name.Name, Title => Null_Unbounded_String,
               others => <>);
      if Problem.Found then
         return Problem;
      end if;
      Into.Title := To_Unbounded_String (Default_Title (Id));

      for Attribute of Item.Attributes loop
         if To_String (Attribute.Name.Name) = "Title" then
            Into.Title := Attribute.Item.Text;
         elsif To_String (Attribute.Name.Name) = "View" then
            Into.Uses_View := True;
            Into.View_Name := Attribute.Item.Name;
            Into.View_Line := Attribute.Item.Line;
            Into.View_Column := Attribute.Item.Column;
         end if;
      end loop;

      if Into.Uses_View then
         for Attribute of Item.Attributes loop
            if Is_View_Attribute (To_String (Attribute.Name.Name)) then
               return Error_Options.Of_Value
                 (At_Name
                    (Attribute,
                     "the section '" & Id & "' names a view, so it cannot "
                     & "also give '" & To_String (Attribute.Name.Name)
                     & "'"));
            end if;
         end loop;
         return Error_Options.None;
      end if;

      if not Has (Item.Attributes, "Where") then
         return Error_Options.Of_Value
           (At_Reference
              (Item.Name,
               "the section '" & Id & "' needs either 'View' or 'Where'"));
      end if;
      Into.Inline.Id := Item.Name.Name;
      Into.Inline.File := To_Unbounded_String (File);
      Problem :=
        Read_View_Attributes
          (Item.Attributes, Item.Name, "the section '" & Id & "'",
           Into.Inline);
      return Problem;
   end Read_Section;

   function Checked
     (Parsed : Language.Definition; File : String) return Read_Results.Result
   is
      Keyword : constant String := To_String (Parsed.Keyword.Name);
      Problem : Error_Options.Option;
   begin
      if Keyword = "View" then
         declare
            Made : View :=
              (Id => Parsed.Name.Name, File => To_Unbounded_String (File),
               others => <>);
         begin
            Problem := Check_Names (Parsed.Attributes, View_Context);
            if not Problem.Found then
               Problem :=
                 Read_View_Attributes
                   (Parsed.Attributes, Parsed.Name,
                    "the view '" & To_String (Parsed.Name.Name) & "'",
                    Made);
            end if;
            if Problem.Found then
               return Read_Results.Failure (Problem.Value);
            end if;
            return Read_Results.Success
              ((Kind => View_Definition, The_View => Made));
         end;
      end if;

      declare
         Made : Report :=
           (Id => Parsed.Name.Name, File => To_Unbounded_String (File),
            others => <>);
      begin
         Problem := Check_Names (Parsed.Attributes, Report_Context);
         if Problem.Found then
            return Read_Results.Failure (Problem.Value);
         end if;
         for Attribute of Parsed.Attributes loop
            Made.Description := Attribute.Item.Text;
         end loop;
         for Item of Parsed.Items loop
            for Earlier of Made.Sections loop
               if Earlier.Id = Item.Name.Name then
                  return Read_Results.Failure
                    (At_Reference
                       (Item.Name,
                        "the section '" & To_String (Item.Name.Name)
                        & "' is given twice"));
               end if;
            end loop;
            declare
               One : Section;
            begin
               Problem := Read_Section (Item, File, One);
               if Problem.Found then
                  return Read_Results.Failure (Problem.Value);
               end if;
               Made.Sections.Append (One);
            end;
         end loop;
         return Read_Results.Success
           ((Kind => Report_Definition, The_Report => Made));
      end;
   end Checked;

   function In_File
     (Error : Source_Errors.Source_Error; File : String)
      return Source_Errors.Source_Error
   is (if File = "" then Error else Source_Errors.With_File (Error, File));

   function Read (Source : String; File : String) return Read_Results.Result
   is
      Parsed : constant Parser.Parse_Results.Result :=
        Parser.Parse_Source (Source, Grammar);
   begin
      if not Parser.Parse_Results.Is_Success (Parsed) then
         return Read_Results.Failure
           (In_File (Parser.Parse_Results.Error (Parsed), File));
      end if;
      declare
         Result : constant Read_Results.Result :=
           Checked (Parser.Parse_Results.Value (Parsed), File);
      begin
         if Read_Results.Is_Success (Result) then
            return Result;
         end if;
         return Read_Results.Failure
           (In_File (Read_Results.Error (Result), File));
      end;
   end Read;

   function Resolve
     (Item : in out Report; Views : View_Vectors.Vector)
      return Error_Options.Option
   is
   begin
      for One of Item.Sections loop
         if One.Uses_View then
            declare
               Found : Boolean := False;
            begin
               for Candidate of Views loop
                  if Candidate.Id = One.View_Name then
                     One.Inline := Candidate;
                     Found := True;
                     exit;
                  end if;
               end loop;
               if not Found then
                  return Error_Options.Of_Value
                    (In_File
                       (Source_Errors.Make
                          ("unknown view '" & To_String (One.View_Name)
                           & "'", One.View_Line, One.View_Column),
                        To_String (Item.File)));
               end if;
            end;
         end if;
      end loop;
      return Error_Options.None;
   end Resolve;

   package JSON renames Synapse.Core.JSON;
   package Query renames Synapse.Core.Vault_Query;

   --  How a row's sort value compares: numbers first, then strings, then
   --  everything that is neither, which sorts last in either order.
   type Key_Class is (Number_Key, String_Key, No_Key);

   type Sort_Key is record
      Class  : Key_Class := No_Key;
      Number : Long_Float := 0.0;
      Text   : Unbounded_String;
   end record;

   function Key_Of (V : JSON.Value) return Sort_Key is
   begin
      case JSON.Kind_Of (V) is
         when JSON.JSON_Integer =>
            return (Class  => Number_Key,
                    Number => Long_Float (JSON.As_Integer (V)), others => <>);
         when JSON.JSON_Float =>
            return (Class => Number_Key, Number => JSON.As_Float (V),
                    others => <>);
         when JSON.JSON_Number_String =>
            declare
               Number : constant Long_Float :=
                 Long_Float'Value (JSON.As_String (V));
            begin
               if Number'Valid then
                  return (Class => Number_Key, Number => Number,
                          others => <>);
               end if;
               return (others => <>);
            end;
         when JSON.JSON_String =>
            return (Class => String_Key,
                    Text  => To_Unbounded_String (JSON.As_String (V)),
                    others => <>);
         when others =>
            return (others => <>);
      end case;
   exception
      when Constraint_Error =>
         return (others => <>);
   end Key_Of;

   --  Rows sorted by the value at Index in each, in Order, ties in the order
   --  they came.
   function Sorted
     (Rows : Query.Row_Vectors.Vector; Index : Positive; Order : Sort_Order)
      return Query.Row_Vectors.Vector
   is
      package Position_Vectors is new Ada.Containers.Vectors
        (Positive, Positive);

      Keys      : array (1 .. Natural (Rows.Length)) of Sort_Key;
      Positions : Position_Vectors.Vector;

      --  Whether Left's key is strictly before Right's, ignoring ties.
      function Key_Before (Left, Right : Sort_Key) return Boolean is
      begin
         if Left.Class /= Right.Class then
            return Left.Class < Right.Class;
         end if;
         case Left.Class is
            when Number_Key =>
               return (if Order = Ascending then Left.Number < Right.Number
                       else Left.Number > Right.Number);
            when String_Key =>
               return (if Order = Ascending then Left.Text < Right.Text
                       else Left.Text > Right.Text);
            when No_Key =>
               return False;
         end case;
      end Key_Before;

      function Before (Left, Right : Positive) return Boolean is
        (Key_Before (Keys (Left), Keys (Right))
         or else (not Key_Before (Keys (Right), Keys (Left))
                  and then Left < Right));

      package Sorting is new Position_Vectors.Generic_Sorting (Before);

      Result : Query.Row_Vectors.Vector;
   begin
      for I in Keys'Range loop
         Keys (I) := Key_Of (Rows (I).Values (Index));
         Positions.Append (I);
      end loop;
      Sorting.Sort (Positions);
      for Position of Positions loop
         Result.Append (Rows (Position));
      end loop;
      return Result;
   end Sorted;

   --  Run of a view, which Called names in the message of Too_Long.
   function Run_Called
     (Source : in out Synapse.Ports.Store.Store'Class; Item : View;
      Called : String) return Section_Result
   is
      use type Ada.Containers.Count_Type;

      Asked      : Synapse.Core.Text_Lists.Vector;
      Sort_Index : Natural := 0;
      Extra      : Boolean := False;
      Rows       : Query.Row_Vectors.Vector;
   begin
      for Field of Item.Fields loop
         Asked.Append (Field);
         if Sort_Index = 0 and then Field = Item.Sort then
            Sort_Index := Natural (Asked.Length);
         end if;
      end loop;
      if Length (Item.Sort) > 0 and then Sort_Index = 0 then
         Asked.Append (Item.Sort);
         Sort_Index := Natural (Asked.Length);
         Extra := True;
      end if;

      Rows := Query.Query (Source, Item.Where, Asked);
      if Length (Item.Sort) > 0 then
         Rows := Sorted (Rows, Sort_Index, Item.Order);
      end if;
      if Extra then
         for Row of Rows loop
            Row.Values.Delete_Last;
         end loop;
      end if;
      if Item.Limit > 0 and then Rows.Length > Ada.Containers.Count_Type
        (Item.Limit)
      then
         Rows.Set_Length (Ada.Containers.Count_Type (Item.Limit));
      end if;

      return (Id     => Item.Id,
              Title  => To_Unbounded_String
                (Default_Title (To_String (Item.Id))),
              Fields => Item.Fields,
              Rows   => Rows);
   exception
      when Patterns.Too_Long =>
         raise Patterns.Too_Long with Called & " takes too long";
   end Run_Called;

   function Run
     (Source : in out Synapse.Ports.Store.Store'Class; Item : View)
      return Section_Result
   is (Run_Called (Source, Item, "the view '" & To_String (Item.Id) & "'"));

   function Run
     (Source : in out Synapse.Ports.Store.Store'Class; Item : Report)
      return Section_Result_Vectors.Vector
   is
      Result : Section_Result_Vectors.Vector;
   begin
      for One of Item.Sections loop
         declare
            Made : Section_Result :=
              (if One.Uses_View then Run (Source, One.Inline)
               else Run_Called
                 (Source, One.Inline,
                  "the section '" & To_String (One.Id) & "'"));
         begin
            Made.Id := One.Id;
            Made.Title := One.Title;
            Result.Append (Made);
         end;
      end loop;
      return Result;
   end Run;

   function Section_JSON (One : Section_Result) return JSON.Value is
      Rows : JSON.Value_Array (1 .. Natural (One.Rows.Length));
   begin
      for I in Rows'Range loop
         declare
            Row    : constant Query.Row := One.Rows (I);
            Fields : JSON.Member_Array (1 .. Natural (Row.Values.Length));
         begin
            for K in Fields'Range loop
               Fields (K) := (Key => One.Fields (K), Item => Row.Values (K));
            end loop;
            Rows (I) :=
              JSON.Make_Object
                ([(Key  => To_Unbounded_String ("path"),
                   Item => JSON.Make_String (To_String (Row.Path))),
                  (Key  => To_Unbounded_String ("fields"),
                   Item => JSON.Make_Object (Fields))]);
         end;
      end loop;
      return JSON.Make_Object
        ([(Key  => To_Unbounded_String ("id"),
           Item => JSON.Make_String (To_String (One.Id))),
          (Key  => To_Unbounded_String ("title"),
           Item => JSON.Make_String (To_String (One.Title))),
          (Key  => To_Unbounded_String ("rows"),
           Item => JSON.Make_Array (Rows))]);
   end Section_JSON;

   function To_JSON (Sections : Section_Result_Vectors.Vector) return String
   is
      All_Sections : JSON.Value_Array (1 .. Natural (Sections.Length));
   begin
      for I in All_Sections'Range loop
         All_Sections (I) := Section_JSON (Sections (I));
      end loop;
      return JSON.To_String
        (JSON.Make_Object
           ([(Key  => To_Unbounded_String ("format"),
              Item => JSON.Make_String ("synapse-vault-search/v1")),
             (Key  => To_Unbounded_String ("sections"),
              Item => JSON.Make_Array (All_Sections))]));
   end To_JSON;

   --  The text a column holds for a value: a string bare, anything else as
   --  compact JSON, so a list or a missing field still fills one column.
   function Column (V : JSON.Value) return String is
     (if JSON.Kind_Of (V) = JSON.JSON_String then JSON.As_String (V)
      else JSON.To_String (V));

   function To_Text
     (Sections : Section_Result_Vectors.Vector; Titled : Boolean)
      return String
   is
      LF     : constant Character := Character'Val (10);
      Result : Unbounded_String;
      First  : Boolean := True;
   begin
      for One of Sections loop
         if Titled then
            if not First then
               Append (Result, LF);
            end if;
            Append (Result, One.Title & LF);
         end if;
         First := False;
         for Row of One.Rows loop
            Append (Result, Row.Path);
            for V of Row.Values loop
               Append (Result, ASCII.HT & Column (V));
            end loop;
            Append (Result, LF);
         end loop;
      end loop;
      return To_String (Result);
   end To_Text;

end Synapse.Core.Vault_Views;
