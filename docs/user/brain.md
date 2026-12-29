# Brain

The brain is what Synapse remembers by itself: short lessons, what happened in past sessions, and what is still to be done. It brings them up when they fit what an agent is doing. The Brain area shows what it holds and what is in use at the moment. Open it with the brain icon on the rail. [The Brain](the-brain.md) explains what it is for.

![The list of the brain with a line that glows, and the tab of a fragment](img/brain.png)

## See when the brain is used

The icon on the rail glows for about three seconds when something the brain holds comes up in a session, is used, or stops a command. It does so whatever page shows, and for the sessions in every terminal of this computer, also those outside the app. To keep it still, turn off "Let the icon glow when the brain is used" in the [settings](settings.md#brain).

While the list shows, the line that was used glows too. One that stopped a command glows red and says "stopped a command". A closed topic glows for the lines in it. The setting is only for the icon, so the lines glow also when it is off.

## Browse and search the list

The side panel lists what the brain holds by topic, with the largest topic first. Click a topic to open or shut it; the app remembers which ones are open. What has no topic is under "everywhere". A topic has a folder in front of its name, and "everywhere" has a globe.

Three kinds of entries are in the list:

- A fragment, with a light bulb, is one piece of knowledge. A pinned fragment has a pin instead.
- An [intention](../cli/synapse-brain.md#intentions), with a circle and a check mark in it, is something still to be done. Its line shows what it is about.
- An experience, with a clock and an arrow back, is what happened in a session. Its line shows what it is about. "Where it stands", with a flag, says how far the work on the topic is; its tab always shows what was written last.

In a topic, "Where it stands" comes first, then the pinned fragments, then the other fragments with the last used first, then the intentions with the one made last first, and then the other experiences with the newest first.

Type into "Search the brain" to find entries by their text and by the words that wake them. All words have to occur, in any case. Clear the field to go back to the whole list.

The list follows the brain: what an agent learns or forgets shows by itself. A new brain is empty and fills as agents work.

## See the map

Click the map button at the top of the panel to open the map in a tab. It shows the whole brain at once, and what is in use lights up.

![The map of the brain with a lit fragment, the card "Lit last" beside it and the day below](img/brain-map.png)

The map is a stack of layers:

| Layer        | What lies on it                                                             |
| ------------ | --------------------------------------------------------------------------- |
| Always there | Pinned fragments, with a ring                                               |
| Lessons      | The other fragments, round                                                  |
| Intentions   | What is still to be done, as triangles                                      |
| Experiences  | What happened, as diamonds. The largest one in a topic is "Where it stands" |
| Sessions     | The sessions that the entries come from                                     |
| Vault        | The notes that the entries come from                                        |

- Each topic is a column through all layers, and a wider one holds more. What has no topic is in "everywhere", at the right. With more than seven topics, the smallest share the column "others".
- A thread leads from each entry down to the session or note it comes from.
- An entry that was used more often is bigger. A line joins two fragments that are mostly used together.
- A layer that holds nothing is thin and says so.

A session is called by its title, or by its harness and day when it has none. With more than ten sessions or notes, move the mouse over one to see its name.

Entries keep their places as far as they can, so you can learn where things are. Move the mouse over an entry to read its line. While the map shows, a click on an entry or on its line in the list marks it in both, and no other tab opens. To take the mark away, click beside the entries, or choose the marked line in the list again.

Click a session or a note to see everything that was learned there: the map marks its entries, and the card beside the map lists them. Choose one in the card to mark it. For a note, "Open the note" opens it.

### What the light means

The card "What the light means" shows the icons of the list next to the shapes of the map.

An entry that comes up glows with its thread, and what it is linked to glows faintly. One that is used or new also flashes, and one that stopped a command glows red. An intention that is done moves down into the experience it became, or fades when it left none. The glow fades within an hour, so the map also shows what was in use lately.

A search in the brain sends a light down through the layers. The column of a topic lights up among the experiences when "Where it stands" is written. While the brain sleeps, the map is dim for a few seconds and the light rises, because sleep makes lessons out of what happened. If your system asks for less motion, no light moves, pulses or flashes.

### What was lit last

The card beside the map, or below it in a narrow window, shows the entry that was lit last, or the one you marked: its text, what woke it, its topic, its source and its cues. You can [pin or forget](#pin-or-forget-an-entry) it there. "What happened" lists the last events in words.

### Go back in the day

The bars below the map show how much happened in each quarter of an hour. Move the slider over them to see the map as it was lit at that time, or choose an earlier day. "Play the day" runs through the day in 30 seconds, and "Now" goes back to the present.

The map always shows what the brain holds today. What was in use then and is forgotten by now shows as an empty point, and the card says that the brain no longer holds it.

## Look at an entry

Click a line to open the entry in a tab, while the map does not show. It shows:

- The whole text.
- About: its topic, its day, for an intention when it is due, [how sure the brain is](../cli/synapse-brain.md#how-sure-the-brain-is) and why, and where it comes from. Click the name of a note to open the note.
- What wakes it: its cues, which are the words that bring it up, with how often each one came up and how often that helped. Below them is what woke it last.
- Linked to: the fragments that are mostly used together with it. Click one to open it.

Looking at an entry changes nothing in the brain.

## Pin or forget an entry

- "Pin" makes a fragment a rule: the brain never forgets it, and it stops a command that wakes it once. "Unpin" takes that back. A fragment from text that others wrote, such as a web page, cannot be pinned. See [Pinned fragments are rules](../cli/synapse-brain.md#pinned-fragments-are-rules).
- "Forget…" deletes the entry, and drops an intention. It asks first, because this cannot be taken back. A pinned fragment has to be unpinned before.

The text of an entry cannot be changed here. To correct one, ask an agent to learn the right one in its place.

## When the brain is switched off

The panel and the map then say so, with a button to the settings. Set `SYNAPSE_BRAIN` to `on` there to switch it on.
