--  `synapse-pipeline wait <execution-id>... [--steps | --follow]
--  [--after <sequence>] [--timeout <duration>] [--format json|text]`: ends
--  when one of the runs needs a person, is paused or is over, and says which
--  and why.
--
--  It reads the runs' records once a second and asks no run anything, except
--  one whose record has no process id, which is asked on its socket whether
--  it is there. News says what there is to report. The runs it was given come
--  first, in their order, then their child runs, at any depth, which are
--  found through `parent` in the recorded summaries. A child that asks or is
--  paused is reported with its own id; one that is over is not, since its
--  parent goes on from there.
--
--  A finished step, and a step that waits for a used-up quota, are reported
--  only with `--steps` or `--follow`, since neither needs a person. `--after`
--  gives the last event already seen: a number for a single run, or
--  `<execution-id>:<number>` for each. The report ends with those numbers for
--  the next call.
--
--  With `--follow` it does not end there. It reports what each run waits for
--  now, then every piece of news as it happens, finished steps and pauses
--  that are over included, until every run it was given is over. Steps that
--  finished before it started are left out, except those of a run that
--  `--after` names. A question, an edge, a long command, a run that asks for
--  more steps, a wait for a quota and a pause are printed with the commands
--  that go on from them, and no report has the numbers. What an interactive
--  run asks is answered in its own terminal, so it is printed with that
--  instead. When standard output is a terminal, all of these but the wait for
--  a quota, and a failure, ring its bell.
--  The code is then 1 when one of the runs it was given failed or was
--  interrupted.
--
--  The code is 0 when a run needs a person, is paused, finished a step, waits
--  for a quota with `--steps` or completed, 1 when it failed or was
--  interrupted or an id is not recorded, 2 for a usage error and 3 when
--  `--timeout` passed first.
--
--  With `--format json` a report is one object, on a line of its own:
--
--    {"format": "synapse-pipeline-wait/v1", "kind": "question",
--     "execution_id": "exec-...", "name": null | "...", "step": "Name",
--     "text": "...", "sequence": 7, "after": ["exec-...:7", ...]}
--
--  `kind` is one of question, edge, command, steps, paused, quota,
--  step_finished, resumed (only with `--follow`), completed, failed,
--  interrupted and timeout; a timeout has only `format`, `kind` and `after`.

package Synapse.Pipeline.Commands.Wait is

   --  Runs `synapse-pipeline wait` with the arguments after the subcommand and
   --  returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Wait;
