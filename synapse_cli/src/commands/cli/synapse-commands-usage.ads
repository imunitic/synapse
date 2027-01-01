--  The subcommand listing, one text for every entry point, so a table cannot
--  describe itself differently from the usage a person reads.

package Synapse.Commands.Usage is

   LF : constant Character := Character'Val (10);

   Text : constant String :=
      "usage: synapse <subcommand> [args]" & LF &
      "" & LF &
      "  tags <file>                tags for one file" & LF &
      "  tags --paths <list-file>   tags for every listed file, i" &
      "n one batch" & LF &
      "  tags --list-extensions     every extension with a usable" &
      " grammar" & LF &
      "  tags-cache --repo-root <dir> --cache <file> --paths <tsv" &
      ">" & LF &
      "  tags-cache --dump <file>   what the cache holds" & LF &
      "  tags-cache --refs <file>   _refs.tsv rows from the cache" & LF &
      "  index refresh [--repo <dir> | --namespace <repo>@<branch>]" &
      LF &
      "                             brings a code index up to date" & LF &
      "  index lookup <path>        the cluster holding one path" & LF &
      "  index map                  the area map" & LF &
      "  index show <area|cluster>  what an area or a cluster holds" &
      LF &
      "  index find <text>          the files, areas and clusters mat" &
      "ching a text" & LF &
      "  index list [--json]        every code index on this machine" &
      LF &

      "  enumerate [--reenumerate]  files worth graphing," &
      " into the work dir" & LF &
      "  frontmatter get <path> <key>             read one frontm" &
      "atter field" & LF &
      "  frontmatter set <path> <key> <value>    set one frontmat" &
      "ter field, byte-preserving" & LF &
      "  frontmatter set <path> --add-tag|--remove-tag <tag>   sa" &
      "me, for the tags field" & LF &
      "  config list [--format json|text]   every setting of sy" &
      "napse.conf, its value and where it comes from" & LF &
      "  config set <KEY> <value>   write one setting into the " &
      "file that holds it, byte-preserving" & LF &
      "  config unset <KEY>         remove one setting from tha" &
      "t file" & LF &
      "  configure <claude|codex|opencode>   install Synapse's hook" &
      "s and skills for a harness" & LF &
      "  harness list [--json]      each harness, where it is and " &
      "whether Synapse is installed in it" & LF &
      "  harness session <name> --dir <folder> [--json]   set up a " &
      "session with Synapse and print how to start it" & LF &
      "  work-dir [--root | --list | --namespace <repo>@<branch>]   " &
      "where Synapse keeps its working files" & LF &
      "  projects [list] [--format json|text]   the projects of s" &
      "ynapse-projects.conf" & LF &
      "  projects add <name> <prefix>   one more project, checked" &
      " first" & LF &
      "  brain ask <text>           what the brain and the vault " &
      "have on a question" & LF &
      "  brain learn --cue <words> --session <harness>:<id> [...]" &
      "   keep the lesson on stdin" & LF &
      "  brain remember --matter <words>|--stand --session <harnes" &
      "s>:<id> [...]   keep what happened or is to do, on stdin" & LF &
      "  brain forget|unmark <id>   delete a fragment, an experienc" &
      "e or an intention, or say that an experience is no fact" & LF &
      "  brain list [--topic <name>] [--format json|text]   w" &
      "hat the brain holds" & LF &
      "  brain log [--since <time>] [--topic <name>] [--format jso" &
      "n|text] [--follow]   what happened in the brain, today or" &
      " since then" & LF &
      "  brain pin [--severity warn|ask] <id>   keep a fragment ou" &
      "tside the list, as a rule" & LF &
      "  brain unpin <id>           put it back into the list" & LF &
      "  brain nap [--rebuild]      work what is new into the bra" &
      "in" & LF &
      "  brain sleep [--harness <name>]   put the brain in order, " &
      "and with a harness learn from past sessions and notes, wi" &
      "th its model" & LF &
      "  brain stand --session <harness>:<id>   bring where the to" &
      "pic of a session stands up to date, with the model of its" &
      " harness, which gets the text of the session; the hooks r" &
      "un it when the deep sleep is on" & LF &
      "  brain report [<date>]      what the sleep runs of a day " &
      "did" & LF &
      "  personality seed [<prompt>|--file <path>]   begin the cha" &
      "racter of the agents, or from stdin" & LF &
      "  personality notice|show|log|reset [...]   a trait that sh" &
      "owed, what there is, what changed, and back" & LF &
      "  vault-read <path>          a note's full body" & LF &
      "  vault-write <path>         write a note's full body, fro" &
      "m stdin" & LF &
      "  vault-list                 every note in the vault, recu" &
      "rsively" & LF &
      "  vault-check                read-only conformance audit o" &
      "ver schema-declaring notes" & LF &
      "  schema list|show <id>|check <file>|-|new <kind> [--json]" & LF &
      "                             the note schemas of the vault a" &
      "nd the package" & LF &
      "  vault-search [--fields <f1,f2,...>]   a list of patterns, " &
      "or a JsonLogic rule, from stdin, TSV rows out" & LF &
      "  vault-search-text <query> [--namespace <repo>@<branch>] " &
      "[--path-filter]   full-text search: node, score, matching " &
      "line ranges" & LF &
      "  vault-doc-map <path>       headings/block ids/frontmatte" &
      "r keys, for a vault-patch target" & LF &
      "  vault-patch <path> --heading|--block|--frontmatter <targ" &
      "et>" & LF &
      "              [--append|--prepend|--replace] [--create] [--" &
      "drop-subsections]   content from stdin" & LF &
      "  vault-edit <path> --old <text>|--old-file <file> [--all]" &
      "   new text from stdin" & LF &
      "  vault-backlinks <path>     node<TAB>count, per file link" &
      "ing to <path>" & LF &
      "  vault-links <path>         outgoing link targets from <p" &
      "ath>" & LF &
      "  vault-unresolved           source<TAB>target<TAB>count, " &
      "one row per broken link" & LF &
      "  vault-orphans              notes with no backlinks" & LF &
      "  vault-deadends             notes with no outgoing links" & LF &
      "  vault-ambiguous            source<TAB>target<TAB>candida" &
      "te<TAB>count, one row per (source, target, candidate)" & LF &
      "  vault-rename <old-path> <new-path>   moves a note and re" &
      "writes every referring wikilink" & LF &
      "  vault-delete <path>        removes a note, unlinking eve" &
      "ry referring wikilink to plain text" & LF &
      "  build-refs [--cache <f>] [--out <f>]   _refs.tsv from th" &
      "e tags cache" & LF &
      "  build-deps [--repo <dir>] [--out <f>]  _deps.tsv, per-fi" &
      "le declared dependencies" & LF &
      "  build-namespaces [--repo <dir>] [--out <f>]  _namespaces" &
      ".tsv, per-file declared namespace" & LF &
      "  callers <name> [--all|--defs] [--json]   repo-wide sites" &
      " of an exact name" & LF &
      "  namespace [--repo <dir>]   the {repo}@{branch} key for a" &
      " checkout" & LF &
      "  now [--built-at]           machine-local timestamp, RFC3" &
      "339 or built_at's shape" & LF &
      "  context                    this checkout's area map and t" &
      "he commands that answer questions about the code" & LF &
      "  doctor [--repo <dir>] [--format text|json]" & LF &
      "                             check every precondition the " &
      "rest of the system" & LF &
      "                             tolerates silently, the harnesses " &
      "among them" & LF &
      "  graph-clean [--dry-run]    drop namespaces whose branch " &
      "is gone upstream" & LF &
      "";

end Synapse.Commands.Usage;
