--  `synapse brain`: what a person or an agent asks of the brain on purpose.
--
--    brain ask <text>      the brain and then the vault, each line with where
--                          it comes from
--    brain learn ...       a lesson from standard input, as a new fragment
--    brain remember ...    an experience from standard input, or where the
--                          work stands
--    brain remember --open, --closed, --dropped
--                          an intention made, done or dropped
--    brain forget <id>     a fragment or an experience deleted, or an
--                          intention dropped
--    brain unmark <id>     an experience that may be a fact is none
--    brain list ...        what the brain holds
--    brain log ...         what happened in it
--    brain pin|unpin <id>  a fragment into or out of the pinned ones
--    brain nap             the record worked into a new base
--    brain sleep           the light sleep: what the brain holds put in order
--    brain sleep --harness <name>
--                          the deep one: that first, and then learning from
--                          past sessions and notes, with a model
--    brain stand --session <harness>:<id>
--                          where the topic of a session stands brought up to
--                          date, with a model; the hooks run it
--
--  A line of `ask` is `brain <id> <text> [<source>]`,
--  `vault <note id> <path> "<title>"`, with `-` for a note without an id, or
--  `memory <id> of <day> <matter>: <text> [<session>]`. Further lines of a
--  text are indented, so only a line of its own begins with one of the three
--  words.
--
--  With SYNAPSE_BRAIN off only `--help` answers.

package Synapse.Commands.Brain is

   --  Runs `synapse brain` with Args, the arguments after the subcommand name.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Brain;
