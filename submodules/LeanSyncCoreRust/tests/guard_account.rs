mod common;

const S0: &str = "10.5.100.3";
const S10: &str = "10.0.100.1";
const SP: &str = "10.0.105.2";
const S11: &str = "11.0.105.2";
const S20: &str = "20.0.110.2";
const S30: &str = "30.0.120.1";
const S40: &str = "40.0.120.1";
const POLLING: &str = "launch;poll:0:10.0.100.1:-";
const EMPTY: &str = "answer:1:empty:105:2:99;applied:2:-:0;ended:3:0";
const SLICE: &str = "answer:1:slice:30.0.120.1:98:11;applied:2:7:0;poll:3:30.0.120.1:-";
const FINAL: &str = "answer:4:full:40.0.120.1:97:-;applied:5:8:0";

fn array(values: &[String]) -> String {
    format!("#[{}]", values.join(", "))
}

fn state(s: &str) -> String {
    let fields: Vec<_> = s.split('.').collect();
    format!(
        "{{ pts := {}, qts := {}, date := {}, seq := {} }}",
        fields[0], fields[1], fields[2], fields[3]
    )
}

fn optional(s: &str, value: impl FnOnce(&str) -> String) -> String {
    if s == "-" {
        "none".into()
    } else {
        format!("some {}", value(s))
    }
}

fn id(n: u32) -> String {
    format!("{{ id := {n} }}")
}
fn token(n: u32) -> String {
    format!("{{ n := {n} }}")
}

fn message(n: u32) -> String {
    format!("{{ key := {{ peer := PeerId.user {}, id := {n} }}, date := 0, editDate := none, content := {n} }}", id(201))
}

fn update(s: &str) -> String {
    let parts: Vec<_> = s.split('.').collect();
    let end: u32 = parts[1].parse().unwrap();
    let span = |count: &str| format!("some {{ last := {end}, count := {count} }}");
    let (span, kind, content) = match parts.as_slice() {
        ["m", _, count] => (
            span(count),
            format!("UpdateKind.newMessage {}", message(end)),
            end,
        ),
        ["w", _] => (span("1"), "UpdateKind.webPage".into(), 1000 + end),
        ["q", _] => (span("1"), "UpdateKind.other".into(), 2000 + end),
        ["u", _] => (span("1"), "UpdateKind.other".into(), end),
        ["o", _] => ("none".into(), "UpdateKind.other".into(), 3000 + end),
        ["d", _] => ("none".into(), "UpdateKind.other".into(), 4000 + end),
        _ => panic!("unknown test update {s}"),
    };
    format!("{{ span := {span}, kind := {kind}, content := {content} }}")
}

fn updates(s: &str) -> String {
    array(
        &s.split(',')
            .filter(|&value| value != "-")
            .map(update)
            .collect::<Vec<_>>(),
    )
}

fn sequence_expected(
    records: &str,
    merges: &str,
    date: &str,
    stored: &str,
    flags: [bool; 3],
    follow: &str,
) -> String {
    let [advanced, missing, reset] = flags;
    format!(
        "{}~#[{merges}]~{}~{}~{advanced}~{missing}~{reset}~Account.FollowUp.{follow}",
        updates(records),
        optional(date, str::to_owned),
        state(stored)
    )
}

#[test]
fn sequencing_exact_guards() {
    let neg = "10.4294967295.100.4294967295";
    let none = [false, false, false];
    let advance = [true, false, false];
    let gap = [false, true, false];
    let cases = [
        (
            "order",
            S0,
            "p/m.12.1,m.11.1/50",
            sequence_expected(
                "m.11.1,m.12.1",
                "50, 50",
                "-",
                "12.5.100.3",
                advance,
                "apply",
            ),
        ),
        (
            "duplicate",
            S0,
            "p/m.11.1/50+p/m.11.1/51",
            sequence_expected("m.11.1", "50", "-", "11.5.100.3", advance, "apply"),
        ),
        (
            "prefix",
            S0,
            "p/m.11.1,m.13.1,m.14.1/50",
            sequence_expected(
                "m.11.1",
                "50",
                "-",
                "11.5.100.3",
                [true, true, false],
                "awaitGap",
            ),
        ),
        (
            "gap",
            S0,
            "p/m.12.1/50",
            sequence_expected("-", "", "-", S0, gap, "awaitGap"),
        ),
        (
            "after_gap",
            S0,
            "p/m.12.1,m.12.2/50",
            sequence_expected("-", "", "-", S0, gap, "awaitGap"),
        ),
        (
            "old_web",
            S0,
            "p/w.9/50",
            sequence_expected("w.9", "", "-", S0, none, "apply"),
        ),
        (
            "old_message",
            S0,
            "p/m.9.1/50",
            sequence_expected("-", "", "-", S0, none, "apply"),
        ),
        (
            "pts_only",
            S0,
            "pts/12/2/53",
            sequence_expected("-", "53", "-", "12.5.100.3", advance, "apply"),
        ),
        (
            "negative_seq",
            neg,
            "s/o.1/1/1/100/55",
            sequence_expected("-", "", "-", neg, gap, "awaitGap"),
        ),
        (
            "negative_qts",
            neg,
            "q/q.1/54",
            sequence_expected("-", "", "-", neg, gap, "awaitGap"),
        ),
        (
            "negative_with_pts",
            neg,
            "p/m.11.1/50",
            sequence_expected(
                "m.11.1",
                "50",
                "-",
                "11.4294967295.100.4294967295",
                advance,
                "apply",
            ),
        ),
        (
            "qts",
            S0,
            "q/q.6/54",
            sequence_expected("q.6", "54", "-", "10.6.100.3", advance, "apply"),
        ),
        (
            "qts_gap",
            S0,
            "q/q.7/54",
            sequence_expected("-", "", "-", S0, gap, "awaitGap"),
        ),
        (
            "container",
            S0,
            "s/o.1,o.2/4/1/120/50",
            sequence_expected("o.1,o.2", "50", "-", "10.5.120.4", advance, "apply"),
        ),
        (
            "combined",
            S0,
            "s/o.1/5/2/777/50",
            sequence_expected("o.1", "50", "-", "10.5.777.5", advance, "apply"),
        ),
        (
            "seq_overlap",
            S0,
            "s/o.1/5/3/777/50",
            sequence_expected("-", "", "-", S0, gap, "awaitGap"),
        ),
        (
            "seq_underflow",
            S0,
            "s/o.1/5/6/777/50",
            sequence_expected("-", "", "-", S0, gap, "awaitGap"),
        ),
        (
            "old_container",
            S0,
            "s/o.1/3/1/777/50",
            sequence_expected("-", "", "-", S0, none, "apply"),
        ),
        (
            "dates",
            S0,
            "d/d.50/130/51+d/d.40/125/52",
            sequence_expected("d.40,d.50", "52, 51", "125", S0, none, "apply"),
        ),
        (
            "in_order",
            S0,
            "p/m.11.1/50",
            sequence_expected("m.11.1", "50", "-", "11.5.100.3", advance, "apply"),
        ),
        (
            "mixed",
            S0,
            "d/d.1/60/55+s/o.1/4/1/70/56+q/q.6/57+p/m.11.1/58",
            sequence_expected(
                "m.11.1,q.6,o.1,d.1",
                "58, 57, 56, 55",
                "60",
                "11.6.70.4",
                advance,
                "apply",
            ),
        ),
        (
            "equal_message_first",
            S0,
            "p/m.11.1,w.11/50",
            sequence_expected("m.11.1,w.11", "50", "-", "11.5.100.3", advance, "apply"),
        ),
        (
            "equal_web_first",
            S0,
            "p/w.11,m.11.1/50",
            sequence_expected("w.11", "50", "-", "11.5.100.3", advance, "apply"),
        ),
        (
            "reset",
            S0,
            "reset",
            sequence_expected("-", "", "-", S0, [false, false, true], "poll"),
        ),
        (
            "reset_with_gap",
            S0,
            "reset+p/m.12.1/50",
            sequence_expected("-", "", "-", S0, [false, true, true], "poll"),
        ),
        (
            "covered",
            S0,
            "covered",
            sequence_expected("-", "", "-", S0, none, "apply"),
        ),
        (
            "covered_with_gap",
            S0,
            "covered+p/m.12.1/50",
            sequence_expected("-", "", "-", S0, gap, "awaitGap"),
        ),
    ];
    let args: Vec<_> = cases
        .iter()
        .map(|(_, stored, groups, _)| format!("sequence;{stored};{groups}"))
        .collect();
    let inputs: Vec<_> = args.iter().map(String::as_str).collect();
    let actual = common::run("Guardaccount", &inputs);
    for ((name, _, _, expected), value) in cases.iter().zip(actual.iter()) {
        assert_eq!(value, expected, "{name}");
    }
    assert_eq!(
        actual[26], actual[3],
        "covered reset leaves the complete sequencing result unchanged"
    );
    assert_ne!(
        actual[24], actual[26],
        "an uncovered reset changes the follow-up for the same gap"
    );
}

