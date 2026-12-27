mod common;

const DOMAINS: [(&str, &str); 11] = [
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

const ZERO: &str = "{ n := 0 }";
const ONE: &str = "{ n := 1 }";
const LARGE: &str = "18446744073709551616";
const CHANNEL: &str = "{ id := 17 }";
const READ_KEY: &str = "{ peer := 17, thread := some 0 }";
const STORY_KEY: &str = "{ peer := 17, kind := SyncCore.Refs.Kind.story }";
const COUNTER_KEY: &str = "{ peer := 17, thread := none, kind := SyncCore.Counters.Kind.reaction }";
const CHAT_HOLE: &str =
    "{ folder := 1, index := { timestamp := 101, messageId := 19, peer := 17 } }";
const NEXT_HOLE: &str =
    "{ folder := 1, index := { timestamp := 102, messageId := 20, peer := 17 } }";
const TOPIC_HOLE: &str = "{ peer := 17, index := none }";
const STORY_ENTRY: &str = concat!(
    "{ slot := { tag := SyncCore.Outbox.Tag.viewedStories, key := SyncCore.Outbox.EntryKey.peer 17 }, ",
    "first := 4, last := 6 }"
);
const HISTORY_ENTRY: &str = concat!(
    "{ key := { peer := 17, thread := none, space := 0 }, direction := SyncCore.History.Direction.range 4 9, ",
    "count := 12, shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
    "reconciles := false, validates := false, occupied := false } }"
);
const HISTORY_BOUNDS: &str =
    "{ offsetId := 3, addOffset := -12, limit := 12, maxId := 10, minId := 3, lo := 4, hi := 9 }";

fn wrapped(domain: &str, inner_domain: &str, kind: &str, payload: &str) -> String {
    format!("SyncCore.Sync.{kind}.{domain} (SyncCore.{inner_domain}.{kind}.{payload})")
}

fn diagnostics(kind: &str, cases: &[(&str, &str, &str, &str)]) {
    let query_kind = kind.to_ascii_lowercase();
    let arguments: Vec<_> = cases
        .iter()
        .map(|(_, _, sample, _)| format!("{query_kind}|{sample}"))
        .collect();
    let inputs: Vec<_> = arguments.iter().map(String::as_str).collect();
    let actual = common::run("SyncPayload", &inputs);
    for ((domain, inner_domain, sample, payload), got) in cases.iter().zip(actual) {
        assert_eq!(
            got,
            wrapped(domain, inner_domain, kind, payload),
            "{sample}"
        );
    }
}

fn distinct(kind: &str, records: &[String]) {
    let pairs: Vec<_> = records
        .iter()
        .flat_map(|left| records.iter().map(move |right| (left, right)))
        .collect();
    let queries: Vec<_> = pairs
        .iter()
        .map(|(left, right)| format!("same{kind}|{left}|{right}"))
        .collect();
    let arguments: Vec<_> = queries.iter().map(String::as_str).collect();
    let actual = common::run("SyncPayload", &arguments);
    for (((left, right), query), observed) in pairs.iter().zip(queries).zip(actual) {
        assert_eq!(
            observed,
            if left == right { "true" } else { "false" },
            "{query}"
        );
    }
}

fn recorded_flow(actions: &[&str], expected: &[Vec<String>]) {
    let argument = format!("flow|{}", actions.join("|"));
    let output: Vec<_> = expected
        .iter()
        .map(|effects| format!("#[{}]", effects.join(", ")))
        .collect();
    assert_eq!(
        common::run("SyncPayload", &[&argument]),
        [output.join(" | ")]
    );
}

#[test]
fn domain_tags_distinguish_identical_timer_callbacks() {
    let records: Vec<_> = DOMAINS
        .iter()
        .map(|(domain, _)| format!("{domain}:timer:{LARGE}"))
        .collect();
    let rendered = format!("timerFired {{ n := {LARGE} }}");
    let cases: Vec<_> = DOMAINS
        .iter()
        .zip(&records)
        .map(|(&(domain, inner), record)| (domain, inner, record.as_str(), rendered.as_str()))
        .collect();
    diagnostics("Input", &cases);
    distinct("Input", &records);
}

#[test]
fn domain_tags_distinguish_identical_timer_effects() {
    let records: Vec<_> = DOMAINS
        .iter()
        .map(|(domain, _)| format!("{domain}:timer:0:{LARGE}"))
        .collect();
    let rendered = format!("startTimer {ZERO} {LARGE}");
    let cases: Vec<_> = DOMAINS
        .iter()
        .zip(&records)
        .map(|(&(domain, inner), record)| (domain, inner, record.as_str(), rendered.as_str()))
        .collect();
    diagnostics("Effect", &cases);
    distinct("Effect", &records);
}

#[test]
fn tagged_inputs_render_nested_payloads_without_truncating_or_reordering() {
    diagnostics(
        "Input",
        &[
            (
                "account",
                "Account",
                "account:poll:0:0",
                &format!("pollInputs {ZERO} {{ stored := none, ptsTotalLimit := some 0 }}"),
            ),
            (
                "account",
                "Account",
                "account:push:19,7,19",
                "pushed #[SyncCore.UpdateGroup.coveredReset] [19, 7, 19]",
            ),
            (
                "channels",
                "Channels",
                "channels:reset:17,5,17:1",
                "resetAsked [{ id := 17 }, { id := 5 }, { id := 17 }] true",
            ),
            (
                "chatList",
                "ChatList",
                "chatList:want:1:101:19:17",
                &format!("wanted {CHAT_HOLE}"),
            ),
            (
                "history",
                "History",
                "history:want:17:4:9:12",
                &format!("wanted (SyncCore.History.Source.view) {HISTORY_ENTRY}"),
            ),
            (
                "topicList",
                "TopicList",
                "topicList:answer:1:8,4,8:13,7",
                &format!("answered {ONE} (SyncCore.TopicList.Answer.page [8, 4, 8] [13, 7])"),
            ),
            (
                "readState",
                "ReadState",
                "readState:change:17:0:21",
                &format!("changed {READ_KEY} 21"),
            ),
            (
                "outbox",
                "Outbox",
                "outbox:add:17:4:6:1",
                &format!("added {STORY_ENTRY} true"),
            ),
            (
                "priority",
                "Priority",
                "priority:page:17,5:0:5,5",
                "firstPage [{ id := 17 }, { id := 5 }] false [{ id := 5 }, { id := 5 }]",
            ),
            (
                "refs",
                "Refs",
                "refs:want:17:9:0",
                &format!("wanted {STORY_KEY} 9 false"),
            ),
            (
                "counters",
                "Counters",
                "counters:read:17:-:44",
                &format!("readAll {COUNTER_KEY} 44"),
            ),
            (
                "refresh",
                "Refresh",
                "refresh:answer:1:0",
                &format!("answered {ONE} (some 0)"),
            ),
        ],
    );
}

#[test]
fn tagged_effects_render_nested_requests_and_event_order() {
    diagnostics(
        "Effect",
        &[
            (
                "account",
                "Account",
                "account:dispatch:0:2,5;5,2;2,5",
                &format!("dispatch {ZERO} #[[2, 5], [5, 2], [2, 5]]"),
            ),
            (
                "channels",
                "Channels",
                "channels:read:1:17",
                &format!("readState {ONE} {CHANNEL}"),
            ),
            (
                "chatList",
                "ChatList",
                "chatList:send:0:1:101:19:17",
                &format!("send {ZERO} {CHAT_HOLE}"),
            ),
            (
                "history",
                "History",
                "history:cancel:1",
                &format!("cancel {ONE}"),
            ),
            (
                "topicList",
                "TopicList",
                "topicList:confirm:1:17:4,7,4",
                &format!("confirm {ONE} {TOPIC_HOLE} [4, 7, 4]"),
            ),
            (
                "readState",
                "ReadState",
                "readState:send:1:17:0:21",
                &format!("send {ONE} {READ_KEY} (SyncCore.ReadState.Request.push 21)"),
            ),
            (
                "outbox",
                "Outbox",
                "outbox:send:0:17:4:6",
                &format!("send {ZERO} {STORY_ENTRY}"),
            ),
            (
                "priority",
                "Priority",
                "priority:release:1",
                "release (SyncCore.Priority.Class.background) true",
            ),
            (
                "refs",
                "Refs",
                "refs:send:0:17:9",
                &format!("send {ZERO} {STORY_KEY} {{ gen := 9 }}"),
            ),
            (
                "counters",
                "Counters",
                "counters:send:0:17:-:44",
                &format!("send {ZERO} (SyncCore.Counters.Request.readAll {COUNTER_KEY} 44)"),
            ),
            (
                "refresh",
                "Refresh",
                "refresh:send:0:1",
                &format!("send {ZERO} (SyncCore.Refresh.Entry.appConfiguration) true"),
            ),
        ],
    );
}

#[test]
fn structural_identity_tracks_optional_zero_order_duplicates_and_callback_fields() {
    for (kind, records) in [
        (
            "Input",
            &[
                "account:poll:0:-",
                "account:poll:0:0",
                "account:poll:1:0",
                "account:push:1,2,1",
                "account:push:1,1,2",
                "account:push:1,2",
                "readState:change:17:-:21",
                "readState:change:17:0:21",
                "readState:change:17:0:22",
                "refs:want:17:9:0",
                "refs:want:17:9:1",
                "refs:want:17:10:1",
                "refresh:answer:0:-",
                "refresh:answer:0:0",
                "refresh:answer:1:0",
            ][..],
        ),
        (
            "Effect",
            &[
                "account:dispatch:0:1,2;2,1",
                "account:dispatch:0:2,1;1,2",
                "account:dispatch:0:1,2;2,1;2,1",
                "account:dispatch:1:1,2;2,1",
                "outbox:send:0:17:4:6",
                "outbox:send:0:17:4:7",
                "outbox:send:0:17:5:6",
                "outbox:send:0:18:4:6",
                "priority:release:0",
                "priority:release:1",
                "refresh:send:1:0",
                "refresh:send:1:1",
                "refresh:send:2:1",
            ][..],
        ),
    ] {
        distinct(
            kind,
            &records
                .iter()
                .map(|row| (*row).to_owned())
                .collect::<Vec<_>>(),
        );
    }
    let aliases = [
        "sameInput|refs:want:017:09:1|refs:want:17:9:1",
        "sameEffect|account:dispatch:00:01,2;3|account:dispatch:0:1,2;03",
        "sameInput|readState:change:17:-:21|readState:change:17:00:21",
        "sameEffect|refresh:send:0:1|refresh:send:0:0",
    ];
    assert_eq!(
        common::run("SyncPayload", &aliases),
        ["true", "true", "false", "false"]
    );
}

#[test]
fn mixed_steps_keep_equal_numeric_tokens_local_and_emit_cancellation_before_replacement() {
    recorded_flow(
        &[
            "account:launch",
            "channels:open:17",
            "chatList:want:1:101:19:17",
            "priority:start",
            "chatList:want:1:102:20:17",
            "readState:change:17:0:21",
            "counters:read:17:-:44",
            "refresh:timer:0",
            "chatList:drop:1:101:19:17",
            "priority:timer:0",
            "priority:timer:0",
            "readState:drop:17:0",
        ],
        &[
            vec![wrapped(
                "account",
                "Account",
                "Effect",
                &format!("readPollInputs {ZERO}"),
            )],
            vec![wrapped(
                "channels",
                "Channels",
                "Effect",
                &format!("readState {ZERO} {CHANNEL}"),
            )],
            vec![wrapped(
                "chatList",
                "ChatList",
                "Effect",
                &format!("send {ZERO} {CHAT_HOLE}"),
            )],
            vec![
                wrapped(
                    "priority",
                    "Priority",
                    "Effect",
                    "hold (SyncCore.Priority.Class.background)",
                ),
                wrapped(
                    "priority",
                    "Priority",
                    "Effect",
                    &format!("startTimer {ZERO} 10000"),
                ),
            ],
            vec![],
            vec![wrapped(
                "readState",
                "ReadState",
                "Effect",
                &format!("send {ZERO} {READ_KEY} (SyncCore.ReadState.Request.push 21)"),
            )],
            vec![wrapped(
                "counters",
                "Counters",
                "Effect",
                &format!("send {ZERO} (SyncCore.Counters.Request.readAll {COUNTER_KEY} 44)"),
            )],
            vec![],
            vec![
                wrapped("chatList", "ChatList", "Effect", &format!("cancel {ZERO}")),
                wrapped(
                    "chatList",
                    "ChatList",
                    "Effect",
                    &format!("send {ONE} {NEXT_HOLE}"),
                ),
            ],
            vec![wrapped(
                "priority",
                "Priority",
                "Effect",
                "release (SyncCore.Priority.Class.background) true",
            )],
            vec![],
            vec![wrapped(
                "readState",
                "ReadState",
                "Effect",
                &format!("cancel {ZERO}"),
            )],
        ],
    );
}

#[test]
fn mixed_history_topic_outbox_and_reference_steps_retain_pending_payloads() {
    recorded_flow(
        &[
            "history:want:17:4:9:12",
            "topicList:want:17",
            "outbox:add:17:4:6:0",
            "refs:want:17:9:1",
            "refs:answer:1:44",
            "topicList:answer:0:29,8:4,7,4",
            "refs:answer:0:19,7,19",
            "refs:answer:0:44",
        ],
        &[
            vec![wrapped(
                "history",
                "History",
                "Effect",
                &format!("send {ZERO} {HISTORY_ENTRY} {HISTORY_BOUNDS}"),
            )],
            vec![wrapped(
                "topicList",
                "TopicList",
                "Effect",
                &format!("send {ZERO} {TOPIC_HOLE}"),
            )],
            vec![wrapped(
                "outbox",
                "Outbox",
                "Effect",
                &format!("send {ZERO} {STORY_ENTRY}"),
            )],
            vec![wrapped(
                "refs",
                "Refs",
                "Effect",
                &format!("send {ZERO} {STORY_KEY} {{ gen := 9 }}"),
            )],
            vec![],
            vec![wrapped(
                "topicList",
                "TopicList",
                "Effect",
                &format!("confirm {ONE} {TOPIC_HOLE} [4, 7, 4]"),
            )],
            vec![wrapped(
                "refs",
                "Refs",
                "Effect",
                &format!("commit {ONE} (SyncCore.Refs.Plan.resolved {STORY_KEY} 9 [19, 7, 19])"),
            )],
            vec![],
        ],
    );
}
