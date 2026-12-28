mod common;

type Snapshot = Vec<String>;

struct Move {
    wire: String,
    input: String,
    state: Option<String>,
    effects: Vec<String>,
}

struct Script {
    domain: usize,
    initial: String,
    moves: Vec<Move>,
}

const NAMES: [(&str, &str); 11] = [
    ("account", "Account"),
    ("channels", "Channels"),
    ("chatList", "ChatList"),
    ("history", "History"),
    ("topicList", "TopicList"),
    ("readState", "ReadState"),
    ("outbox", "Outbox"),
    ("priority", "Priority"),
    ("refs", "Refs"),
    ("counters", "Counters"),
    ("refresh", "Refresh"),
];

impl Script {
    fn new(domain: usize, initial: String) -> Self {
        Self {
            domain,
            initial,
            moves: Vec::new(),
        }
    }

    fn add(
        &mut self,
        wire: impl AsRef<str>,
        input: impl AsRef<str>,
        state: Option<String>,
        effects: &[&str],
    ) {
        let (tag, namespace) = NAMES[self.domain];
        self.moves.push(Move {
            wire: format!("{tag}:{}", wire.as_ref()),
            input: format!("Sync.Input.{tag} ({namespace}.Input.{})", input.as_ref()),
            state,
            effects: effects
                .iter()
                .map(|effect| format!("Sync.Effect.{tag} ({namespace}.Effect.{effect})"))
                .collect(),
        });
    }
}

fn tok(n: u64) -> String {
    format!("{{ n := {n} }}")
}

fn some_token(n: Option<u64>) -> String {
    n.map_or("none".to_owned(), |n| format!("some {}", tok(n)))
}

fn channel_id(id: u64) -> String {
    format!("{{ id := {id} }}")
}

fn queue(wanted: &str, running: &str, next: u64) -> String {
    format!(
        "{{ wanted := [{wanted}], running := [{running}], waiting := [], nextToken := {next} }}"
    )
}

fn account(gap: u64, first: u64) -> Script {
    let state = |queue: &str, next| {
        format!(
        "{{ policy := {{ gapWaitMillis := {gap}, kind := Account.PolicyKind.mainApp }}, stored := none,
        queue := [{queue}], status := SyncStatus.catchingUp, nextToken := {next}, resets := 0,
        channelResets := Account.ChannelResets.none }}"
    )
    };
    let entry = |id, token: Option<u64>| {
        let running = token.map_or("none".to_owned(), |t| {
            format!("some (Account.Running.custom {})", tok(t))
        });
        format!("{{ op := Account.Op.custom {id}, running := {running} }}")
    };
    let second = first + 1;
    let mut script = Script::new(0, state("", 0));
    script.add(
        format!("add:{first}"),
        format!("customAdded {first}"),
        Some(state(&entry(first, Some(0)), 1)),
        &[&format!("runCustom {} {first}", tok(0))],
    );
    script.add(
        format!("add:{second}"),
        format!("customAdded {second}"),
        Some(state(
            &format!("{}, {}", entry(first, Some(0)), entry(second, None)),
            1,
        )),
        &[],
    );
    script.add("done:1", format!("customDone {}", tok(1)), None, &[]);
    script.add(
        "done:0",
        format!("customDone {}", tok(0)),
        Some(state(&entry(second, Some(1)), 2)),
        &[&format!("runCustom {} {second}", tok(1))],
    );
    script.add("done:0", format!("customDone {}", tok(0)), None, &[]);
    script.add(
        "done:1",
        format!("customDone {}", tok(1)),
        Some(state("", 2)),
        &[],
    );
    script
}

