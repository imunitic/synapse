with Synapse.Pipeline.Guards;

package body Synapse.Pipeline.Routing is

   use Ada.Strings.Unbounded;

   function Value_Of (Result : JSON.Value; Field : String) return Compared is
      use type JSON.Kind;
   begin
      if JSON.Kind_Of (Result) = JSON.JSON_Object
        and then JSON.Has_Member (Result, "data")
      then
         declare
            Data : constant JSON.Value := JSON.Member_Value (Result, "data");
         begin
            if JSON.Kind_Of (Data) = JSON.JSON_Object
              and then JSON.Has_Member (Data, Field)
              and then JSON.Kind_Of (JSON.Member_Value (Data, Field)) =
                       JSON.JSON_Integer
            then
               return
                 (Found => True,
                  Value => JSON.As_Integer (JSON.Member_Value (Data, Field)));
            end if;
         end;
      end if;
      return (Found => False);
   end Value_Of;

   function Route_After
     (Edges  : Resolved.Edge_Vectors.Vector;
      Fired  : Count_Vectors.Vector;
      Last   : Compared_Vectors.Vector;
      Step   : String;
      Result : JSON.Value) return Route_Results.Result
   is
      --  Whether the edge I, whose guard holds, may fire as far as the field
      --  it has to see decrease goes.
      function Progresses (E : Resolved.Edge; I : Positive) return Boolean is
      begin
         if Length (E.While_Decreasing) = 0 then
            return True;
         end if;
         declare
            Now    : constant Compared :=
              Value_Of (Result, To_String (E.While_Decreasing));
            Before : constant Compared :=
              (if I <= Last.Last_Index then Last (I) else (Found => False));
         begin
            return Now.Found and then Now.Value >= 0
              and then (not Before.Found or else Now.Value < Before.Value);
         end;
      end Progresses;
   begin
      for I in Edges.First_Index .. Edges.Last_Index loop
         declare
            E     : constant Resolved.Edge := Edges (I);
            Count : constant Natural :=
              (if I <= Fired.Last_Index then Fired (I) else 0);
            Holds : Boolean := True;
         begin
            if To_String (E.From) = Step
              and then not (E.Max_Iterations > 0
                            and then Count >= E.Max_Iterations)
            then
               if E.Has_Guard then
                  declare
                     Held : constant Guards.Guard_Results.Result :=
                       Guards.Holds (E.Guard, Result);
                  begin
                     if not Guards.Guard_Results.Is_Success (Held) then
                        return Route_Results.Failure
                          (To_Unbounded_String
                             ("edge " & To_String (E.From) & " -> "
                              & To_String (E.To) & ": "
                              & To_String
                                  (Guards.Guard_Results.Error (Held))));
                     end if;
                     Holds := Guards.Guard_Results.Value (Held);
                  end;
               end if;
               if Holds and then Progresses (E, I) then
                  return Route_Results.Success ((Fires => True, Edge => I));
               end if;
            end if;
         end;
      end loop;
      return Route_Results.Success ((Fires => False));
   end Route_After;

end Synapse.Pipeline.Routing;
