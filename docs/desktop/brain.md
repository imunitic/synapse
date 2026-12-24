# Brain

The brain is what Synapse remembers by itself: short lessons, and what happened in past sessions. It brings them up when they fit what an agent is doing. The Brain area shows what it holds and what is in use at the moment. Open it with the brain icon on the rail. [Synapse Brain](../synapse/synapse-brain.md) explains how the brain works.

![The list of the brain with a line that glows, and the tab of a fragment](img/brain.png)

## See when the brain is used

The icon on the rail glows for about three seconds when something the brain holds comes up in a session, is used, or stops a command. It does so whatever page shows, and for the sessions in every terminal of this computer, also those outside the app. To keep it still, turn off "Let the icon glow when the brain is used" in the [settings](settings.md#brain).

While the list shows, the line that was used glows too. One that stopped a command glows red and says "stopped a command". A closed topic glows for the lines in it. The setting is only for the icon, so the lines glow also when it is off.

## Browse and search the list

The side panel lists what the brain holds by topic, with the largest topic first. Click a topic to open or shut it; the app remembers which ones are open. What has no topic is under "everywhere".

Two kinds of entries are in the list:

- A fragment, with a round mark, is one piece of knowledge. A ring around the mark means that it is pinned.
- An experience, with a diamond, is what happened in a session. Its line shows what it is about. "Where it stands" says how far the work on the topic is; its tab always shows what was written last.

In a topic, "Where it stands" comes first, then the pinned fragments, then the other fragments with the last used first, and then the other experiences with the newest first.

Type into "Search the brain" to find entries by their text and by the words that wake them. All words have to occur, in any case. Clear the field to go back to the whole list.

The list follows the brain: what an agent learns or forgets shows by itself. A new brain is empty and fills as agents work.

## Look at an entry

Click a line to open the entry in a tab. It shows:

- The whole text.
- About: its topic, its day, [how sure the brain is](../synapse/synapse-brain.md#how-sure-the-brain-is) and why, and where it comes from. Click the name of a note to open the note.
- What wakes it: its cues, which are the words that bring it up, with how often each one came up and how often that helped. Below them is what woke it last.
- Linked to: the fragments that are mostly used together with it. Click one to open it.

Looking at an entry changes nothing in the brain.

## Pin or forget an entry

- "Pin" makes a fragment a rule: the brain never forgets it, and it stops a command that wakes it once. "Unpin" takes that back. A fragment from text that others wrote, such as a web page, cannot be pinned. See [Pinned fragments are rules](../synapse/synapse-brain.md#pinned-fragments-are-rules).
- "Forget…" deletes the entry. It asks first, because this cannot be taken back. A pinned fragment has to be unpinned before.

The text of an entry cannot be changed here. To correct one, ask an agent to learn the right one in its place.

## When the brain is switched off

The panel then says so, with a button to the settings. Set `SYNAPSE_BRAIN` to `on` there to switch it on.