fn channels(limit: u64, id: u64) -> Script {
    let channel = channel_id(id);
    let state = |channels: &str, next| {
        format!(
        "{{ policy := {{ limit := {limit}, kind := Channels.PolicyKind.mainApp }}, channels := [{channels}],
        accountAsked := [], nextToken := {next} }}"
    )
    };
    let watch_state = |watchers, view_timer| {
        state(&format!(
        "({channel}, {{ stored := none, running := none, held := #[], sources := #[], wantPoll := false,
        wantReset := false, reachable := true, watchers := {watchers}, viewWant := false, viewOnly := false,
        timeout := 30, viewTimer := {}, excluded := false }})", some_token(view_timer)
    ), 1)
    };
    let mut script = Script::new(1, state("", 0));
    script.add(
        format!("watch:{id}"),
        format!("watched {channel}"),
        Some(watch_state(1, Some(0))),
        &[&format!("startTimer {} 1000", tok(0))],
    );
    script.add("timer:1", format!("timerFired {}", tok(1)), None, &[]);
    script.add(
        format!("unwatch:{id}"),
        format!("unwatched {channel}"),
        Some(watch_state(0, None)),
        &[],
    );
    script.add("timer:0", format!("timerFired {}", tok(0)), None, &[]);
    script.add("settle", "resetAsked [] true", None, &["resetsSettled"]);
    script
}

fn chat_list(peer: u64, id: u64) -> Script {
    let hole = |date, message_id, p| {
        format!(
        "{{ folder := 0, index := {{ timestamp := {date}, messageId := {message_id}, peer := {p} }} }}"
    )
    };
    let a = hole(id, id + 1, peer);
    let b = hole(id + 20, id + 2, peer + 1);
    let args_a = format!("0:{id}:{}:{peer}", id + 1);
    let args_b = format!("0:{}:{}:{}", id + 20, id + 2, peer + 1);
    let state = |wanted: &str, running: &str, next| {
        format!(
            "{{ wanted := [{wanted}], running := {running}, waiting := [], nextToken := {next} }}"
        )
    };
    let request = |t, h: &str| format!("some (ChatList.Running.request {} {h} 0)", tok(t));
    let mut script = Script::new(2, state("", "none", 0));
    script.add(
        format!("want:{args_a}"),
        format!("wanted {a}"),
        Some(state(&a, &request(0, &a), 1)),
        &[&format!("send {} {a}", tok(0))],
    );
    script.add(
        format!("want:{args_b}"),
        format!("wanted {b}"),
        Some(state(&format!("{b}, {a}"), &request(0, &a), 1)),
        &[],
    );
    script.add(
        format!("drop:{args_a}"),
        format!("unwanted {a}"),
        Some(state(&b, &request(1, &b), 2)),
        &[
            &format!("cancel {}", tok(0)),
            &format!("send {} {b}", tok(1)),
        ],
    );
    script.add(
        "commit:0",
        format!("committed {} (ChatList.CommitResult.applied)", tok(0)),
        None,
        &[],
    );
    script.add(
        format!("drop:{args_b}"),
        format!("unwanted {b}"),
        Some(state("", "none", 2)),
        &[&format!("cancel {}", tok(1))],
    );
    script
}

fn history(peer: u64, lo: u64) -> Script {
    let hi = lo + 8;
    let count = 15;
    let source = "History.Source.opener";
    let entry = format!(
        "{{ key := {{ peer := {peer}, thread := none, space := 7 }}, direction := History.Direction.range {lo} {hi},
        count := {count}, shape := {{ aroundInfers := false, sparseAround := false, implicit := false,
        reconciles := false, validates := false, occupied := false }} }}"
    );
    let bounds = format!(
        "{{ offsetId := {}, addOffset := -{count}, limit := {count}, maxId := {}, minId := {},
        lo := {lo}, hi := {hi} }}",
        lo - 1,
        hi + 1,
        lo - 1
    );
    let args = format!("{peer}:7:{lo}:{hi}:{count}");
    let state = |wanted: &str, running: &str, next| {
        format!(
        "{{ wanted := [{wanted}], running := [{running}], waiting := [], paused := [], nextToken := {next} }}"
    )
    };
    let fill = format!(
        "{{ token := {}, source := {source}, entry := {entry}, stage := History.Stage.request 0 }}",
        tok(0)
    );
    let mut script = Script::new(3, state("", "", 0));
    script.add(
        format!("want:{args}"),
        format!("wanted ({source}) {entry}"),
        Some(state(&format!("({source}, {entry})"), &fill, 1)),
        &[&format!("send {} {entry} {bounds}", tok(0))],
    );
    script.add(
        format!("confirm:0:{lo}"),
        format!("confirmed {} [{lo}]", tok(0)),
        None,
        &[],
    );
    script.add(
        format!("drop:{args}"),
        format!("unwanted ({source}) {entry}"),
        Some(state("", "", 1)),
        &[&format!("cancel {}", tok(0))],
    );
    script.add(
        format!("confirm:0:{hi}"),
        format!("confirmed {} [{hi}]", tok(0)),
        None,
        &[],
    );
    script
}