struct Case {
    line: u32,
    prefix: String,
    steps: String,
    effects: Option<Vec<String>>,
    last_effect: Option<String>,
    fields: Vec<(usize, String)>,
    unchanged: bool,
    skip: usize,
}

impl Case {
    fn new(line: u32, prefix: &str, steps: &str) -> Self {
        Self {
            line,
            prefix: prefix.into(),
            steps: steps.into(),
            effects: None,
            last_effect: None,
            fields: Vec::new(),
            unchanged: false,
            skip: 0,
        }
    }

    fn effects(mut self, expected: &[String]) -> Self {
        self.effects = Some(expected.to_vec());
        self
    }

    fn last(mut self, expected: String) -> Self {
        self.last_effect = Some(expected);
        self
    }

    fn field(mut self, index: usize, expected: impl Into<String>) -> Self {
        self.fields.push((index, expected.into()));
        self
    }

    fn unchanged(mut self) -> Self {
        self.unchanged = true;
        self
    }

    fn skip(mut self, count: usize) -> Self {
        self.skip = count;
        self
    }
}

fn check(mode: &str, cases: &[Case]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|c| {
            if c.prefix.is_empty() {
                format!("{mode};{}", c.steps)
            } else {
                format!("{mode};{};{}", c.prefix, c.steps)
            }
        })
        .collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    for ((case, arg), result) in cases
        .iter()
        .zip(args.iter())
        .zip(common::run("Guardaccount", &args))
    {
        let frames: Vec<Vec<_>> = result
            .split('\t')
            .map(|frame| frame.split('~').collect())
            .collect();
        let start = if case.prefix.is_empty() {
            0
        } else {
            case.prefix.split(';').count()
        };
        assert_eq!(
            frames.len(),
            start + case.steps.split(';').count() + 1,
            "{arg}"
        );
        let effects: Vec<_> = frames[start + 1..]
            .iter()
            .flat_map(|f| &f[5..])
            .copied()
            .collect();
        let context = format!("guard {}, {arg}", case.line);
        mapped_case(case.line);
        assert!(
            case.effects.is_some()
                || case.last_effect.is_some()
                || !case.fields.is_empty()
                || case.unchanged
        );
        if let Some(expected) = &case.effects {
            assert_eq!(&effects[case.skip..], expected, "{context}");
        }
        if let Some(expected) = &case.last_effect {
            assert_eq!(
                effects.last().copied(),
                Some(expected.as_str()),
                "{context}"
            );
        }
        let end = frames.last().unwrap();
        for (field, expected) in &case.fields {
            assert_eq!(end[*field], expected, "{context}");
        }
        if case.unchanged {
            assert_eq!(end[0], frames[start][0], "{context}");
        }
    }
}

fn effect(domain: &str, kind: &str, payload: impl std::fmt::Display) -> String {
    format!("{domain}.Effect.{kind} {payload}")
}

fn c_effect(kind: &str, payload: impl std::fmt::Display) -> String {
    effect("Channels", kind, payload)
}
fn a_effect(kind: &str, payload: impl std::fmt::Display) -> String {
    effect("Account", kind, payload)
}

fn c_read(t: u32, peer: u32) -> String {
    c_effect("readState", format_args!("{} {}", token(t), id(peer)))
}

fn c_send(t: u32, peer: u32, pts: Option<u32>) -> String {
    let peer = id(peer);
    let request = match pts {
        Some(pts) => format!("difference {peer} {pts} 100"),
        None => format!("dialog {peer}"),
    };
    c_effect(
        "send",
        format_args!("{} (Channels.Request.{request})", token(t)),
    )
}

fn timer(domain: &str, n: u32, millis: u32) -> String {
    effect(domain, "startTimer", format_args!("{} {millis}", token(n)))
}

fn position(s: &str) -> String {
    let (pts, invalidated) = s.split_once('.').unwrap_or((s, "-"));
    format!(
        "{{ pts := {pts}, invalidated := {} }}",
        optional(invalidated, str::to_owned)
    )
}

