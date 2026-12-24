--  Taking secrets out of a text before it is kept or given to a model. It
--  knows a secret by its shape, so a text without a match can still hold one
--  that looks like any other word.

package Synapse.Brain.Secrets is

   --  Text with each secret in it replaced by `[secret]`:
   --
   --  - the value after `password`, `passwd`, `secret`, `token`, `api_key`,
   --    `api-key`, `apikey` or `access_key` and a `=` or `:`, whatever the
   --    case and also at the end of a longer name such as `DB_PASSWORD`;
   --  - the word after `Bearer ` or `Basic `;
   --  - user and password in a URL;
   --  - a word that starts the way an access token of GitHub, GitLab, Slack,
   --    AWS or a model provider does;
   --  - a JSON Web Token;
   --  - a private key block, up to the end of Text when its end is missing.
   --
   --  In doubt it takes out more, not less. A text it has been through stays
   --  as it is.
   function Redacted (Text : String) return String;

   --  Whether Redacted would take something out of Text. What it has already
   --  taken out does not count.
   function Holds_Secret (Text : String) return Boolean is
     (Redacted (Text) /= Text);

end Synapse.Brain.Secrets;
