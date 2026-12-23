--  `synapse brain`: what a person or an agent asks of the brain on purpose.
--
--    brain ask <text>      the brain and then the vault, each line with where
--                          it comes from
--    brain learn ...       a lesson from standard input, as a new fragment
--    brain list ...        what the brain holds
--    brain pin|unpin <id>  a fragment into or out of the pinned ones
--    brain nap             the record worked into a new base
--    brain sleep ...       learning from past sessions and notes, with a
--                          model
--
--  A line of `ask` is `brain <id> <text> [<source>]` or
--  `vault <note id> <path> "<title>"`, with `-` for a note without an id.
--  Further lines of a text are indented, so only a line of its own begins
--  with one of the two words.
--
--  With SYNAPSE_BRAIN off only `--help` answers.

package Synapse.Commands.Brain is

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Brain;
