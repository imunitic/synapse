with Synapse.Pipeline.Definitions;
with Synapse.Pipeline.Source_Errors;

package body Synapse.Pipeline.Imports is

   function Make_Plan
     (Files            : File_System.File_System'Class;
      Defs             : Namespaces.Namespace;
      Config_Directory : String;
      Item             : Exports.Export) return Plan_Results.Result
   is
      Result : Planned_Vectors.Vector;

      function Refused (Reason : String) return Plan_Results.Result is
        (Plan_Results.Failure (To_Unbounded_String (Reason)));
   begin
      if Config_Directory = "" then
         return
           Refused
             ("there is no directory to import into: "
              & "neither XDG_CONFIG_HOME nor HOME is set");
      end if;

      for Definition of Item.Definitions loop
         declare
            Name : constant String := To_String (Definition.Name);
         begin
            if Namespaces.Has_Failed (Defs, Name) then
               return
                 Refused
                   ("'" & Name & "' cannot be compared with what is here: "
                    & Source_Errors.Image (Namespaces.Failure (Defs, Name)));
            elsif Namespaces.Contains (Defs, Name) then
               declare
                  File  : constant Unbounded_String :=
                    Namespaces.Element (Defs, Name).Path;
                  Found : constant File_System.Maybe_Content :=
                    Files.Read (To_String (File));
               begin
                  if not Found.Found then
                     return Refused ("cannot read " & To_String (File));
                  end if;
                  Result.Append
                    (Planned'
                       (Definition => Definition,
                        State      =>
                          (if Found.Value = Definition.Text then Same
                           else Different),
                        File       => File,
                        Here       => Found.Value));
               end;
            else
               declare
                  File : constant String :=
                    Config_Directory & "/" & Name & Definitions.Extension;
               begin
                  if Files.Is_File (File) then
                     return
                       Refused
                         (File & " exists, but holds no definition named '"
                          & Name & "'");
                  end if;
                  Result.Append
                    (Planned'
                       (Definition => Definition,
                        State      => New_Here,
                        File       => To_Unbounded_String (File),
                        Here       => Null_Unbounded_String));
               end;
            end if;
         end;
      end loop;
      return Plan_Results.Success (Result);
   end Make_Plan;

end Synapse.Pipeline.Imports;
