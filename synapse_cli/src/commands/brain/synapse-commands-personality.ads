--  `synapse personality`: the one character that all agents share.
--
--    personality seed ...       begins one from the text of a person
--    personality notice ...     a trait showed in a session
--    personality show ...       what there is, in plain language, or with
--                               its history as JSON
--    personality log            what changed, when and from which sessions
--    personality reset ...      back to the seed or to an earlier state
--
--  With SYNAPSE_BRAIN or SYNAPSE_PERSONALITY off only `--help` answers.

package Synapse.Commands.Personality is

   --  Runs `synapse personality` with Args, the arguments after the subcommand
   --  name.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Personality;
