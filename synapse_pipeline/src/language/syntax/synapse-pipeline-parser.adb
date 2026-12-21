with Ada.Strings.Unbounded;

with Synapse.Core.Language.Parser;

package body Synapse.Pipeline.Parser is

   use Ada.Strings.Unbounded;

   package Generic_Parser renames Synapse.Core.Language.Parser;

   --  The pipeline language as the generic parser reads it: Pipeline with a
   --  body of steps and chains, then System, Agent and Prompt without one.
   function Pipeline_Grammar return Generic_Parser.Grammar is
      Rules : Generic_Parser.Grammar;
   begin
      Rules.Kinds.Append
        (Generic_Parser.Kind_Rule'
           (Keyword  => To_Unbounded_String ("Pipeline"), Has_Body => True,
            others   => <>));
      for Kind in Syntax.System_Definition .. Syntax.Prompt_Definition loop
         Rules.Kinds.Append
           (Generic_Parser.Kind_Rule'
              (Keyword  => To_Unbounded_String (Syntax.Keyword (Kind)),
               Has_Body => False,
               others   => <>));
      end loop;
      Rules.Item_Noun := To_Unbounded_String ("step");
      Rules.Allows_Chains := True;
      Rules.Terminal := To_Unbounded_String (Syntax.End_Name);
      Rules.Terminal_Error :=
        To_Unbounded_String
          ("'" & Syntax.End_Name & "' ends the run, so no edge can leave it");
      for Kind in Syntax.Definition_Kind loop
         Rules.Reserved.Append (To_Unbounded_String (Syntax.Keyword (Kind)));
      end loop;
      Rules.Reserved.Append (To_Unbounded_String (Syntax.End_Name));
      Rules.Reserved.Append (To_Unbounded_String (Syntax.Continue_Name));
      return Rules;
   end Pipeline_Grammar;

   Rules : constant Generic_Parser.Grammar := Pipeline_Grammar;

   --  A generic definition as a pipeline definition: the kind from its
   --  keyword, its items as steps and each chain as its edges, A to B and B
   --  to C, each with the chain's attributes.
   function To_Pipeline
     (Read : Synapse.Core.Language.Definition) return Syntax.Definition
   is
      Keyword : constant String := To_String (Read.Keyword.Name);
   begin
      if Keyword = Syntax.Keyword (Syntax.System_Definition) then
         return (Kind => Syntax.System_Definition, Name => Read.Name,
                 Attributes => Read.Attributes);
      elsif Keyword = Syntax.Keyword (Syntax.Agent_Definition) then
         return (Kind => Syntax.Agent_Definition, Name => Read.Name,
                 Attributes => Read.Attributes);
      elsif Keyword = Syntax.Keyword (Syntax.Prompt_Definition) then
         return (Kind => Syntax.Prompt_Definition, Name => Read.Name,
                 Attributes => Read.Attributes);
      end if;
      return Result : Syntax.Definition :=
        (Kind => Syntax.Pipeline_Definition, Name => Read.Name,
         Attributes => Read.Attributes, others => <>)
      do
         for Made of Read.Items loop
            Result.Steps.Append
              (Syntax.Step'
                 (Name => Made.Name, Attributes => Made.Attributes));
         end loop;
         for Made of Read.Chains loop
            for I in Made.Names.First_Index .. Made.Names.Last_Index - 1 loop
               Result.Edges.Append
                 (Syntax.Edge'
                    (From => Made.Names (I), To => Made.Names (I + 1),
                     Attributes => Made.Attributes));
            end loop;
         end loop;
      end return;
   end To_Pipeline;

   function Converted
     (Read : Generic_Parser.Parse_Results.Result) return Parse_Results.Result
   is
   begin
      if not Generic_Parser.Parse_Results.Is_Success (Read) then
         return
           Parse_Results.Failure (Generic_Parser.Parse_Results.Error (Read));
      end if;
      return
        Parse_Results.Success
          (To_Pipeline (Generic_Parser.Parse_Results.Value (Read)));
   end Converted;

   function Parse
     (Tokens : Lexer.Token_Vectors.Vector) return Parse_Results.Result is
     (Converted (Generic_Parser.Parse (Tokens, Rules)));

   function Parse_Source (Source : String) return Parse_Results.Result is
     (Converted (Generic_Parser.Parse_Source (Source, Rules)));

end Synapse.Pipeline.Parser;