fn c_plan(
    t: u32,
    origin: &str,
    peer: u32,
    states: (&str, &str),
    source: u32,
    records: &str,
    hole: &str,
) -> String {
    let (basis, result) = states;
    c_effect("commit", format_args!(
        "{} {{ origin := Channels.PlanOrigin.{origin}, channel := {}, guard := {}, sources := #[{source}], messages := #[], updates := {}, hole := {hole}, state := {} }}",
        token(t), id(peer), optional(basis, position), updates(records), position(result),
    ))
}

fn a_plan(
    t: u32,
    origin: &str,
    basis: &str,
    result: &str,
    sources: &str,
    merges: &str,
    messages: &[u32],
    records: &str,
) -> String {
    let guard = if basis == "-" {
        "StateGuard.unguarded".to_owned()
    } else {
        format!("StateGuard.state {}", state(basis))
    };
    a_effect("commit", format_args!(
        "{} {{ origin := Account.PlanOrigin.{origin}, guard := {guard}, sources := #[{sources}], merges := #[{merges}], messages := {}, updates := {}, updatesDate := none, state := {} }}",
        token(t), array(&messages.iter().copied().map(message).collect::<Vec<_>>()), updates(records), optional(result, state),
    ))
}

fn a_diff(t: u32, basis: &str, result: &str, source: &str, messages: &[u32]) -> String {
    a_plan(t, "difference", basis, result, source, "", messages, "-")
}

fn a_read(t: u32) -> String {
    a_effect("readPollInputs", token(t))
}

fn a_send(t: u32, stored: &str, limit: &str) -> String {
    let limit = if limit == "-" {
        "none".into()
    } else {
        format!("(some {limit})")
    };
    a_effect(
        "send",
        format_args!(
            "{} (Account.Request.getDifference {} {limit})",
            token(t),
            state(stored)
        ),
    )
}

fn a_status(status: &str) -> String {
    a_effect("status", format_args!("(SyncStatus.{status})"))
}

fn a_events(kind: &str, t: u32, events: &str) -> String {
    a_effect(kind, format_args!("{} #[{events}]", token(t)))
}

fn join(a: &str, b: &str) -> String {
    format!("{a};{b}")
}

fn push_plan(n: u32, peer: u32, basis: &str, result: &str, records: &str) -> String {
    c_plan(n, "push", peer, (basis, result), 60, records, "none")
}

fn diff_plan(n: u32, result: &str) -> String {
    c_plan(n, "difference", 300, ("50", result), 90, "-", "none")
}

fn reset_plan(n: u32, peer: u32, basis: &str, result: &str, source: u32) -> String {
    c_plan(n, "reset", peer, (basis, result), source, "-", "some none")
}

