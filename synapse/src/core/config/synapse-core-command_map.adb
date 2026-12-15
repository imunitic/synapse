with Ada.Strings.Unbounded;

package body Synapse.Core.Command_Map is

   use Ada.Strings.Unbounded;

   LF : constant Character := Character'Val (10);

   function Question_Of (I : Entry_Index) return String is
     (case I is when 1 => "which cluster holds a file",
        when 2 => "the areas of this checkout, and the words that tell "
                  & "them apart",
        when 3 => "what an area or a cluster holds, and which files to read "
                  & "first",
        when 4 => "who calls a name",
        when others => "every definition and reference of a name, repo-wide");

   function Command_Of (I : Entry_Index) return String is
     (case I is when 1 => "synapse index lookup <path>",
        when 2 => "synapse index map",
        when 3 => "synapse index show <area|cluster>",
        when 4 => "synapse callers <name>",
        when others => "synapse callers <name> --all");

   function Sub_Of (I : Entry_Index) return String is
     (case I is when 1 .. 3 => "index", when others => "callers");

   function Line_Of (I : Entry_Index) return String is
     ("- " & Question_Of (I) & ": `" & Command_Of (I) & "`" & LF);

   function Render return String is
      Text : Unbounded_String :=
        To_Unbounded_String ("Synapse commands by question:" & LF);
   begin
      for I in Entry_Index loop
         Append (Text, Line_Of (I));
      end loop;
      return To_String (Text);
   end Render;

   function Render_For (Sub : String) return String is
      Text : Unbounded_String;
   begin
      for I in Entry_Index loop
         if Sub_Of (I) = Sub then
            Append (Text, Line_Of (I));
         end if;
      end loop;
      return To_String (Text);
   end Render_For;

end Synapse.Core.Command_Map;