fn topic_list(peer: u64, content: u64) -> Script {
    let hole = |p| format!("{{ peer := {p}, index := none }}");
    let h = hole(peer);
    let a = 41;
    let b = 49;
    let plan = format!("{{ hole := {h}, content := {content}, removed := [{b}] }}");
    let state = |t, stage: &str| {
        queue(
            &h,
            &format!(
                "{{ token := {}, hole := {h}, failures := 0, stage := TopicList.Stage.{stage} }}",
                tok(t)
            ),
            t + 1,
        )
    };
    let mut script = Script::new(4, queue("", "", 0));
    script.add(
        format!("want:{peer}"),
        format!("wanted {h}"),
        Some(state(0, "request")),
        &[&format!("send {} {h}", tok(0))],
    );
    script.add(
        format!("page:0:{content}:{a}:{b}"),
        format!(
            "answered {} (TopicList.Answer.page {content} [{a}, {b}])",
            tok(0)
        ),
        Some(state(1, &format!("confirming {content}"))),
        &[&format!("confirm {} {h} [{a}, {b}]", tok(1))],
    );
    script.add(
        format!("confirm:1:{}:{a}", peer + 1),
        format!("confirmed {} {} [{a}]", tok(1), hole(peer + 1)),
        None,
        &[],
    );
    script.add(
        format!("confirm:1:{peer}:{b}"),
        format!("confirmed {} {h} [{b}]", tok(1)),
        Some(state(2, "committing")),
        &[&format!("commit {} {plan}", tok(2))],
    );
    script.add(
        "commit:1",
        format!("committed {} (TopicList.CommitResult.applied)", tok(1)),
        None,
        &[],
    );
    script.add(
        "commit:2",
        format!("committed {} (TopicList.CommitResult.applied)", tok(2)),
        Some(queue("", "", 3)),
        &[],
    );
    script
}

fn read_state(peer: u64, mark: u64, content: u64) -> Script {
    let key = format!("{{ peer := {peer}, thread := none }}");
    let state = |t, stage: &str| {
        queue(
            "",
            &format!(
                "{{ token := {}, want := {{ key := {key}, mark := {mark}, push := true }},
        failures := 0, stage := ReadState.Stage.{stage} }}",
                tok(t)
            ),
            t + 1,
        )
    };
    let plan = format!("ReadState.Plan.pushed {key} {mark} {content}");
    let mut script = Script::new(5, queue("", "", 0));
    script.add(
        format!("change:{peer}:{mark}"),
        format!("changed {key} {mark}"),
        Some(state(0, "request")),
        &[&format!(
            "send {} {key} (ReadState.Request.push {mark})",
            tok(0)
        )],
    );
    script.add(
        "commit:0",
        format!("committed {} (ReadState.CommitResult.applied)", tok(0)),
        None,
        &[],
    );
    script.add(
        format!("answer:0:{content}"),
        format!("answered {} (ReadState.Answer.pushed {content})", tok(0)),
        Some(state(1, "committing")),
        &[&format!("commit {} ({plan})", tok(1))],
    );
    script.add(
        format!("answer:0:{}", content + 1),
        format!(
            "answered {} (ReadState.Answer.pushed {})",
            tok(0),
            content + 1
        ),
        None,
        &[],
    );
    script.add(
        "commit:1",
        format!("committed {} (ReadState.CommitResult.applied)", tok(1)),
        Some(queue("", "", 2)),
        &[],
    );
    script
}

