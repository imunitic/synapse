with Ada.Characters.Handling;

with Synapse.Core.JSON;
with Synapse.Core.JSON_Indent;
with Synapse.Core.UTF8;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Parser;
with Synapse.Pipeline.Source_Errors;

package body Synapse.Pipeline.Exports is

   use type Synapse.Core.JSON.Kind;
   use type Syntax.Definition_Kind;
   use type Syntax.Value_Kind;

   package JSON renames Synapse.Core.JSON;
   package Text_Lists renames Synapse.Core.Text_Lists;

   LF : constant Character := Character'Val (10);

   --  Whether an attribute called Name refers to a definition when its value
   --  is a name.
   function Is_Reference (Name : String) return Boolean is
     (Name in "System" | "Agent" | "Prompt" | "Pipeline");

   --  The text of a name or a string value.
   function Text_Of (Item : Syntax.Value) return String is
     (case Item.Kind is
        when Syntax.Name_Value   => To_String (Item.Name),
        when Syntax.String_Value => To_String (Item.Text),
        when others              => "");

   function To_Vector (Items : Text_Lists.Set) return Text_Lists.Vector is
      Result : Text_Lists.Vector;
   begin
      for Item of Items loop
         Result.Append (To_Unbounded_String (Item));
      end loop;
      return Result;
   end To_Vector;

   function Collect
     (Files       : File_System.File_System'Class;
      Defs        : Namespaces.Namespace;
      Name        : String;
      Exported_By : String) return Export_Results.Result
   is
      Result    : Export;
      Reached   : Text_Lists.Set;
      Harnesses : Text_Lists.Set;
      Models    : Text_Lists.Set;

      --  Why there is no export; empty while nothing is wrong.
      Problem   : Unbounded_String;

      procedure Reach (Named : String);

      --  Takes the harness and the model that List names, and follows its
      --  references.
      procedure Follow (List : Syntax.Attribute_Vectors.Vector) is
      begin
         for A of List loop
            declare
               Key   : constant String := To_String (A.Name.Name);
               Value : constant String := Text_Of (A.Item);
            begin
               if Key = "Harness" then
                  Harnesses.Include (Ada.Characters.Handling.To_Lower (Value));
               elsif Key = "Model" then
                  Models.Include (Value);
               elsif Is_Reference (Key)
                 and then A.Item.Kind = Syntax.Name_Value
               then
                  Reach (Value);
               elsif Key = "Pipeline"
                 and then A.Item.Kind = Syntax.JSON_Value
               then
                  for Named of
                    Choices.Names_In (Choices.From_JSON (A.Item.Json))
                  loop
                     Reach (To_String (Named));
                  end loop;
               end if;
            end;
         end loop;
      end Follow;

      --  Adds the definition called Named and everything it needs, once.
      procedure Reach (Named : String) is
      begin
         if Reached.Contains (Named) then
            return;
         elsif not Namespaces.Contains (Defs, Named) then
            Problem :=
              To_Unbounded_String
                ("there is no definition named '" & Named & "'");
            return;
         end if;
         Reached.Insert (Named);
         declare
            Item : constant Syntax.Definition :=
              Namespaces.Element (Defs, Named).Item;
         begin
            if Item.Kind = Syntax.Pipeline_Definition then
               for S of Item.Steps loop
                  Follow (S.Attributes);
               end loop;
            else
               Follow (Item.Attributes);
            end if;
         end;
      end Reach;

      --  Puts the definition called Named, with its file's text, at the end
      --  of the export.
      procedure Add (Named : String) is
         Loaded : constant Namespaces.Loaded :=
           Namespaces.Element (Defs, Named);
         Path   : constant String := To_String (Loaded.Path);
         Found  : constant File_System.Maybe_Content := Files.Read (Path);
      begin
         if not Found.Found then
            Problem := To_Unbounded_String ("cannot read " & Path);
         elsif not Synapse.Core.UTF8.Is_Valid (To_String (Found.Value)) then
            Problem := To_Unbounded_String (Path & " is not valid UTF-8");
         else
            Result.Definitions.Append
              (Item'(Kind => Loaded.Item.Kind,
                     Name => To_Unbounded_String (Named),
                     Text => Found.Value));
         end if;
      end Add;
   begin
      Reach (Name);
      if Length (Problem) > 0 then
         return Export_Results.Failure (Problem);
      end if;

      Add (Name);
      for Kind in Syntax.Definition_Kind loop
         for Named of Reached loop
            if Named /= Name
              and then Namespaces.Element (Defs, Named).Item.Kind = Kind
            then
               Add (Named);
            end if;
         end loop;
      end loop;
      if Length (Problem) > 0 then
         return Export_Results.Failure (Problem);
      end if;

      Result.Pipeline := To_Unbounded_String (Name);
      Result.Exported_By := To_Unbounded_String (Exported_By);
      Result.Harnesses := To_Vector (Harnesses);
      Result.Models := To_Vector (Models);
      return Export_Results.Success (Result);
   end Collect;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   function Text_JSON (Text : Unbounded_String) return JSON.Value is
     (JSON.Make_String (To_String (Text)));

   function List_JSON (Items : Text_Lists.Vector) return JSON.Value is
     (JSON.Make_Array ([for Item of Items => Text_JSON (Item)]));

   function Definition_JSON (Definition : Item) return JSON.Value is
     (JSON.Make_Object
        ([Member ("kind",
                  JSON.Make_String (Syntax.Kind_Word (Definition.Kind))),
          Member ("name", Text_JSON (Definition.Name)),
          Member ("text", Text_JSON (Definition.Text))]));

   function To_Text (Item : Export) return String is
     (Synapse.Core.JSON_Indent.Indented
        (JSON.Make_Object
           ([Member ("format", JSON.Make_String (Format)),
             Member ("pipeline", Text_JSON (Item.Pipeline)),
             Member ("exported_by", Text_JSON (Item.Exported_By)),
             Member ("harnesses", List_JSON (Item.Harnesses)),
             Member ("models", List_JSON (Item.Models)),
             Member ("definitions",
                     JSON.Make_Array
                       ([for D of Item.Definitions =>
                           Definition_JSON (D)]))]))
      & LF);

   --  Text in double quotes, with control characters escaped: what an export
   --  from somewhere else says may not reach a terminal as it is.
   function Quoted (Text : String) return String is
     (JSON.To_String (JSON.Make_String (Text)));

   --  Whether Object is an object with a member Key of this kind.
   function Has
     (Object : JSON.Value; Key : String; Kind : JSON.Kind) return Boolean
   is
     (JSON.Kind_Of (Object) = JSON.JSON_Object
      and then JSON.Has_Member (Object, Key)
      and then JSON.Kind_Of (JSON.Member_Value (Object, Key)) = Kind);

   function String_Member
     (Object : JSON.Value; Key : String) return Unbounded_String
   is
     (To_Unbounded_String
        (JSON.As_String (JSON.Member_Value (Object, Key))))
   with Pre => Has (Object, Key, JSON.JSON_String);

   --  Reads one element of `definitions`. Problem says why it is refused, and
   --  is empty when it is not.
   procedure Read_Definition
     (Object     : JSON.Value;
      Definition : out Item;
      Problem    : out Unbounded_String)
   is
      Word  : Unbounded_String;
      Known : Boolean := False;
   begin
      Definition := (Kind => Syntax.Pipeline_Definition, others => <>);
      Problem := Null_Unbounded_String;
      if not (Has (Object, "kind", JSON.JSON_String)
              and then Has (Object, "name", JSON.JSON_String)
              and then Has (Object, "text", JSON.JSON_String))
      then
         Problem :=
           To_Unbounded_String
             ("a definition must have the strings 'kind', 'name' and 'text'");
         return;
      end if;

      Word := String_Member (Object, "kind");
      Definition.Name := String_Member (Object, "name");
      Definition.Text := String_Member (Object, "text");
      for Kind in Syntax.Definition_Kind loop
         if Syntax.Kind_Word (Kind) = Word then
            Definition.Kind := Kind;
            Known := True;
         end if;
      end loop;

      declare
         Name  : constant String := Quoted (To_String (Definition.Name));
         Title : constant String :=
           Syntax.Kind_Word (Definition.Kind) & " " & Name;
      begin
         if not Known then
            Problem :=
              To_Unbounded_String
                ("the definition " & Name & " is of the unknown kind "
                 & Quoted (To_String (Word)));
            return;
         elsif Length (Definition.Text) > File_System.Max_File_Size then
            Problem :=
              To_Unbounded_String
                ("the text of the " & Title & " is larger than"
                 & Natural'Image (File_System.Max_File_Size / 1024) & " KiB");
            return;
         end if;

         declare
            Parsed : constant Parser.Parse_Results.Result :=
              Parser.Parse_Source (To_String (Definition.Text));
         begin
            if not Parser.Parse_Results.Is_Success (Parsed) then
               Problem :=
                 To_Unbounded_String
                   ("the text of the " & Title & " does not parse: "
                    & Source_Errors.Image
                        (Parser.Parse_Results.Error (Parsed)));
               return;
            end if;
            declare
               Declared : constant Syntax.Definition :=
                 Parser.Parse_Results.Value (Parsed);
            begin
               if Declared.Kind /= Definition.Kind
                 or else Declared.Name.Name /= Definition.Name
               then
                  Problem :=
                    To_Unbounded_String
                      ("the text of the " & Title & " declares the "
                       & Syntax.Kind_Word (Declared.Kind) & " "
                       & Quoted (To_String (Declared.Name.Name)));
               end if;
            end;
         end;
      end;
   end Read_Definition;

   function Parse (Text : String) return Export_Results.Result is
      Parsed  : constant JSON.Parse_Result := JSON.Parse (Text);
      Result  : Export;
      Problem : Unbounded_String;

      function Refused (Why : String) return Export_Results.Result is
        (Export_Results.Failure (To_Unbounded_String (Why)));

      --  Reads the list of strings called Key, when there is one.
      procedure Read_List (Key : String; Into : out Text_Lists.Vector) is
      begin
         Into.Clear;
         if not JSON.Has_Member (Parsed.Item, Key) then
            return;
         elsif Has (Parsed.Item, Key, JSON.JSON_Array) then
            declare
               List : constant JSON.Value :=
                 JSON.Member_Value (Parsed.Item, Key);
            begin
               for I in 1 .. JSON.Length (List) loop
                  exit when
                    JSON.Kind_Of (JSON.Element (List, I)) /= JSON.JSON_String;
                  Into.Append
                    (To_Unbounded_String
                       (JSON.As_String (JSON.Element (List, I))));
               end loop;
               if Natural (Into.Length) = JSON.Length (List) then
                  return;
               end if;
            end;
         end if;
         Problem :=
           To_Unbounded_String
             ("the export's '" & Key & "' is not a list of strings");
      end Read_List;

      --  Reads every definition, up to the first that is refused.
      procedure Read_Definitions (List : JSON.Value) is
         --  The names so far, in lower case.
         Taken : Text_Lists.Set;
      begin
         for I in 1 .. JSON.Length (List) loop
            declare
               Definition : Item;
            begin
               Read_Definition (JSON.Element (List, I), Definition, Problem);
               exit when Length (Problem) > 0;
               declare
                  Name  : constant String := To_String (Definition.Name);
                  Lower : constant String :=
                    Ada.Characters.Handling.To_Lower (Name);
               begin
                  if Taken.Contains (Lower) then
                     Problem :=
                       To_Unbounded_String
                         ("the export has more than one definition named '"
                          & Name & "', upper and lower case being the same");
                     exit;
                  end if;
                  Taken.Insert (Lower);
               end;
               Result.Definitions.Append (Definition);
            end;
         end loop;
      end Read_Definitions;
   begin
      if not Parsed.Ok then
         return
           Refused
             ("this is not an export: it is not JSON from byte"
              & Natural'Image (Parsed.Offset) & " on");
      elsif not Has (Parsed.Item, "format", JSON.JSON_String) then
         return Refused ("this is not an export: it has no string 'format'");
      elsif String_Member (Parsed.Item, "format") /= Format then
         return
           Refused
             ("the export has the format "
              & Quoted (To_String (String_Member (Parsed.Item, "format")))
              & ", and only " & Quoted (Format) & " is known here");
      elsif not Has (Parsed.Item, "pipeline", JSON.JSON_String) then
         return Refused ("the export has no string 'pipeline'");
      elsif not Has (Parsed.Item, "definitions", JSON.JSON_Array) then
         return Refused ("the export has no list 'definitions'");
      end if;

      Result.Pipeline := String_Member (Parsed.Item, "pipeline");
      if Has (Parsed.Item, "exported_by", JSON.JSON_String) then
         Result.Exported_By := String_Member (Parsed.Item, "exported_by");
      elsif JSON.Has_Member (Parsed.Item, "exported_by") then
         return Refused ("the export's 'exported_by' is not a string");
      end if;
      Read_List ("harnesses", Result.Harnesses);
      if Length (Problem) = 0 then
         Read_List ("models", Result.Models);
      end if;
      if Length (Problem) = 0 then
         Read_Definitions (JSON.Member_Value (Parsed.Item, "definitions"));
      end if;
      if Length (Problem) > 0 then
         return Export_Results.Failure (Problem);
      elsif not (for some D of Result.Definitions =>
                   D.Kind = Syntax.Pipeline_Definition
                   and then D.Name = Result.Pipeline)
      then
         return
           Refused
             ("the export does not hold its pipeline "
              & Quoted (To_String (Result.Pipeline)));
      end if;
      return Export_Results.Success (Result);
   end Parse;

end Synapse.Pipeline.Exports;
