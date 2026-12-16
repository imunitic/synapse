with Synapse.Pipeline.Definitions;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Namespaces;
with Synapse.Pipeline.Selections;

--  Whether a pipeline can run: everything about it and what it refers to
--  that can be known before a session starts. Nothing is stopped at the
--  first problem; every one is returned, each in the file it is in, so that
--  one pass says all that is wrong.
--
--  Checked, for the pipeline and for each pipeline, system, agent and prompt
--  it reaches:
--    * every attribute is a real one, in a place it may be, holding what it
--      may hold, and none is given twice;
--    * every `Pipeline =>`, `System =>`, `Agent =>` and `Prompt =>` that
--      names a definition names one of that kind, and not one that failed
--      to load, in which case the reason is given; a `Pipeline` that is a
--      choice is followed to the pipeline of every case and of its `else`;
--    * every step that gives a choosing step its data, and the pipeline's
--      `Input` for the first step, declares the data fields the conditions
--      read and the required `Input` fields of every pipeline the choice
--      names; one that declares no data is not held to it, and neither is
--      what a handler that chooses is given;
--    * no pipeline runs itself through its steps' `Pipeline`, directly or
--      through other pipelines; each such cycle is reported once;
--    * a step with `On_Fail => Continue` has a `Pipeline` and at least two
--      declared outcomes, its own or its system's;
--    * every other `On_Fail`, on a step or on the pipeline, names a step of
--      the pipeline: a handler. A handler has no `On_Fail` of its own, no
--      edge leads to it, every edge from it to a step has
--      `Max_Iterations`, and at least one step is not a handler;
--    * every step ends up with instructions, from itself, its system or its
--      agent, and with a harness, from itself, its system or the default
--      harness;
--    * a step that declares `Outcomes` has edges that test only those
--      outcomes;
--    * a step is declared once, every edge joins steps of the pipeline, and
--      every edge back to an earlier step or to its own step says how many
--      times it may fire, so that every cycle is bounded.

package Synapse.Pipeline.Validation is

   --  What is wrong with the pipeline called Name, which is empty when it can
   --  run. Default_Harness is the harness a step uses when neither it nor its
   --  system names one, nothing when there is none. A chosen Selection gives
   --  every step its harness, so no step needs one of its own.
   function Validate
     (Defs            : Namespaces.Namespace;
      Name            : String;
      Default_Harness : Harnesses.Kind_Options.Option;
      Selection       : Selections.Selection)
      return Definitions.Problem_Vectors.Vector;

   --  What is worth saying about the pipeline called Name that does not stop
   --  it running, each in its file: a step with edges that test its outcome
   --  and no `Outcomes`, where a declared set would turn a misspelt outcome
   --  into an error, a case of a step's choice that is always true with
   --  cases after it, which never run, and a data field the pipeline's
   --  `Data` declares that no step's `Data` and no outcome's `data` names,
   --  its own or its system's. Empty when the pipeline is not there.
   function Advise
     (Defs : Namespaces.Namespace; Name : String)
      return Definitions.Problem_Vectors.Vector;

end Synapse.Pipeline.Validation;