fn outbox(peer: u64, version: u64, content: u64) -> Script {
    let slot = format!("{{ tag := Outbox.Tag.cloudRemove, key := Outbox.EntryKey.peer {peer} }}");
    let entry = |v| format!("{{ slot := {slot}, first := {v}, last := {v} }}");
    let first = entry(version);
    let second = entry(version + 1);
    let state = |wanted: &str, t, request_t, e: &str, stage: &str| {
        queue(wanted,
        &format!("{{ token := {}, entry := {e}, failures := 0, stage := Outbox.Stage.{stage}, request := {} }}",
            tok(t), tok(request_t)), t + 1)
    };
    let plan = format!("Outbox.Plan.applied {first} {content}");
    let mut script = Script::new(6, queue("", "", 0));
    script.add(
        format!("add:{peer}:{version}"),
        format!("added {first} false"),
        Some(state("", 0, 0, &first, "request")),
        &[&format!("send {} {first}", tok(0))],
    );
    script.add(
        format!("add:{peer}:{}", version + 1),
        format!("added {second} false"),
        Some(state(&second, 0, 0, &first, "request")),
        &[],
    );
    script.add(
        format!("answer:0:{content}"),
        format!("answered {} (Outbox.Answer.ok {content})", tok(0)),
        Some(state(&second, 1, 0, &first, "committing")),
        &[&format!("commit {} {} ({plan})", tok(1), tok(0))],
    );
    script.add("commit:0", format!("committed {}", tok(0)), None, &[]);
    script.add(
        "commit:1",
        format!("committed {}", tok(1)),
        Some(state("", 2, 2, &second, "request")),
        &[&format!("send {} {second}", tok(2))],
    );
    script.add(
        format!("drop:{peer}"),
        format!("removed {slot}"),
        Some(queue("", "", 3)),
        &[&format!("cancel {}", tok(2))],
    );
    script
}

fn priority() -> Script {
    let state = |phase: &str, committed, held, timer, next| {
        format!(
        "{{ policy := {{ kind := Priority.PolicyKind.mainApp, capMillis := 10000 }}, phase := Priority.Status.{phase},
        committed := {committed}, known := false, firstPage := [], holeAbove := false, pending := [],
        held := {held}, timer := {}, nextToken := {next} }}", some_token(timer)
    )
    };
    let mut script = Script::new(7, state("catchingUp", false, false, None, 0));
    script.add(
        "start",
        "chainStarted",
        Some(state("catchingUp", false, true, Some(0), 1)),
        &[
            "hold (Priority.Class.background)",
            &format!("startTimer {} 10000", tok(0)),
        ],
    );
    script.add("timer:1", format!("timerFired {}", tok(1)), None, &[]);
    script.add(
        "timer:0",
        format!("timerFired {}", tok(0)),
        Some(state("catchingUp", false, false, None, 1)),
        &["release (Priority.Class.background) true"],
    );
    script.add(
        "start",
        "chainStarted",
        Some(state("catchingUp", false, true, Some(1), 2)),
        &[
            "hold (Priority.Class.background)",
            &format!("startTimer {} 10000", tok(1)),
        ],
    );
    script.add("timer:0", format!("timerFired {}", tok(0)), None, &[]);
    script.add(
        "idle",
        "idle",
        Some(state("idle", true, false, None, 2)),
        &[
            "status (Priority.Status.idle)",
            "release (Priority.Class.background) false",
        ],
    );
    script
}