#[test]
fn channels_exact_guards() {
    let in_order = "push:300:50:1:u.51:60";
    let gap = "push:300:50:1:u.52:60";
    let gap_read = join(gap, "read:0:50");
    let answer = "answer:1:300:50:diff:52:1:-:90";
    let gap_answer = join(&gap_read, answer);
    let prefix_push = "push:300:50:1:u.53,u.51:60";
    let unreachable = "push:300:50:0:u.51,u.53:60";
    let reset = "reset:300:1";
    let reset_read = join(reset, "read:0:40.35");
    let dialog = "answer:1:300:-:dialog:70:91";
    let reset_answer = join(&reset_read, dialog);
    let two = "reset:300,301:1";
    let two_half = "read:0:-;answer:2:300:-:dialog:70:91;applied:3";
    let reset_fail = "answer:1:300:-:fail:transient";
    let no_dialog_pts = "answer:1:300:50:long:-:-:93";
    let partial = "answer:1:300:50:diff:60:0:-:90";
    let failed = "answer:1:300:50:fail:transient";
    let private = "answer:1:300:50:unavailable";
    let excluded = join(&gap_read, private);
    let held = "push:300:50:1:u.53:60;answer:1:300:50:diff:52:1:-:90";
    let settled = "Channels.Effect.resetsSettled".to_owned();
    check(
        "channel;main;-;300",
        &[
            Case::new(28, "", in_order).effects(&[push_plan(0, 300, "50", "51", "u.51")]),
            Case::new(30, in_order, "applied:0").effects(&[]),
            Case::new(31, in_order, "applied:0").field(1, optional("51", position)),
            Case::new(34, "", "push:300:50:1:u.50:60").effects(&[]),
            Case::new(39, "", gap).effects(&[c_read(0, 300)]),
            Case::new(41, gap, "read:0:50").effects(&[c_send(1, 300, Some(50))]),
            Case::new(43, &gap_read, answer).effects(&[diff_plan(2, "52")]),
            Case::new(44, &gap_answer, "applied:2").effects(&[]),
            Case::new(46, gap, "read:0:48").effects(&[c_send(1, 300, Some(48))]),
            Case::new(50, "", prefix_push).effects(&[push_plan(0, 300, "50", "51", "u.51")]),
            Case::new(51, prefix_push, "applied:0;read:1:51")
                .effects(&[c_read(1, 300), c_send(2, 300, Some(51))]),
            Case::new(55, "", "push:300:50:0:u.52:60").effects(&[]),
            Case::new(57, "", unreachable).effects(&[push_plan(0, 300, "50", "51", "u.51")]),
            Case::new(58, unreachable, "applied:0").effects(&[]),
            Case::new(62, "", "push:300:-:1:u.51:60;read:0:-")
                .effects(&[c_read(0, 300), c_send(1, 300, Some(1))]),
            Case::new(66, "", "hint:300:50:50:60").effects(&[]),
            Case::new(67, "", "hint:300:50:60:60").effects(&[c_read(0, 300)]),
            Case::new(68, "", "hint:300:50:-:60").effects(&[c_read(0, 300)]),
            Case::new(75, "", reset).effects(&[c_read(0, 300)]),
            Case::new(77, reset, "read:0:40.35").effects(&[c_send(1, 300, None)]),
            Case::new(79, &reset_read, dialog).effects(&[reset_plan(2, 300, "40.35", "70.70", 91)]),
            Case::new(82, &reset_answer, "applied:2").effects(&[settled.clone()]),
            Case::new(83, &reset_answer, "applied:2").field(2, "[]"),
            Case::new(86, "", "reset:-:1").effects(&[settled.clone()]),
            Case::new(88, "", two).effects(&[c_read(0, 300), c_read(1, 301)]),
            Case::new(90, two, two_half)
                .effects(&[c_send(2, 300, None), reset_plan(3, 300, "-", "70.70", 91)]),
            Case::new(
                91,
                &join(two, two_half),
                "read:1:-;answer:4:301:-:dialog:80:92;applied:5",
            )
            .effects(&[
                c_send(4, 301, None),
                reset_plan(5, 301, "-", "80.80", 92),
                settled.clone(),
            ]),
            Case::new(
                94,
                "",
                "reset:300:0;read:0:-;answer:1:300:-:dialog:70:91;applied:2",
            )
            .effects(&[
                c_read(0, 300),
                c_send(1, 300, None),
                reset_plan(2, 300, "-", "70.70", 91),
            ]),
            Case::new(100, &reset_read, reset_fail).effects(&[timer("Channels", 2, 200)]),
            Case::new(101, &join(&reset_read, reset_fail), "timer:2")
                .effects(&[c_send(3, 300, None)]),
            Case::new(103, &reset_answer, "rejected:2:45").effects(&[c_read(3, 300)]),
            Case::new(106, &gap_read, "answer:1:300:50:long:80:12:93").effects(&[c_plan(
                2,
                "tooLong",
                300,
                ("50", "80.80"),
                93,
                "-",
                "some (some 12)",
            )]),
            Case::new(110, &gap_read, no_dialog_pts).effects(&[timer("Channels", 2, 200)]),
            Case::new(111, &join(&gap_read, no_dialog_pts), "timer:2").effects(&[c_send(
                3,
                300,
                Some(50),
            )]),
            Case::new(115, &gap_read, partial).effects(&[diff_plan(2, "60")]),
            Case::new(116, &join(&gap_read, partial), "applied:2;read:3:60")
                .effects(&[c_read(3, 300), c_send(4, 300, Some(60))]),
            Case::new(119, &gap_read, "answer:1:300:50:diff:50:1:-:90").effects(&[]),
            Case::new(120, &gap_read, "answer:1:300:50:diff:45:1:-:90").effects(&[]),
            Case::new(124, &gap_read, failed).effects(&[timer("Channels", 2, 200)]),
            Case::new(
                126,
                &join(&gap_read, failed),
                "timer:2;answer:3:300:50:fail:flood:3",
            )
            .effects(&[c_send(3, 300, Some(50)), timer("Channels", 4, 400)]),
            Case::new(129, &join(&gap_read, failed), "push:301:10:1:u.11:60")
                .effects(&[push_plan(3, 301, "10", "11", "u.11")]),
            Case::new(135, &gap_read, private).effects(&[]),
            Case::new(136, &gap_read, private).field(3, "true"),
            Case::new(138, &excluded, gap).effects(&[c_read(2, 300)]),
            Case::new(140, &excluded, &join("sight:300", gap)).effects(&[c_read(2, 300)]),
            Case::new(141, &excluded, "sight:300").effects(&[c_read(2, 300)]),
            Case::new(143, &reset_read, "answer:1:300:-:unavailable").effects(&[settled.clone()]),
            Case::new(145, &reset_read, "answer:1:300:-:dialog:-:91").effects(&[settled.clone()]),
            Case::new(147, &excluded, reset).effects(&[settled.clone()]),
            Case::new(180, &gap_read, held).effects(&[diff_plan(2, "52")]),
            Case::new(181, &join(&gap_read, held), "applied:2")
                .effects(&[push_plan(3, 300, "52", "53", "u.53")]),
            Case::new(185, &gap_answer, "rejected:2:55;read:3:55")
                .effects(&[c_read(3, 300), c_send(4, 300, Some(55))]),
            Case::new(193, &gap_read, "store:300:45").effects(&[]),
            Case::new(
                194,
                &join(&gap_read, "store:300:45"),
                "answer:1:300:50:diff:50:1:-:90",
            )
            .effects(&[c_read(2, 300)]),
            Case::new(197, &gap_read, "answer:1:300:49:diff:52:1:-:90").unchanged(),
            Case::new(198, &gap_read, "answer:7:300:50:diff:52:1:-:90").unchanged(),
            Case::new(199, &gap_read, "applied:1").unchanged(),
            Case::new(200, gap, "read:5:-").unchanged(),
            Case::new(162, &excluded, "open:300").effects(&[c_read(2, 300)]),
        ],
    );
    check(
        "channel;ext;-;300",
        &[Case::new(203, "", "watch:300").effects(&[])],
    );
    let simple = common::run(
        "Guardaccount",
        &[
            "channelDelay;40",
            "channelDelay;24",
            "syncChannel;push:300:50:1:u.52:60",
            "syncAccount;launch",
        ],
    );
    assert_eq!(
        simple,
        [
            String::from("5000"),
            String::from("4800"),
            format!("#[Sync.Effect.channels ({})]", c_read(0, 300)),
            format!("#[Sync.Effect.account ({})]", a_read(0))
        ]
    );
}

#[test]
fn channel_view_exact_guards() {
    let watch = "watch:300";
    let view = "watch:300;timer:0;read:1:50";
    let fail = "answer:2:300:50:fail:transient";
    check(
        "channel;main;50;300",
        &[
            Case::new(152, "", watch).effects(&[timer("Channels", 0, 1000)]),
            Case::new(154, watch, "timer:0;read:1:50")
                .effects(&[c_read(1, 300), c_send(2, 300, Some(50))]),
            Case::new(155, view, "answer:2:300:50:diff:50:1:10:90")
                .effects(&[timer("Channels", 3, 10000)]),
            Case::new(157, view, "answer:2:300:50:diff:51:1:-:90;applied:3")
                .effects(&[diff_plan(3, "51"), timer("Channels", 4, 30000)]),
            Case::new(159, &join(watch, "unwatch:300"), "timer:0").effects(&[]),
            Case::new(161, "", "open:300").effects(&[c_read(0, 300)]),
            Case::new(164, watch, watch).effects(&[]),
            Case::new(167, view, fail)
                .effects(&[timer("Channels", 3, 200)])
                .field(4, "false"),
            Case::new(169, view, &join("unwatch:300", fail)).effects(&[]),
            Case::new(170, view, &join("unwatch:300", fail)).field(4, "true"),
            Case::new(172, view, &join(fail, "unwatch:300;timer:3"))
                .effects(&[timer("Channels", 3, 200)]),
            Case::new(173, view, &join(fail, "unwatch:300;timer:3")).field(4, "true"),
            Case::new(176, view, &join("open:300;unwatch:300", fail)).effects(&[c_read(3, 300)]),
            Case::new(190, "", "store:300:40").effects(&[c_read(0, 300)]),
            Case::new(191, "", "store:300:50").effects(&[]),
        ],
    );
}

