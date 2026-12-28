package body Synapse.Core.Settings is

   Vault_Dir_Name         : aliased constant String := "SYNAPSE_VAULT_DIR";
   Integrations_Name      : aliased constant String :=
     "SYNAPSE_VAULT_INTEGRATIONS";
   Grammars_Dir_Name      : aliased constant String := "SYNAPSE_GRAMMARS_DIR";
   Query_Path_Name        : aliased constant String :=
     "SYNAPSE_GRAMMARS_QUERY_PATH";
   Lock_Tries_Name        : aliased constant String :=
     "SYNAPSE_GRAMMAR_LOCK_TRIES";
   Push_Every_Name        : aliased constant String :=
     "SYNAPSE_VAULT_PUSH_EVERY";
   Staleness_Name         : aliased constant String :=
     "SYNAPSE_DOCSTRING_STALENESS_DETECTION";
   Work_Dir_Name          : aliased constant String := "SYNAPSE_WORK_DIR";
   Brain_Name             : aliased constant String := "SYNAPSE_BRAIN";
   Brain_Lookup_Name      : aliased constant String := "SYNAPSE_BRAIN_LOOKUP";
   Brain_Stop_Name        : aliased constant String := "SYNAPSE_BRAIN_STOP";
   Irreversible_Name      : aliased constant String :=
     "SYNAPSE_BRAIN_IRREVERSIBLE";
   Brain_Sleep_Name       : aliased constant String := "SYNAPSE_BRAIN_SLEEP";
   Brain_Evict_Name       : aliased constant String := "SYNAPSE_BRAIN_EVICT";
   Brain_Size_Name        : aliased constant String := "SYNAPSE_BRAIN_SIZE";
   Brain_Shown_Name       : aliased constant String := "SYNAPSE_BRAIN_SHOWN";
   Brain_Tokens_Name      : aliased constant String :=
     "SYNAPSE_BRAIN_SLEEP_TOKENS";
   Stand_Turns_Name       : aliased constant String :=
     "SYNAPSE_BRAIN_STAND_TURNS";
   Experience_Name        : aliased constant String :=
     "SYNAPSE_BRAIN_EXPERIENCE";
   Session_Name           : aliased constant String :=
     "SYNAPSE_BRAIN_EXPERIENCE_SESSION";
   Experiences_Name       : aliased constant String :=
     "SYNAPSE_BRAIN_EXPERIENCE_SIZE";
   Days_Name              : aliased constant String :=
     "SYNAPSE_BRAIN_EXPERIENCE_DAYS";
   Small_Days_Name        : aliased constant String :=
     "SYNAPSE_BRAIN_EXPERIENCE_SMALL_DAYS";
   Intentions_Name        : aliased constant String :=
     "SYNAPSE_BRAIN_INTENTION_SIZE";
   Personality_Name       : aliased constant String := "SYNAPSE_PERSONALITY";
   Personality_Evict_Name : aliased constant String :=
     "SYNAPSE_PERSONALITY_EVICT";

   Vault_Dir_Text         : aliased constant String :=
     "The vault: the folder of notes that Synapse reads and writes.";
   Integrations_Text      : aliased constant String :=
     "The integrations layered on the vault's disk store, outermost first. " &
     "The only one is git, which keeps the vault in its own git history.";
   Grammars_Dir_Text      : aliased constant String :=
     "Where tree-sitter grammars are cloned and compiled, shared by every " &
     "project.";
   Query_Path_Text        : aliased constant String :=
     "A folder of hand-written tags queries that replace grammar discovery " &
     "for the extensions they name.";
   Lock_Tries_Text        : aliased constant String :=
     "How many 200 ms retries a grammar clone or compile waits for a lock " &
     "before giving up.";
   Push_Every_Text        : aliased constant String :=
     "With the git integration, how many local commits pile up before a " &
     "background push starts. 0 never pushes.";
   Staleness_Text         : aliased constant String :=
     "Detect stale docstrings at edit time. Any non-empty value turns it " &
     "on.";

   Work_Dir_Text          : aliased constant String :=
     "Where Synapse keeps its working files: the code index has a folder " &
     "in it for each namespace, and synapse-pipeline records its runs in " &
     "pipelines/ under it.";

   Brain_Text             : aliased constant String :=
     "The brain: what Synapse remembers by itself and brings up when it " &
     "fits. off turns every part of it off.";
   Brain_Lookup_Text      : aliased constant String :=
     "Bring up what the brain knows with a prompt and with the result of a " &
     "command.";
   Brain_Stop_Text        : aliased constant String :=
     "Let a pinned fragment stop a command once, and any other one a " &
     "command that can't be taken back. A due intention that names a " &
     "command stops it too.";
   Irreversible_Text      : aliased constant String :=
     "Commands that can't be taken back, beside those Synapse knows, such " &
     "as docker push, terraform apply.";
   Brain_Sleep_Text       : aliased constant String :=
     "What runs once a day. light puts in order what the brain holds, " &
     "without a model. deep also sends transcripts and changed notes to a " &
     "model to find new fragments, keeps where a topic stands up to date " &
     "during a session, and uses tokens.";
   Brain_Evict_Text       : aliased constant String :=
     "Which fragment leaves the full list: the oldest, or a random one.";
   Brain_Size_Text        : aliased constant String :=
     "How many fragments the brain holds, the pinned ones not counted.";
   Brain_Shown_Text       : aliased constant String :=
     "How many fragments one lookup shows at most.";
   Brain_Tokens_Text      : aliased constant String :=
     "The most tokens the sleep runs of one day use, all harnesses " &
     "together.";
   Stand_Turns_Text       : aliased constant String :=
     "After how many turns of a session the brain writes anew where its " &
     "topic stands, in the background and only with a deep sleep. 0 never " &
     "does.";
   Experience_Text        : aliased constant String :=
     "What happened in past sessions and where a topic stands. off neither " &
     "brings it up nor writes it.";
   Session_Text           : aliased constant String :=
     "The most experiences one session writes, not counting where a topic " &
     "stands.";
   Experiences_Text       : aliased constant String :=
     "The most experiences of all topics together, not counting where a " &
     "topic stands.";
   Days_Text              : aliased constant String :=
     "Days until an experience is forgotten, also where a topic stands when " &
     "nobody changed it.";
   Small_Days_Text        : aliased constant String :=
     "Days until a small thing or an open point that was closed is " &
     "forgotten.";
   Intentions_Text        : aliased constant String :=
     "The most open intentions of one topic, those without a topic counting " &
     "together.";
   Personality_Text       : aliased constant String :=
     "The character of the agent, which grows from a seed. off neither " &
     "loads it nor lets it change.";
   Personality_Evict_Text : aliased constant String :=
     "Which trait leaves a full personality: the one that has not shown for " &
     "the longest time (oldest), or a random one.";

   No_Default             : aliased constant String := "";
   Grammars_Default       : aliased constant String :=
     "~/.cache/synapse/grammars";
   Lock_Tries_Default     : aliased constant String := "300";
   Push_Every_Default     : aliased constant String := "5";
   Work_Dir_Default       : aliased constant String := "~/.cache/synapse/work";
   On_Default             : aliased constant String := "on";
   Sleep_Default          : aliased constant String := "light";
   Evict_Default          : aliased constant String := "oldest";
   Size_Default           : aliased constant String := "1000";
   Shown_Default          : aliased constant String := "2";
   Tokens_Default         : aliased constant String := "300000";
   Stand_Turns_Default    : aliased constant String := "5";
   Session_Default        : aliased constant String := "5";
   Experiences_Default    : aliased constant String := "100";
   Days_Default           : aliased constant String := "30";
   Small_Days_Default     : aliased constant String := "7";
   Intentions_Default     : aliased constant String := "10";

   No_Choices             : aliased constant String := "";
   Sleep_Choices          : aliased constant String := "off,light,deep";
   Evict_Choices          : aliased constant String := "oldest,random";

   All_Settings : constant array (Index) of Setting :=
     [(Vault_Dir_Name'Access, Vault_Dir_Text'Access, No_Default'Access,
       Path_Kind, True, True, No_Choices'Access),
      (Integrations_Name'Access, Integrations_Text'Access,
       No_Default'Access, List_Kind, False, True,
       No_Choices'Access),
      (Grammars_Dir_Name'Access, Grammars_Dir_Text'Access,
       Grammars_Default'Access, Path_Kind, False, True,
       No_Choices'Access),
      (Query_Path_Name'Access, Query_Path_Text'Access, No_Default'Access,
       Path_Kind, False, True,
       No_Choices'Access),
      (Lock_Tries_Name'Access, Lock_Tries_Text'Access,
       Lock_Tries_Default'Access, Number_Kind, False, True,
       No_Choices'Access),
      (Push_Every_Name'Access, Push_Every_Text'Access,
       Push_Every_Default'Access, Number_Kind, False, True,
       No_Choices'Access),
      (Staleness_Name'Access, Staleness_Text'Access, No_Default'Access,
       Toggle_Kind, False, True,
       No_Choices'Access),
      (Work_Dir_Name'Access, Work_Dir_Text'Access, Work_Dir_Default'Access,
       Path_Kind, False, True,
       No_Choices'Access),
      (Brain_Name'Access, Brain_Text'Access, On_Default'Access,
       Switch_Kind, False, True, No_Choices'Access),
      (Brain_Lookup_Name'Access, Brain_Lookup_Text'Access, On_Default'Access,
       Switch_Kind, False, True, No_Choices'Access),
      (Brain_Stop_Name'Access, Brain_Stop_Text'Access, On_Default'Access,
       Switch_Kind, False, True, No_Choices'Access),
      (Irreversible_Name'Access, Irreversible_Text'Access, No_Default'Access,
       List_Kind, False, True, No_Choices'Access),
      (Brain_Sleep_Name'Access, Brain_Sleep_Text'Access, Sleep_Default'Access,
       Choice_Kind, False, True, Sleep_Choices'Access),
      (Brain_Evict_Name'Access, Brain_Evict_Text'Access, Evict_Default'Access,
       Choice_Kind, False, True, Evict_Choices'Access),
      (Brain_Size_Name'Access, Brain_Size_Text'Access, Size_Default'Access,
       Number_Kind, False, True, No_Choices'Access),
      (Brain_Shown_Name'Access, Brain_Shown_Text'Access, Shown_Default'Access,
       Number_Kind, False, True, No_Choices'Access),
      (Brain_Tokens_Name'Access, Brain_Tokens_Text'Access,
       Tokens_Default'Access, Number_Kind, False, True, No_Choices'Access),
      (Stand_Turns_Name'Access, Stand_Turns_Text'Access,
       Stand_Turns_Default'Access, Number_Kind, False, True,
       No_Choices'Access),
      (Experience_Name'Access, Experience_Text'Access, On_Default'Access,
       Switch_Kind, False, True, No_Choices'Access),
      (Session_Name'Access, Session_Text'Access, Session_Default'Access,
       Number_Kind, False, True, No_Choices'Access),
      (Experiences_Name'Access, Experiences_Text'Access,
       Experiences_Default'Access, Number_Kind, False, True,
       No_Choices'Access),
      (Days_Name'Access, Days_Text'Access, Days_Default'Access,
       Number_Kind, False, True, No_Choices'Access),
      (Small_Days_Name'Access, Small_Days_Text'Access,
       Small_Days_Default'Access, Number_Kind, False, True,
       No_Choices'Access),
      (Intentions_Name'Access, Intentions_Text'Access,
       Intentions_Default'Access, Number_Kind, False, True,
       No_Choices'Access),
      (Personality_Name'Access, Personality_Text'Access, On_Default'Access,
       Switch_Kind, False, True, No_Choices'Access),
      (Personality_Evict_Name'Access, Personality_Evict_Text'Access,
       Evict_Default'Access, Choice_Kind, False, True,
       Evict_Choices'Access)];

   function Item (I : Index) return Setting is (All_Settings (I));

   function Find (Name : String) return Natural is
   begin
      for I in Index loop
         if All_Settings (I).Name.all = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Find;

end Synapse.Core.Settings;