fn refs(peer: u64, gen: u64, content: u64) -> Script {
    let key = format!("{{ peer := {peer}, kind := Refs.Kind.reply }}");
    let want = |g| format!("{{ key := {key}, gen := {g}, visible := true }}");
    let state = |wanted: &str, t, generation, stage: &str| {
        queue(
            wanted,
            &format!(
                "{{ token := {}, want := {}, failures := 0, stage := Refs.Stage.{stage} }}",
                tok(t),
                want(generation)
            ),
            t + 1,
        )
    };
    let plan = format!("Refs.Plan.resolved {key} {gen} {content}");
    let mut script = Script::new(8, queue("", "", 0));
    script.add(
        format!("want:{peer}:{gen}"),
        format!("wanted {key} {gen} true"),
        Some(state("", 0, gen, "request")),
        &[&format!("send {} {key} {{ gen := {gen} }}", tok(0))],
    );
    script.add(
        format!("want:{peer}:{}", gen + 1),
        format!("wanted {key} {} true", gen + 1),
        Some(state(&want(gen + 1), 0, gen, "request")),
        &[],
    );
    script.add(
        format!("answer:0:{content}"),
        format!("answered {} (Refs.Answer.resolved {content})", tok(0)),
        Some(state(&want(gen + 1), 1, gen, "committing")),
        &[&format!("commit {} ({plan})", tok(1))],
    );
    script.add(
        "commit:0",
        format!("committed {} (Refs.CommitResult.applied)", tok(0)),
        None,
        &[],
    );
    script.add(
        "commit:1",
        format!("committed {} (Refs.CommitResult.applied)", tok(1)),
        Some(state("", 2, gen + 1, "request")),
        &[&format!("send {} {key} {{ gen := {} }}", tok(2), gen + 1)],
    );
    script.add(
        format!("drop:{peer}"),
        format!("dropped {key}"),
        Some(queue("", "", 3)),
        &[&format!("cancel {}", tok(2))],
    );
    script
}

fn counters(peer: u64, version: u64, content: u64) -> Script {
    let key = format!("{{ peer := {peer}, thread := none, kind := Counters.Kind.mention }}");
    let state = |wanted: &str, running: &str, next| {
        format!(
        "{{ visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [{wanted}],
        running := [{running}], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [],
        quietTimer := none, capTimer := none, nextToken := {next} }}"
    )
    };
    let request = |v| format!("Counters.Request.readAll {key} {v}");
    let op = |t, v, stage: &str| {
        format!(
            "{{ token := {}, request := {}, failures := 0, stage := Counters.Stage.{stage} }}",
            tok(t),
            request(v)
        )
    };
    let next = version + 1;
    let queued = format!("Counters.Want.readAll {key} {next}");
    let plan = format!("Counters.Plan.read {key} {version} {content}");
    let mut script = Script::new(9, state("", "", 0));
    script.add(
        format!("read:{peer}:{version}"),
        format!("readAll {key} {version}"),
        Some(state("", &op(0, version, "request"), 1)),
        &[&format!("send {} ({})", tok(0), request(version))],
    );
    script.add(
        format!("read:{peer}:{next}"),
        format!("readAll {key} {next}"),
        Some(state(&queued, &op(0, version, "request"), 1)),
        &[],
    );
    script.add(
        format!("answer:0:{content}"),
        format!("answered {} (Counters.Answer.answered {content})", tok(0)),
        Some(state(&queued, &op(1, version, "committing"), 2)),
        &[&format!("commit {} ({plan})", tok(1))],
    );
    script.add(
        "commit:0",
        format!("committed {} (Counters.CommitResult.done [] [])", tok(0)),
        None,
        &[],
    );
    script.add(
        "commit:1",
        format!("committed {} (Counters.CommitResult.done [] [])", tok(1)),
        Some(state("", &op(2, next, "request"), 3)),
        &[&format!("send {} ({})", tok(2), request(next))],
    );
    script.add(
        "commit:2",
        format!("committed {} (Counters.CommitResult.done [] [])", tok(2)),
        None,
        &[],
    );
    script
}