fn pts_group(records: &str, peers: u32) -> String {
    format!("UpdateGroup.withPts {} {peers}", updates(records))
}

fn a_wait(t: u32, count: u32) -> String {
    a_effect("waitBeforeReset", format_args!("{} {count}", token(t)))
}

#[test]
fn account_poll_and_reset_guards() {
    let limited_step = "poll:0:10.0.100.1:10000";
    let limited = join("launch", limited_step);
    let empty_answer = "answer:1:empty:105:2:99";
    let after_empty = join(POLLING, empty_answer);
    let empty_committed = join(&after_empty, "applied:2:-:0");
    let slice1 = "answer:1:slice:30.0.120.1:98:11";
    let slice_done = join(POLLING, &join(slice1, "applied:2:7:0"));
    let slice2 = join(POLLING, SLICE);
    let final_done = join(&slice2, FINAL);
    let taken_step = "ended:6:1";
    let taken = join(&final_done, taken_step);
    let taken_dispatched = join(&taken, "dispatched:7:-");
    let pushed_41 = "push:p/m.41.1/50:60";
    let ending_push = join(&final_done, pushed_41);
    let early = join(&ending_push, "settled:9");
    let too_long = "answer:1:long:500";
    let resetting = join(POLLING, &join(too_long, "timer:2"));
    let s500 = "500.0.100.1";
    let reset_done = join(&resetting, "resetDone:3:500.0.100.1");
    let second_too_long = "poll:4:500.0.100.1:-;answer:5:long:900";
    let second = join(&reset_done, second_too_long);
    let counted_steps = "timer:6;resetDone:7:900.0.100.1;poll:8:900.0.100.1:-;answer:9:full:900.0.100.1:96:-;applied:10:-:0;ended:11:0";
    let counted = join(&second, counted_steps);
    let push_reset = "push:p/m.501.1/50:60";
    check("account;direct", &[
        Case::new(44, "", "launch").effects(&[a_read(0)]),
        Case::new(46, "launch", "poll:0:10.0.100.1:-").effects(&[a_send(1,S10,"-")]),
        Case::new(50, "launch", limited_step).effects(&[a_send(1,S10,"10000")]),
        Case::new(51, &limited, "answer:1:fail:definite:500:X;timer:2").effects(&[timer("Account",2,200),a_send(3,S10,"10000")]),
        Case::new(56, POLLING, empty_answer).effects(&[a_diff(2,S10,SP,"99",&[])]),
        Case::new(58, &after_empty, "applied:2:-:0").effects(&[a_events("endChain",3,"")]),
        Case::new(60, &empty_committed, "ended:3:0").effects(&[a_status("idle")]),
        Case::new(61, &empty_committed, "ended:3:0").field(1,optional(SP,state)).field(2,"[]").field(3,"SyncStatus.idle"),
        Case::new(65, POLLING, slice1).effects(&[a_diff(2,S10,S30,"98",&[11])]),
        Case::new(67, &join(POLLING,slice1), "applied:2:7:0").effects(&[a_read(3)]),
        Case::new(69, &slice_done, "poll:3:30.0.120.1:-").effects(&[a_send(4,S30,"-")]),
        Case::new(71, &slice2, "answer:4:full:40.0.120.1:97:-").effects(&[a_diff(5,S30,S40,"97",&[])]),
        Case::new(73, &join(&slice2,"answer:4:full:40.0.120.1:97:-"), "applied:5:8:0").effects(&[a_events("endChain",6,"7, 8")]),
        Case::new(77, &final_done, "ended:6:0").effects(&[a_status("idle"),a_events("dispatch",7,"7, 8")]),
        Case::new(79, &join(&final_done,"ended:6:0"), "dispatched:7:-").effects(&[]).field(2,"[]"),
        Case::new(84, &final_done, taken_step).effects(&[a_events("dispatch",7,"7, 8")]).field(3,"SyncStatus.catchingUp"),
        Case::new(85, &final_done, taken_step).field(2,"[Account.Op.dispatchEvents #[7, 8]]"),
        Case::new(87, &taken, "dispatched:7:-").effects(&[]).field(2,"[]").field(3,"SyncStatus.catchingUp"),
        Case::new(88, &taken_dispatched, "settled:9").effects(&[a_status("idle"),a_events("dispatch",8,"9")]),
        Case::new(91, &taken, "settled:9").effects(&[a_status("idle")]),
        Case::new(92, &taken, "settled:9").field(2,"[Account.Op.dispatchEvents #[7, 8], Account.Op.dispatchEvents #[9]]"),
        Case::new(94, &taken_dispatched, pushed_41).effects(&[timer("Account",8,0)]).field(3,"SyncStatus.catchingUp"),
        Case::new(99, &final_done, pushed_41).effects(&[]),
        Case::new(101, &ending_push, "settled:9").effects(&[]),
        Case::new(103, &early, taken_step).effects(&[a_status("idle"),a_events("dispatch",7,"7, 8, 9")]),
        Case::new(104, &early, taken_step).field(2,format!("[Account.Op.dispatchEvents #[7, 8, 9], Account.Op.batchUpdates #[{}] #[60]]",pts_group("m.41.1",50))),
        Case::new(109, POLLING, too_long).effects(&[a_wait(2,1)]),
        Case::new(111, &join(POLLING,too_long), "timer:2").effects(&[a_effect("resetAccount",format_args!("{} 500",token(3)))]),
        Case::new(113, &resetting, "resetDone:3:500.0.100.1").effects(&[a_read(4)]).field(1,optional(s500,state)),
        Case::new(114, &reset_done, "poll:4:500.0.100.1:-").effects(&[a_send(5,s500,"-")]),
        Case::new(120, &reset_done, second_too_long).effects(&[a_send(5,s500,"-"),a_wait(6,2)]),
        Case::new(124, &second, counted_steps).field(3,"SyncStatus.idle").field(4,"0"),
        Case::new(127, &counted, "launch;poll:12:900.0.100.1:-;answer:13:long:950").last(a_wait(14,1)),
        Case::new(134, &slice_done, "poll:3:30.0.120.1:-;answer:4:long:500;timer:5;resetDone:6:500.0.100.1;poll:7:500.0.100.1:-;answer:8:full:501.0.100.1:95:-;applied:9:8:0").last(a_events("endChain",10,"7, 8")),
        Case::new(138, &resetting, push_reset).effects(&[]),
        Case::new(142, &join(&resetting,push_reset), "resetDone:3:500.0.100.1;poll:4:500.0.100.1:-;answer:5:empty:106:3:94;applied:6:-:0;ended:7:0").effects(&[a_read(4),a_send(5,s500,"-"),a_diff(6,s500,"500.0.106.3","94",&[]),a_events("endChain",7,""),a_status("idle"),timer("Account",8,0)]),
    ]);
}

