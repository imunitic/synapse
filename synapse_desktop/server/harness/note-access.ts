// What a session that writes a note may reach, for the harnesses that hold it to a list.

// The read-only commands the skills chain the synapse program with.
export const HELPERS = ['ls', 'head', 'tail', 'cat', 'grep', 'sort', 'wc']

// The files the skills keep their lists in, which a session may read.
export const LIST_FILES = ['~/.config/synapse/**', '~/.claude/synapse-*.conf']

// The only list a session may add to: the tag vocabulary. A project is chosen by a
// person, since it names the folder and the prefix of every note after it, so
// `synapse-projects.conf` is read and never changed here.
export const TAG_FILES = [
  '~/.config/synapse/synapse-tag-vocabulary.conf',
  '~/.claude/synapse-tag-vocabulary.conf',
]