const REFRESH_ENTRIES: [&str; 50] = [
    "appConfiguration",
    "termsOfService",
    "appUpdate",
    "promoData",
    "contactBirthdays",
    "globalNotificationSettings",
    "archiveStats",
    "suggestedChatListFilters",
    "joinedCommunities",
    "availableReactions",
    "attachMenuBots",
    "messageEffects",
    "recentReactions",
    "topReactions",
    "defaultTagReactions",
    "recentStatusEmoji",
    "featuredStatusEmoji",
    "featuredChannelStatusEmoji",
    "uniqueStarGifts",
    "profilePhotoEmoji",
    "groupPhotoEmoji",
    "backgroundIconEmoji",
    "disabledChannelStatusEmoji",
    "greetingStickers",
    "premiumStickers",
    "allPremiumStickers",
    "animatedEmoji",
    "animatedEmojiAnimations",
    "genericEmojiEffects",
    "iconStatusEmoji",
    "iconChannelStatusEmoji",
    "iconTopicEmoji",
    "emojiGroups",
    "emojiStatusGroups",
    "emojiProfilePhotoGroups",
    "emojiStickerGroups",
    "notificationSounds",
    "peerColors",
    "peerProfileColors",
    "starGifts",
    "savedMusicIds",
    "emojiGame",
    "cloudAITextStyles",
    "premiumPromo",
    "autodownloadSettings",
    "webBrowserSettings",
    "chatThemes",
    "cloudTheme",
    "transcriptionModels",
    "recentInlineBots",
];

fn refresh(delay: u64) -> Script {
    let state = |held, launched, active: &[(usize, u64)], answered: bool, next| {
        let entries = REFRESH_ENTRIES.iter().enumerate().map(|(i, entry)| {
            let in_flight = active.iter().find_map(|&(index, token)| (i == index).then_some(token));
            let stored = answered && i == 0;
            let due = launched && in_flight.is_none() && !stored;
            format!("{{ entry := Refresh.Entry.{entry}, due := {due}, inFlight := {}, failures := 0,
                timer := {}, expired := false }}", some_token(in_flight), some_token(stored.then_some(4)))
        }).collect::<Vec<_>>().join(", ");
        format!("{{ entries := [{entries}], held := {held}, launched := {launched}, nextToken := {next} }}")
    };
    let send = |t, entry, hash| format!("send {} (Refresh.Entry.{entry}) {hash}", tok(t));
    let timer = |t, millis| format!("startTimer {} {millis}", tok(t));
    let mut script = Script::new(10, state(true, false, &[], false, 0));
    script.add(
        "launch",
        "launched true",
        Some(state(true, true, &[], false, 0)),
        &[],
    );
    script.add(
        "release",
        "held false",
        Some(state(
            false,
            true,
            &[(0, 0), (1, 1), (2, 2), (3, 3)],
            false,
            4,
        )),
        &[
            &send(0, "appConfiguration", true),
            &timer(0, 30000),
            &send(1, "termsOfService", false),
            &timer(1, 30000),
            &send(2, "appUpdate", false),
            &timer(2, 30000),
            &send(3, "promoData", false),
            &timer(3, 30000),
        ],
    );
    script.add(
        format!("answer:4:{delay}"),
        format!("answered {} (some {delay})", tok(4)),
        None,
        &[],
    );
    script.add(
        format!("answer:0:{delay}"),
        format!("answered {} (some {delay})", tok(0)),
        Some(state(
            false,
            true,
            &[(1, 1), (2, 2), (3, 3), (4, 5)],
            true,
            6,
        )),
        &[
            &timer(4, delay),
            &send(5, "contactBirthdays", false),
            &timer(5, 30000),
        ],
    );
    script.add("timer:0", format!("timerFired {}", tok(0)), None, &[]);
    script
}

struct Session {
    gap: u64,
    limit: u64,
    scripts: Vec<Script>,
}

impl Session {
    fn new(variation: u64) -> Self {
        let (gap, limit) = (700 + variation, 80 + variation);
        let peer = 301 + variation;
        let value = 7001 + variation;
        Self {
            gap,
            limit,
            scripts: vec![
                account(gap, value),
                channels(limit, peer),
                chat_list(peer, value),
                history(peer, 3 + variation),
                topic_list(peer, value),
                read_state(peer, value + 20, value + 1),
                outbox(peer, value + 30, value + 2),
                priority(),
                refs(peer, value + 40, value + 3),
                counters(peer, value + 50, value + 4),
                refresh(value + 60),
            ],
        }
    }

    fn ordered(&self) -> Vec<(usize, &Move)> {
        let mut first_wave = Vec::new();
        let mut rest = Vec::new();
        for script in &self.scripts {
            first_wave.push((script.domain, &script.moves[0]));
            rest.extend(script.moves[1..].iter().map(|step| (script.domain, step)));
        }
        first_wave.extend(rest);
        first_wave
    }