fn a_batch(
    t: u32,
    basis: &str,
    result: &str,
    sources: &str,
    merges: &str,
    records: &str,
) -> String {
    a_plan(t, "batch", basis, result, sources, merges, &[], records)
}

fn catch_up(t: u32) -> [String; 2] {
    [a_status("catchingUp"), a_read(t)]
}

#[test]
fn account_batch_and_restart_guards() {
    let idle = join(POLLING, EMPTY);
    let push = "push:p/m.11.1/50:60";
    let batch = join(&idle, &join(push, "timer:4"));
    let hole_step = "push:p/m.11.1,m.13.1/50:60;timer:4";
    let hole = join(&idle, hole_step);
    let hole_wait = join(&hole, "applied:5:-:0");
    let with_reset = join(&idle, "push:reset+p/m.11.1/50:60;timer:4");
    let covered = join(POLLING, &join("push:covered:60", &join(EMPTY, "timer:4")));
    let uncovered = join(POLLING, &join("push:reset:60", &join(EMPTY, "timer:4")));
    let force = "applied:5:9:1";
    let forced = join(&batch, force);
    let forced_chain = "poll:6:11.0.105.2:-;answer:7:empty:107:3:93;applied:8:8:0;ended:9:0";
    let slice2 = join(POLLING, SLICE);
    let restart_steps = "answer:4:full:40.0.120.1:92:-;rejected:5:20.0.110.2";
    let restarted = join(&slice2, restart_steps);
    let restarted_end = "poll:6:20.0.110.2:-;answer:7:empty:111:3:91;applied:8:8:0;ended:9:0";
    let duplicated = "answer:1:fail:definite:406:AUTH_KEY_DUPLICATED";
    check(
        "account;direct",
        &[
            Case::new(148, &idle, push).effects(&[timer("Account", 4, 0)]),
            Case::new(150, &join(&idle, push), "timer:4")
                .effects(&[a_batch(5, SP, S11, "60", "50", "m.11.1")]),
            Case::new(152, &batch, "applied:5:9:0")
                .effects(&[a_events("dispatch", 6, "9")])
                .field(1, optional(S11, state)),
            Case::new(153, &join(&batch, "applied:5:9:0"), "dispatched:6:-").effects(&[]),
            Case::new(
                157,
                &idle,
                "push:p/m.11.1/50:60;push:p/m.12.1/51:61;timer:4",
            )
            .last(a_batch(
                5,
                SP,
                "12.0.105.2",
                "60, 61",
                "50, 51",
                "m.11.1,m.12.1",
            )),
            Case::new(161, &idle, hole_step).last(a_batch(5, SP, S11, "60", "50", "m.11.1")),
            Case::new(163, &hole, "applied:5:-:0").effects(&[timer("Account", 6, 2000)]),
            Case::new(164, &hole_wait, "timer:6").effects(&catch_up(7)),
            Case::new(168, &hole_wait, "push:p/m.12.1/51:61")
                .effects(&[])
                .unchanged(),
            Case::new(173, &with_reset, "applied:5:9:0").effects(&catch_up(6)),
            Case::new(174, &with_reset, "applied:5:9:0").field(
                2,
                "[Account.Op.fetchDifference #[], Account.Op.dispatchEvents #[9]]",
            ),
            Case::new(182, &covered, "applied:5:-:0").effects(&[]),
            Case::new(183, &covered, "applied:5:-:0").field(2, "[]"),
            Case::new(184, &uncovered, "applied:5:-:0").effects(&catch_up(6)),
            Case::new(188, &batch, force).effects(&catch_up(6)),
            Case::new(192, &forced, forced_chain)
                .effects(&[a_status("idle"), a_events("dispatch", 10, "9")])
                .skip(3),
            Case::new(193, &join(&forced, forced_chain), "dispatched:10:-")
                .effects(&[a_events("dispatch", 11, "8")]),
            Case::new(197, &batch, "discarded:5")
                .effects(&catch_up(6))
                .field(1, optional(SP, state)),
            Case::new(201, &batch, "rejected:5:20.0.110.2")
                .effects(&catch_up(6))
                .field(1, optional(S20, state)),
            Case::new(205, &idle, "store:20.0.110.2")
                .effects(&[])
                .field(1, optional(S20, state)),
            Case::new(
                206,
                &join(&idle, "store:20.0.110.2"),
                "push:p/m.21.1/50:60;timer:4",
            )
            .last(a_batch(5, S20, "21.0.110.2", "60", "50", "m.21.1")),
            Case::new(
                211,
                POLLING,
                "answer:1:full:40.0.120.1:92:-;rejected:2:20.0.110.2",
            )
            .last(a_read(3))
            .field(1, optional(S20, state)),
            Case::new(215, &slice2, restart_steps)
                .effects(&[a_diff(5, S30, S40, "92", &[]), a_read(6)]),
            Case::new(216, &slice2, restart_steps).field(
                2,
                "[Account.Op.fetchDifference #[], Account.Op.dispatchEvents #[7]]",
            ),
            Case::new(220, &restarted, restarted_end)
                .effects(&[a_status("idle"), a_events("dispatch", 10, "7")])
                .skip(3),
            Case::new(221, &join(&restarted, restarted_end), "dispatched:10:-")
                .effects(&[a_events("dispatch", 11, "8")]),
            Case::new(225, POLLING, duplicated).effects(&[a_events("endChain", 2, "")]),
            Case::new(227, &join(POLLING, duplicated), "ended:2:0")
                .effects(&[a_status("idle")])
                .field(2, "[]"),
        ],
    );
}

fn first_send(t: u32) -> String {
    a_effect(
        "send",
        format_args!("{} (Account.Request.firstPage 50 32)", token(t)),
    )
}

fn first_commit(t: u32, batch: u32) -> String {
    a_effect(
        "firstLaunchCommit",
        format_args!("{} {} {}", token(t), token(batch), state(S10)),
    )
}

