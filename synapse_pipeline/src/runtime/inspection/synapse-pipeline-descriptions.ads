with Synapse.Core.JSON;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Resolved;

--  A pipeline described as one JSON document, for a client that wants to
--  draw it or understand a run of it: the steps with the settings each will
--  run with, the edges between them and the limits that apply. The socket of
--  a running pipeline and `synapse-pipeline show` both answer with it, and
--  this is the only place it is built, so they cannot differ.
--
--    format   Format
--    name     the pipeline's name
--    input    the pipeline's `Input` declaration, or null when it declares
--             none: fields (in the order declared: name, type, required,
--             description, and min_length, const, pattern, enum and items
--             when written), checks (as written, [] when none) and
--             single_text_field (the field a plain string fills, or null)
--    data     the pipeline's `Data` declaration, the shapes its steps name,
--             or null when it declares none: fields, in the shape of
--             `input`'s
--    on_fail  the pipeline's handler, the step every failure of a step that
--             names none of its own goes to, or null
--    steps    in the order declared: name, harness, model, effort (null
--             when the step asks for none), permissions (the level in
--             effect), timeout_seconds (the limit in effect, or null when
--             there is none), idle_timeout_seconds and
--             command_timeout_seconds (how long a session may be silent
--             without and with a running command), retries, pipeline (the
--             one pipeline the step runs as a child run, or null), choice
--             (the pipelines it chooses its child run from, {"cases":
--             [{"when": rule, "pipeline": name}], "else": name}, or null;
--             pipeline is null for a step with a choice), on_fail
--             (the step's handler, "continue", or null), handler (whether
--             some On_Fail names the step), data, outcomes, role,
--             assignment, origins
--    edges    in the order declared: index, from, to, guard, max_iterations,
--             while_decreasing, max_extensions, ask
--    limits   default_timeout_seconds (null for no limit),
--             default_idle_timeout_seconds,
--             default_command_timeout_seconds, step_ceiling (null for no
--             limit), runner
--
--  `role` and `assignment` are {"kind": "prompt", "text": ...} or null; the
--  text of a named Prompt definition is given as its text, and the prompt is
--  one of the step's `origins`, whose `kind` is "system", "agent" or
--  "prompt". An edge's `index` counts from 0
--  and is its position in `state.fired`; `guard` is null for an edge without
--  one, `max_iterations` null for an edge that no number bounds,
--  `while_decreasing` the data field named, or null, and `max_extensions`
--  null for an edge without that attribute, and `ask` true when an
--  interactive run asks the person before it takes the edge. The
--  configuration's environment is not part of the document. A field's
--  `items` is a type name, or {"fields": [...]} with fields in the same
--  shape.
--
--  A step's `data` is its `Data` declaration, as fields (in the shape of
--  `input`'s) and checks, or null when it declares none. `outcomes` is null
--  when the step declares none, else one entry per word: word, meaning and
--  data, the fields of that outcome's data in the same shape, or null.
--  Each field of a step's `data` and of an outcome's `data` also has `from`:
--  "pipeline" when the step named it and its rules are the pipeline's
--  declaration, else "step".
--
--  The members are fixed names: a change to them is a new Format.

package Synapse.Pipeline.Descriptions is

   Format : constant String := "synapse-pipeline-description/v1";

   --  The description of Pipeline as it runs with Settings.
   function Describe
     (Pipeline : Resolved.Pipeline; Settings : Configs.Config)
      return Synapse.Core.JSON.Value;

end Synapse.Pipeline.Descriptions;