    fn shuffled(&self, mut seed: u32) -> Vec<(usize, &Move)> {
        let mut active: Vec<_> = self
            .scripts
            .iter()
            .map(|script| (script.domain, script.moves.iter()))
            .collect();
        let mut result = Vec::new();
        while !active.is_empty() {
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            let index = seed as usize % active.len();
            let (domain, moves) = &mut active[index];
            result.push((*domain, moves.next().unwrap()));
            if moves.len() == 0 {
                drop(active.swap_remove(index));
            }
        }
        result
    }

    fn wire(&self, mode: &str, moves: &[(usize, &Move)]) -> String {
        let mut args = vec![
            mode.to_owned(),
            self.gap.to_string(),
            self.limit.to_string(),
        ];
        args.extend(moves.iter().map(|(_, action)| action.wire.clone()));
        args.join(";")
    }

    fn check(&self, modes: &[&str], moves: &[(usize, &Move)]) {
        assert_eq!(moves.len(), 60, "bounded history length");
        let wires: Vec<_> = modes.iter().map(|mode| self.wire(mode, moves)).collect();
        let args: Vec<_> = wires.iter().map(String::as_str).collect();
        let actual = common::run("Branchsync", &args);
        for (&mode, output) in modes.iter().zip(&actual) {
            let (frames, retained_states, retained_inputs): (
                Vec<(Snapshot, Vec<String>)>,
                Vec<Snapshot>,
                Vec<String>,
            ) = serde_json::from_str(output).expect("frames, retained states and retained inputs");
            let keep_state = matches!(mode, "state" | "both");
            let keep_input = matches!(mode, "input" | "both");
            assert_eq!(frames.len(), moves.len(), "{mode}: frame count");
            assert_eq!(
                retained_states.len(),
                if keep_state { moves.len() } else { 0 },
                "{mode}: retained state count"
            );
            assert_eq!(
                retained_inputs.len(),
                if keep_input { moves.len() } else { 0 },
                "{mode}: retained input count"
            );

            let mut expected: Snapshot = self.scripts.iter().map(|s| s.initial.clone()).collect();
            for (i, ((domain, action), (state, effects))) in moves.iter().zip(&frames).enumerate() {
                let context = format!("{mode} step {i} ({})", action.wire);
                if keep_state {
                    check_state(
                        &retained_states[i],
                        &expected,
                        &format!("{context}, earlier state"),
                    );
                }
                if keep_input {
                    assert_eq!(
                        normalized(&retained_inputs[i]),
                        normalized(&action.input),
                        "{context}, earlier input"
                    );
                }
                if let Some(change) = &action.state {
                    expected[*domain].clone_from(change);
                }
                check_state(state, &expected, &context);
                assert_eq!(
                    effects.iter().map(|e| normalized(e)).collect::<Vec<_>>(),
                    action
                        .effects
                        .iter()
                        .map(|e| normalized(e))
                        .collect::<Vec<_>>(),
                    "{context}, ordered tagged effects"
                );
            }
        }
    }
}

fn normalized(repr: &str) -> String {
    repr.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn check_state(actual: &Snapshot, expected: &Snapshot, label: &str) {
    assert_eq!(actual.len(), NAMES.len(), "{label}, domain count");
    for ((actual, expected), (domain, _)) in actual.iter().zip(expected).zip(NAMES) {
        assert_eq!(
            normalized(actual),
            normalized(expected),
            "{label}, {domain} state"
        );
    }
}

#[test]
fn branch_sync_domain_tokens_overlap_without_consuming_other_queues() {
    let session = Session::new(0);
    session.check(&["unique", "state", "input", "both"], &session.ordered());
}

#[test]
fn branch_sync_bounded_interleavings_keep_prior_states_and_inputs() {
    for (variation, seed) in [0x1927_d165, 0x894b_71c2, 0x6b50_21df]
        .into_iter()
        .enumerate()
    {
        let session = Session::new(1 + variation as u64);
        session.check(&["unique", "both"], &session.shuffled(seed));
    }
}