#[test]
fn account_first_launch_guards() {
    let bare = "launch;poll:0:-:-";
    let first = "answer:1:first:10.0.100.1";
    let got = join(bare, first);
    let not_written = join(&got, "resetDone:2:-");
    let fail = "answer:1:fail:transient";
    let push = "push:p/m.11.1/50:60";
    let idle = join(POLLING, EMPTY);
    let batch = join(&idle, &join(push, "timer:4"));
    let midpoll = "answer:1:slice:30.0.120.1:98:-;applied:2:-:0;poll:3:30.0.120.1:-;answer:4:full:40.0.120.1:97:-;applied:5:-:0;ended:6:0";
    check(
        "account;direct",
        &[
            Case::new(254, "launch", "poll:0:-:-").effects(&[first_send(1)]),
            Case::new(257, bare, first).effects(&[first_commit(2, 1)]),
            Case::new(259, &got, "resetDone:2:10.0.100.1")
                .effects(&[a_read(3)])
                .field(1, optional(S10, state)),
            Case::new(263, &got, "resetDone:2:-").effects(&[timer("Account", 3, 200)]),
            Case::new(264, &not_written, "timer:3").effects(&[first_send(4)]),
            Case::new(
                265,
                &not_written,
                "timer:3;answer:4:first:10.0.100.1;resetDone:5:-",
            )
            .effects(&[first_send(4), first_commit(5, 4), timer("Account", 6, 400)]),
            Case::new(269, bare, fail).effects(&[timer("Account", 2, 200)]),
            Case::new(270, &join(bare, fail), "timer:2;answer:3:fail:transient")
                .effects(&[first_send(3), timer("Account", 4, 400)]),
            Case::new(274, &got, push).effects(&[]),
            Case::new(275, &join(&got, push), "resetDone:2:10.0.100.1").effects(&[a_read(3)]),
            Case::new(279, &batch, "launch").effects(&[]),
            Case::new(280, &join(&batch, "launch"), "applied:5:-:0").effects(&catch_up(6)),
            Case::new(287, POLLING, &join("push:p/m.31.1/50:60", midpoll))
                .effects(&[a_status("idle"), timer("Account", 7, 0)])
                .skip(5),
            Case::new(
                288,
                &join(POLLING, &join("push:p/m.31.1/50:60", midpoll)),
                "timer:7",
            )
            .effects(&[a_batch(8, "-", "-", "60", "", "-")]),
            Case::new(
                291,
                &join(POLLING, &join("push:p/w.31/50:60", midpoll)),
                "timer:7",
            )
            .effects(&[a_batch(8, "-", "-", "60", "", "w.31")]),
        ],
    );
    assert_eq!(
        common::run("Guardaccount", &["launchBatch"]),
        ["Account.Request.firstPage 50 32"]
    );
}

fn barrier(subscribers: &str, incoming: &str) -> String {
    a_effect(
        "barrierPassed",
        format_args!("#[{subscribers}] #[{incoming}]"),
    )
}

#[test]
fn account_queue_guards() {
    let idle = join(POLLING, EMPTY);
    let batch = join(&idle, "push:p/m.11.1/50:60;timer:4");
    let collect = "barrier:1;applied:5:9:0";
    let collecting = join(&batch, collect);
    let collected = join(&collecting, "dispatched:6:5");
    let postpone = "push:p/m.12.1/51:61;probed:7";
    let with_barrier = join(&batch, "barrier:1");
    let force = "applied:5:9:1";
    let barrier_forced = join(&with_barrier, force);
    let chain = "poll:6:11.0.105.2:-;answer:7:empty:107:3:93;applied:8:8:0;ended:9:0";
    let legacy = join(
        &idle,
        "push:p/m.11.1,m.13.1/50:60;timer:4;applied:5:-:0;custom:7;prebuilt:40;seedDispatch:3",
    );
    let replace = "barrier:1;timer:6";
    let prebuilt = join(&idle, "prebuilt:40");
    let mut cases = vec![
        Case::new(295, POLLING, "custom:7").effects(&[]),
        Case::new(298, &join(POLLING,"custom:7"), EMPTY).effects(&[a_status("idle"),a_effect("runCustom",format_args!("{} 7",token(4)))]).skip(2),
        Case::new(300, &join(&join(POLLING,"custom:7"),EMPTY), "customDone:4").effects(&[]).field(2,"[]"),
        Case::new(304, &idle, "barrier:1").effects(&[a_effect("probe",token(4))]),
        Case::new(305, &join(&idle,"barrier:1"), "probed:4").effects(&[barrier("1","")]),
        Case::new(309, &batch, collect).effects(&[a_events("dispatch",6,"9")]),
        Case::new(311, &collecting, "dispatched:6:5").effects(&[a_effect("probe",token(7))]),
        Case::new(312, &collected, "barrier:2;remove:1;probed:7").effects(&[barrier("2","5")]),
        Case::new(315, &collected, postpone).effects(&[timer("Account",8,0)]),
        Case::new(316, &collected, postpone).field(2,format!("[Account.Op.batchUpdates #[{}] #[61], Account.Op.stateBarrier [1] #[5]]",pts_group("m.12.1",51))),
        Case::new(320, &batch, "barrier:1").effects(&[]),
        Case::new(322, &with_barrier, force).effects(&catch_up(6)),
        Case::new(323, &with_barrier, force).field(2,"[Account.Op.fetchDifference #[], Account.Op.stateBarrier [1] #[], Account.Op.dispatchEvents #[9]]"),
        Case::new(327, &barrier_forced, chain).effects(&[a_status("idle"),a_events("dispatch",10,"8")]).skip(3),
        Case::new(328, &join(&barrier_forced,chain), "dispatched:10:-;dispatched:11:-;probed:12").effects(&[a_events("dispatch",11,"9"),a_effect("probe",token(12)),barrier("1","")]),
        Case::new(336, &legacy, replace).field(2,"[Account.Op.fetchDifference #[], Account.Op.stateBarrier [1] #[], Account.Op.replayPrebuilt 40, Account.Op.dispatchEvents #[3], Account.Op.custom 7]"),
        Case::new(338, &legacy, replace).effects(&catch_up(7)),
        Case::new(342, &idle, "prebuilt:40").effects(&[a_effect("replayPrebuilt",format_args!("{} 40",token(4)))]),
        Case::new(343, &prebuilt, "applied:4:9:0").effects(&[a_events("dispatch",5,"9")]),
        Case::new(344, &prebuilt, "rejected:4:-").effects(&[]).field(2,"[]"),
        Case::new(356, "", "push:p/m.11.1/50:60;timer:0").effects(&[timer("Account",0,0),a_read(1)]),
    ];
    let unknown_callbacks = [
        "answer:9:empty:1:1:90",
        "applied:9:-:0",
        "timer:9",
        "poll:9:20.0.110.2:-",
        "resetDone:9:20.0.110.2",
        "dispatched:9:-",
        "ended:9:1",
        "customDone:9",
        "probed:9",
    ];
    cases.extend(
        unknown_callbacks.map(|input| Case::new(352, POLLING, input).effects(&[]).unchanged()),
    );
    check("account;direct", &cases);
}

