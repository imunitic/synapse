with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Results;
with Synapse.Pipeline.Resolved;

--  Which edge leaves a step once it has finished, or which one the run has to
--  ask about: the choice a run makes from a step's result and from how often
--  each edge has already fired. What a guard is, and whether it holds of a
--  result, is Guards'.

package Synapse.Pipeline.Routing is

   --  The JSON values results are read from.
   package JSON renames Synapse.Core.JSON;

   --  How many times each edge has fired so far, in the order of the
   --  pipeline's edges; an edge past the end has fired none.
   package Count_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   --  The value an edge with While_Decreasing last fired on, if it has fired
   --  since its step was last reached from another step.
   type Compared (Found : Boolean := False) is record
      case Found is
         when True =>
            Value : Long_Long_Integer;

         when False =>
            null;
      end case;
   end record;

   --  In the order of the pipeline's edges; an edge past the end has none.
   package Compared_Vectors is new Ada.Containers.Vectors (Positive, Compared);

   --  The value Result gives the data field Field, if it is a whole number.
   function Value_Of (Result : JSON.Value; Field : String) return Compared;

   --  Whether no edge leaves the step, one fires, or one asks first.
   type Route_Kind is (No_Edge, Fires, Asks);

   --  The edge that fires, or the one that may fire only on a person's yes,
   --  if there is either. Edge and Asked_Edge are indexes into the
   --  pipeline's edges.
   type Route (Kind : Route_Kind := No_Edge) is record
      case Kind is
         when No_Edge =>
            null;

         when Fires =>
            Edge : Positive;

         when Asks =>
            Asked_Edge : Positive;

            --  Which of the edge's extensions this would be, counted from 1;
            --  1 when Ask_Edge.
            Extension  : Positive;

            --  Whether the edge has Ask, so the question is whether to take
            --  it at all, not whether to take it once more.
            Ask_Edge   : Boolean := False;
      end case;
   end record;

   --  A route, or why the routing failed.
   package Route_Results is new Synapse.Core.Results
     (Route, Ada.Strings.Unbounded.Unbounded_String);

   --  How many extensions Edge, the one at Index, has used: for an edge with
   --  `While_Decreasing` its count in Extensions, for any other the times it
   --  has fired past `Max_Iterations`.
   function Extensions_Used
     (Edge       : Resolved.Edge;
      Index      : Positive;
      Fired      : Count_Vectors.Vector;
      Extensions : Count_Vectors.Vector) return Natural;

   --  The first of the edges leaving Step, and written after the edge After,
   --  that fires or asks for Result; 0 for After tries them all. An edge
   --  without a guard always holds.
   --
   --  An edge's limit is spent when it has `Max_Iterations` and has fired
   --  that many times on its own, that is, not counting the extensions it
   --  has used (see Extensions_Used). An edge that is spent and has used all
   --  its `Max_Extensions` is passed over without its guard being looked at.
   --  Otherwise, when the guard holds:
   --    * the edge fires if it is not spent and, with `While_Decreasing`, the
   --      field it names is zero or more and lower than the value in Last;
   --      an edge with `Ask` asks instead, with Ask_Edge, whether to take it;
   --    * else it asks if it has an extension left;
   --    * else it is passed over.
   --
   --  When no edge fires or asks, execution goes on to the next declared
   --  step, which is for the caller to say. A guard that fails fails the
   --  routing, naming the edge.
   function Route_After
     (Edges      : Resolved.Edge_Vectors.Vector;
      Fired      : Count_Vectors.Vector;
      Last       : Compared_Vectors.Vector;
      Extensions : Count_Vectors.Vector;
      Step       : String;
      Result     : JSON.Value;
      After      : Natural := 0) return Route_Results.Result;

end Synapse.Pipeline.Routing;
