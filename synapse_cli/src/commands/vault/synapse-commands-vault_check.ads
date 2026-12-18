--  `vault-check`: a read-only audit of every note that declares a schema,
--  and of the view and report files.
package Synapse.Commands.Vault_Check is

   --  One `path<TAB>message` row for each schema-declaring note that does not
   --  conform, then each problem of a view or report file as
   --  `file:line:column: message`, a summary line, and the advisory lints of
   --  the notes that do conform. `--format json` gives the same as
   --  `synapse-vault-check/v1`. `--source -` checks only the one view or
   --  report text on standard input, and no notes. Returns 1 when any note
   --  does not conform or any definition has a problem; a note with no
   --  schema is counted and never a violation.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Vault_Check;