#[test]
fn account_extension_guards() {
    let poll = "launch;poll:0:10.0.100.1:10";
    let final_step = "answer:1:full:40.0.120.1:97:-";
    let finished = join(poll, final_step);
    let updated = "40.0.100.1";
    check(
        "account;ext",
        &[
            Case::new(367, "", "launch").effects(&[a_read(0)]),
            Case::new(369, "launch", "poll:0:10.0.100.1:10").effects(&[a_send(1, S10, "10")]),
            Case::new(373, "launch", "poll:0:-:-")
                .effects(&[a_status("idle")])
                .field(2, "[]"),
            Case::new(380, poll, "answer:1:long:500")
                .effects(&[a_status("idle")])
                .field(2, "[]")
                .field(4, "0"),
            Case::new(383, poll, "answer:1:fail:definite:406:AUTH_KEY_DUPLICATED")
                .effects(&[a_status("idle")]),
            Case::new(387, poll, "answer:1:fail:definite:500:X;timer:2")
                .effects(&[timer("Account", 2, 200), a_send(3, S10, "10")]),
            Case::new(394, poll, "answer:1:empty:105:2:99").effects(&[a_diff(
                2,
                S10,
                S10,
                "99",
                &[],
            )]),
            Case::new(397, poll, final_step).effects(&[a_diff(2, S10, updated, "97", &[])]),
            Case::new(401, &finished, "applied:2:7:0")
                .effects(&[a_status("idle")])
                .field(2, "[]")
                .field(1, optional(updated, state)),
            Case::new(
                407,
                &join(poll, "answer:1:slice:30.0.120.1:98:11"),
                "applied:2:7:0",
            )
            .effects(&[a_read(3)])
            .field(2, "[Account.Op.fetchDifference #[]]"),
            Case::new(411, &finished, "rejected:2:20.0.110.2")
                .effects(&[a_read(3)])
                .field(1, optional(S20, state)),
        ],
    );
    check(
        "account;main",
        &[Case::new(
            376,
            "launch;poll:0:-:-;extensionPolicy",
            "answer:1:first:10.0.100.1",
        )
        .effects(&[a_status("idle")])
        .field(2, "[]")],
    );
}

#[test]
fn account_policy_dispatch_guard() {
    let mut args = Vec::new();
    for start in ["", POLLING] {
        for step in ["launch", "poll:0:10.0.100.1:-", "answer:1:long:500"] {
            let script = if start.is_empty() {
                step.to_owned()
            } else {
                join(start, step)
            };
            args.extend([
                format!("account;main;{script}"),
                format!("account;direct;{script}"),
            ]);
        }
    }
    args.push(format!("account;ext;{POLLING};answer:1:long:500"));
    let inputs: Vec<_> = args.iter().map(String::as_str).collect();
    let observed = common::run("Guardaccount", &inputs);
    for (index, pair) in observed[..12].chunks_exact(2).enumerate() {
        assert_eq!(pair[0], pair[1], "{}", args[2 * index]);
    }
    assert_ne!(
        observed[10]
            .split('\t')
            .next_back()
            .unwrap()
            .split('~')
            .nth(5),
        observed[12]
            .split('\t')
            .next_back()
            .unwrap()
            .split('~')
            .nth(5)
    );
}

#[test]
fn account_retry_guards() {
    let errors = ["transient", "flood:30", "definite:500:X"];
    let cases = errors.map(|error| {
        let steps: Vec<_> = (0..26)
            .flat_map(|attempt| {
                [
                    format!("answer:{}:fail:{error}", 1 + 2 * attempt),
                    format!("timer:{}", 2 + 2 * attempt),
                ]
            })
            .collect();
        format!("account;direct;{POLLING};{}", steps.join(";"))
    });
    let args = cases.each_ref().map(String::as_str);
    let observations = common::run("Guardaccount", &args);
    let mut observed_delays = Vec::new();
    for (error, observation) in errors.iter().zip(&observations) {
        let frames: Vec<_> = observation.split('\t').collect();
        assert_eq!(frames.len(), 55, "{error}");
        let mut tokens = std::collections::BTreeSet::new();
        let mut delays = Vec::new();
        for (attempt, frames) in frames[3..].chunks_exact(2).enumerate() {
            let attempt = attempt as u32;
            let timer_token = 2 + 2 * attempt;
            let resend_token = timer_token + 1;
            let expected_ms = (200 * (attempt + 1)).min(5000);
            let failed: Vec<_> = frames[0].split('~').skip(5).collect();
            let fired: Vec<_> = frames[1].split('~').skip(5).collect();
            assert_eq!(
                failed,
                [timer("Account", timer_token, expected_ms)],
                "{error} attempt {attempt}"
            );
            assert_eq!(
                fired,
                [a_send(resend_token, S10, "-")],
                "{error} attempt {attempt}"
            );
            let (timer_fields, delay) = failed[0].rsplit_once(' ').unwrap();
            assert_eq!(
                timer_fields,
                format!("Account.Effect.startTimer {}", token(timer_token))
            );
            delays.push(delay);
            let (_, request) = fired[0].split_once(" } (Account.Request.").unwrap();
            assert_eq!(request, format!("getDifference {} none)", state(S10)));
            assert!(
                tokens.insert(fired[0].split_once(" } (").unwrap().0),
                "{error} reused a resend token"
            );
        }
        assert_eq!(tokens.len(), 26);
        observed_delays.push(delays);
    }
    assert_eq!(observed_delays[0], observed_delays[1]);
    assert_eq!(observed_delays[0], observed_delays[2]);
    assert_ne!(observed_delays[0][23], observed_delays[0][24]);
    assert_eq!(observed_delays[0][24], observed_delays[0][25]);
}

fn mapped_case(line: u32) {
    if line == 0 {
        return;
    }
    let thread = std::thread::current();
    let test = format!("guard_account::{}", thread.name().unwrap());
    let matches = include_str!("../checks/guards/account.tsv")
        .lines()
        .filter(|row| {
            let mut fields = row.split('\t');
            fields.nth(1).unwrap().parse::<u32>().unwrap() == line
                && fields.next() == Some(test.as_str())
        })
        .count();
    assert_eq!(matches, 1, "{test} source line {line}");
}
