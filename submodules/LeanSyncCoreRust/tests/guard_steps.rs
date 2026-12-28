mod common;
#[path = "common/refresh_rules.rs"]
mod refresh_rules;

use serde_json::{json, Value};

macro_rules! variant {
    ($name:ident, $($key:ident:$value:expr),+ $(,)?) => {
        json!({ (stringify!($name)): { $((stringify!($key)): $value),+ } })
    };
}

fn t(n: u64) -> Value {
    json!({"n":n})
}
fn timer(token: u64) -> Value {
    variant!(timerFired,token:t(token))
}
fn wait(token: u64, millis: u64) -> Value {
    variant!(startTimer,token:t(token),millis:millis)
}
fn answer(token: u64, answer: Value) -> Value {
    variant!(answered,token:t(token),answer:answer)
}
fn commit(token: u64, result: Value) -> Value {
    variant!(committed,token:t(token),result:result)
}
fn failure(error: Value) -> Value {
    variant!(failed,error:error)
}
fn definite(code: u64, description: &str) -> Value {
    variant!(definite,code:code,description:description)
}
fn script(domain: &str, setup: &[Value], actions: &[Value]) -> Value {
    json!([domain, setup, actions])
}

#[derive(Debug)]
enum Read<'a> {
    Path(&'a str),
    Sends(&'a str),
    EqualState,
    RunningHas(&'a [&'a str]),
    RefreshEntry(&'a str, &'a str),
    RefreshTimers,
    Catalog(&'a str),
    OutboxRules(&'a str),
}

impl Read<'_> {
    fn get(&self, observed: &Value, expected: &Value) -> Value {
        let field = |p| {
            observed
                .pointer(p)
                .unwrap_or_else(|| panic!("missing projection {p}"))
        };
        match self {
            Self::Path(path) => field(path).clone(),
            Self::Sends(path) => json!(observed
                .as_array()
                .or_else(|| observed["effects"].as_array())
                .unwrap()
                .iter()
                .filter_map(|effect| effect.get("send").map(|send| send.pointer(path).unwrap()))
                .collect::<Vec<_>>()),
            Self::EqualState => json!(field("/state") == field("/before")),
            Self::RunningHas(fields) => {
                let expected = expected.as_array().unwrap();
                assert_eq!(fields.len(), expected.len());
                json!(field("/state/running")
                    .as_array()
                    .unwrap()
                    .iter()
                    .any(|row| fields
                        .iter()
                        .zip(expected)
                        .all(|(p, value)| row.pointer(p) == Some(value))))
            }
            Self::RefreshEntry(name, path) => field("/state/entries")
                .as_array()
                .unwrap()
                .iter()
                .find(|entry| entry["entry"] == *name)
                .unwrap()
                .pointer(path)
                .unwrap()
                .clone(),
            Self::RefreshTimers => json!(field("/state/entries")
                .as_array()
                .unwrap()
                .iter()
                .map(|entry| (entry["entry"].as_str().unwrap(), !entry["timer"].is_null()))
                .collect::<Vec<_>>()),
            Self::Catalog(kind) => {
                let entries = field("/entries").as_array().unwrap();
                if *kind == "length" {
                    return json!(entries.len());
                }
                json!(entries
                    .iter()
                    .filter(|row| match *kind {
                        "push" => row[1]["pushSignalled"] == true,
                        "hashless" => row[1]["sendsHash"] == false,
                        "noPeriod" => row[1]["period"].is_null(),
                        _ => unreachable!(),
                    })
                    .map(|row| &row[0])
                    .collect::<Vec<_>>())
            }
            Self::OutboxRules(path) => json!(observed
                .as_array()
                .unwrap()
                .iter()
                .map(|rule| rule.pointer(path).unwrap())
                .collect::<Vec<_>>()),
        }
    }
}

struct Case<'a> {
    line: u32,
    input: Value,
    checks: Vec<(Read<'a>, Value)>,
}

macro_rules! case {
    ($line:literal, $input:expr, $($read:expr => $expected:tt),+ $(,)?) => {
        Case { line:$line, input:$input, checks:vec![$(($read,json!($expected))),+] }
    };
}

fn exact(line: u32, input: Value, path: &str, expected: Value) -> Case<'_> {
    Case {
        line,
        input,
        checks: vec![(Read::Path(path), expected)],
    }
}

fn effects(line: u32, input: Value, expected: &[Value]) -> Case<'static> {
    exact(line, input, "/effects", json!(expected))
}

fn check(cases: &[Case<'_>]) {
    let test = format!("guard_steps::{}", std::thread::current().name().unwrap());
    for line in include_str!("../checks/guards/steps.tsv").lines() {
        let row = line.split('\t').collect::<Vec<_>>();
        if row[2] == test {
            let id = row[1].parse::<u32>().unwrap();
            let matches = cases.iter().filter(|case| case.line == id).count();
            let expected_count = if test.ends_with("::history_pause_priority_and_commit_guards")
                && matches!(id, 76 | 88 | 94 | 101 | 131)
            {
                2
            } else {
                1
            };
            assert_eq!(
                matches, expected_count,
                "missing or duplicate fixture {id} in {test}"
            );
        }
    }
    let args: Vec<_> = cases.iter().map(|case| case.input.to_string()).collect();
    let refs: Vec<_> = args.iter().map(String::as_str).collect();
    for (case, line) in cases.iter().zip(common::run("Guardsteps", &refs)) {
        let observed: Value = serde_json::from_str(&line).expect("JSON observation");
        for (read, expected) in &case.checks {
            let actual = read.get(&observed, expected);
            let expected_result = if matches!(read, Read::RunningHas(_)) {
                json!(true)
            } else {
                expected.clone()
            };
            assert_eq!(
                actual, expected_result,
                "guard {} {read:?}, input {}",
                case.line, case.input
            );
        }
    }
}

fn slot(tag: &str, key: Value) -> Value {
    json!({"tag":tag,"key":key})
}
fn peer_slot(tag: &str, peer: u64) -> Value {
    slot(tag, variant!(peer,peer:peer))
}
fn operation(slot: &Value, first: u64, last: u64) -> Value {
    json!({"slot":slot,"first":first,"last":last})
}
fn add(entry: Value) -> Value {
    variant!(added,entry:entry,pull:false)
}
fn sent(token: u64, entry: Value) -> Value {
    variant!(send,token:t(token),entry:entry)
}
fn out_done(token: u64) -> Value {
    variant!(committed,token:t(token))
}
fn out_ok(token: u64) -> Value {
    answer(token, variant!(ok,content:90))
}
fn out_commit(token: u64, request: u64, plan: Value) -> Value {
    variant!(commit,token:t(token),request:t(request),plan:plan)
}
fn applied(token: u64, request: u64, entry: Value) -> Value {
    out_commit(token, request, variant!(applied,entry:entry,content:90))
}
fn cancel(token: u64) -> Value {
    variant!(cancel,token:t(token))
}
fn fail(token: u64) -> Value {
    answer(token, failure(json!("transient")))
}

#[test]
fn outbox_operation_guards() {
    let consume = peer_slot("consumeContents", 1);
    let consume2 = peer_slot("consumeContents", 2);
    let removes = peer_slot("cloudRemove", 1);
    let viewed = |k| peer_slot("viewedStories", k);
    let pinned = slot("pinnedChats", variant!(folder,folder:0));
    let draft = |thread: Option<u64>| slot("drafts", variant!(thread,peer:1,thread:thread));
    let stories = peer_slot("peerStories", 1);
    let log = slot("appLog", json!("global"));
    let stickers = slot("installedStickers", json!("global"));
    let op = |slot: &Value, n| operation(slot, n, n);
    let consume5 = || op(&consume, 5);
    let one = [add(consume5())];
    let one_ok = [add(consume5()), out_ok(0)];
    let unions = [add(op(&consume, 6)), add(op(&consume, 7)), add(consume5())];
    let unioned = [&one[..], &unions].concat();
    let marking = [add(op(&viewed(7), 3))];
    let mark_commit = [marking[0].clone(), out_ok(0)];
    let sticker = [add(op(&stickers, 3))];
    let appended = [add(op(&removes, 1)), add(op(&removes, 2))];
    let failed = [&appended[..], &[fail(0)]].concat();
    let four = [
        add(op(&consume, 1)),
        add(op(&consume2, 1)),
        add(op(&removes, 1)),
        add(op(&viewed(7), 1)),
    ];
    let first_three = || {
        vec![
            sent(0, op(&consume, 1)),
            sent(1, op(&consume2, 1)),
            sent(2, op(&removes, 1)),
        ]
    };
    let pinning = [add(op(&pinned, 1)), add(op(&pinned, 2))];
    let pulling = [one[0].clone(), add(op(&stories, 2))];
    let reason = definite(400, "MESSAGE_ID_INVALID");
    let reject = answer(0, failure(reason.clone()));
    let rejected = [one[0].clone(), reject.clone()];
    let run = |p: &[Value], a: &[Value]| script("outbox", p, a);
    let rules = |tags: &[&str]| json!(["outboxRules", tags]);
    use Read::{OutboxRules as Rule, Path};
    check(&[
        case!(31,rules(&["pinnedChats"]),Path("/0/0") =>
            {"key":"folder","coalescing":"replaceKeepBase","cancelRunning":true,"delay":2000,"merge":"threeWay","background":false}),
        case!(32,rules(&["drafts","viewedStories"]),Rule("/0/key") => ["thread","peer"]),
        case!(33,rules(&["appLog","peerStories","localization","emojiKeywords"]),Rule("/0/background") => [true,true,true,true]),
        case!(34,rules(&["cloudRemove","groupedPeers","savedStickers"]),Rule("/1") => [false,false,false]),
        effects(38, run(&[], &one), &[sent(0, consume5())]),
        effects(40, run(&one, &[out_ok(0)]), &[applied(1, 0, consume5())]),
        case!(42,run(&one_ok,&[out_done(1)]),Path("/effects")=>[],Path("/state/wanted")=>[],Path("/state/running")=>[]),
        case!(47,run(&one,&unions),Path("/effects")=>[],Path("/state/wanted")=>[operation(&consume,6,7)]),
        effects(
            48,
            run(&unioned, &[out_ok(0), out_done(1)]),
            &[
                applied(1, 0, consume5()),
                sent(2, operation(&consume, 6, 7)),
            ],
        ),
        effects(
            54,
            run(&marking, &[add(op(&viewed(7), 4))]),
            &[cancel(0), sent(1, operation(&viewed(7), 3, 4))],
        ),
        effects(
            57,
            run(&marking, &[add(op(&viewed(8), 4))]),
            &[sent(1, op(&viewed(8), 4))],
        ),
        effects(60, run(&mark_commit, &[add(op(&viewed(7), 4))]), &[]),
        case!(66,rules(&["installedStickers","installedMasks","installedEmoji"]),Rule("/0/cancelRunning")=>[false,false,false]),
        effects(68, run(&[], &sticker), &[sent(0, op(&stickers, 3))]),
        effects(69, run(&sticker, &[add(op(&stickers, 4))]), &[]),
        effects(
            70,
            run(&sticker, &[add(op(&stickers, 4)), out_ok(0), out_done(1)]),
            &[applied(1, 0, op(&stickers, 3)), sent(2, op(&stickers, 4))],
        ),
        effects(75, run(&[], &appended), &[sent(0, op(&removes, 1))]),
        case!(76,run(&[],&appended),Path("/state/wanted")=>[op(&removes,2)]),
        effects(
            77,
            run(&appended, &[out_ok(0), out_done(1)]),
            &[applied(1, 0, op(&removes, 1)), sent(2, op(&removes, 2))],
        ),
        effects(83, run(&appended, &[fail(0)]), &[wait(1, 200)]),
        case!(84,run(&appended,&[fail(0)]),Path("/state/wanted")=>[op(&removes,1),op(&removes,2)]),
        effects(85, run(&failed, &[timer(1)]), &[sent(2, op(&removes, 1))]),
        effects(
            86,
            run(
                &[],
                &[
                    add(op(&consume, 3)),
                    answer(0, failure(variant!(floodWait,seconds:2))),
                    timer(1),
                    fail(2),
                ],
            ),
            &[
                sent(0, op(&consume, 3)),
                wait(1, 200),
                sent(2, op(&consume, 3)),
                wait(3, 400),
            ],
        ),
        effects(
            90,
            run(&[], &[&four[..], &[fail(0)]].concat()),
            &[
                first_three(),
                vec![wait(3, 200), sent(4, op(&viewed(7), 1))],
            ]
            .concat(),
        ),
        effects(
            96,
            run(&one, &[reject]),
            &[out_commit(
                1,
                0,
                variant!(rejected,entry:consume5(),error:reason),
            )],
        ),
        case!(97,run(&rejected,&[out_done(1)]),Path("/state")=>{"wanted":[],"running":[],"waiting":[],"nextToken":2}),
        effects(102, run(&[], &four), &first_three()),
        effects(
            103,
            run(&four, &[out_ok(1), out_done(3)]),
            &[applied(3, 1, op(&consume2, 1)), sent(4, op(&viewed(7), 1))],
        ),
        case!(108,run(&[],&pinning),Path("/effects")=>[wait(0,2000)],Path("/state/wanted")=>[operation(&pinned,1,2)]),
        effects(
            109,
            run(&pinning, &[timer(0)]),
            &[sent(1, operation(&pinned, 1, 2))],
        ),
        effects(
            111,
            run(
                &[],
                &[add(op(&draft(None), 1)), add(op(&draft(Some(7)), 2))],
            ),
            &[wait(0, 2000), wait(1, 2000)],
        ),
        effects(116, run(&one, &[add(op(&stories, 2))]), &[]),
        effects(
            117,
            run(&pulling, &[out_ok(0), out_done(1)]),
            &[applied(1, 0, consume5()), sent(2, op(&stories, 2))],
        ),
        case!(120,run(&pulling,&[add(op(&stories,3))]),Path("/state/wanted")=>[operation(&stories,2,3)]),
        effects(122, run(&[], &[add(op(&log, 1))]), &[wait(0, 30000)]),
        effects(
            125,
            run(&one, &[variant!(removed,slot:consume)]),
            &[cancel(0)],
        ),
        effects(126, run(&one_ok, &[variant!(removed,slot:consume)]), &[]),
        case!(127,run(&failed,&[variant!(removed,slot:removes)]),Path("/state/wanted")=>[]),
        effects(130, run(&one, &[out_done(0)]), &[]),
        effects(131, run(&one_ok, &[out_ok(1)]), &[]),
        effects(132, run(&one, &[out_ok(9)]), &[]),
        effects(133, run(&one, &[timer(0)]), &[]),
    ]);
}

fn sched_policy() -> Value {
    json!({"cls":"refs","group":0,"limit":3,"perKey":true,"order":"oldestFirst","requeue":"back",
        "onDefinite":"reject","cancel":{"onUnwant":{"graceMillis":0}},"delay":0,"settle":null,"lease":null,
        "reask":null,"period":null,"idleOnly":false,"cooldown":null})
}
fn sched_want(k: u64, w: u64) -> Value {
    variant!(want,k:k,w:w)
}
fn sched_hold(c: &str, on: bool) -> Value {
    variant!(hold,c:c,on:on)
}
fn sched_timer(token: u64) -> Value {
    variant!(timerFired,t:t(token))
}
fn sched_answer(token: u64, stage: Value, outcome: &str) -> Value {
    variant!(answered,t:t(token),stage:stage,o:outcome)
}
fn sched_at(token: u64, outcome: &str) -> Value {
    sched_answer(token, variant!(at,n:0), outcome)
}
fn sched_send(token: u64, k: u64, w: u64) -> Value {
    variant!(send,t:t(token),k:k,w:w,others:json!([]))
}
fn sched_wait(token: u64, millis: u64) -> Value {
    variant!(startTimer,t:t(token),millis:millis)
}
fn sched_end(k: u64, w: u64, outcome: &str) -> Value {
    variant!(ended,k:k,w:w,o:outcome)
}

#[test]
fn scheduler_transition_guards() {
    let policy = sched_policy();
    let want = sched_want;
    let hold = sched_hold;
    let fire = sched_timer;
    let send = sched_send;
    let timer = sched_wait;
    let at = sched_at;
    let ended = sched_end;
    let mut lease = policy.clone();
    lease["cls"] = json!("pull");
    lease["limit"] = json!(4);
    lease["lease"] = json!(30000);
    let mut delay = policy.clone();
    delay["delay"] = json!(2000);
    let mut keep = policy.clone();
    keep["requeue"] = json!("keep");
    let under =
        |policy: &Value, p: &[Value], a: &[Value]| json!(["sched", policy, false, [], p, a]);
    let run = |p: &[Value], a: &[Value]| under(&policy, p, a);
    let four = [want(1, 0), want(2, 0), want(3, 0), want(4, 0)];
    let failed = [&four[..], &[at(1, "transient")]].concat();
    let committing = [&failed[..], &[at(0, "commit")]].concat();
    let retried = [&failed[..], &[at(2, "done"), fire(3)]].concat();
    let unwant = |k| variant!(unwant,k:k);
    let held = [hold("refs", true), want(5, 0)];
    let leased = [&four[..], &[want(5, 0)]].concat();
    let expired = [&leased[..], &[fire(0)]].concat();
    let batch = json!([
        "sched",
        policy,
        true,
        [[1, [2]]],
        [],
        [
            hold("refs", true),
            want(1, 0),
            want(2, 0),
            hold("refs", false),
            at(0, "done")
        ]
    ]);
    use Read::{EqualState, Path, RunningHas};
    check(&[
        effects(
            27,
            run(&[], &four),
            &[send(0, 1, 0), send(1, 2, 0), send(2, 3, 0)],
        ),
        effects(
            31,
            run(&four, &[at(1, "transient")]),
            &[timer(3, 200), send(4, 4, 0)],
        ),
        effects(
            35,
            run(&failed, &[at(0, "commit")]),
            &[variant!(advanced,old:t(0),new:t(5),k:1)],
        ),
        effects(38, run(&committing, &[unwant(1)]), &[]),
        case!(39,run(&committing,&[unwant(1)]),RunningHas(&["/token"])=>[t(5)]),
        case!(42,run(&committing,&[at(99,"done")]),EqualState=>true),
        effects(43, run(&committing, &[at(99, "done")]), &[]),
        case!(44,run(&committing,&[at(5,"done")]),EqualState=>true),
        case!(45,run(&committing,&[sched_answer(0,json!("committing"),"done")]),EqualState=>true),
        effects(49, run(&[], &held), &[]),
        effects(50, run(&held, &[hold("refs", false)]), &[send(0, 5, 0)]),
        effects(
            51,
            run(&[], &[hold("pull", true), want(5, 0)]),
            &[send(0, 5, 0)],
        ),
        effects(
            54,
            run(&four, &[at(2, "definite")]),
            &[ended(3, 0, "definite"), send(3, 4, 0)],
        ),
        effects(
            59,
            run(&failed, &[at(2, "done"), fire(3)]),
            &[ended(3, 0, "done"), send(5, 2, 0)],
        ),
        case!(60,run(&failed,&[at(2,"done"),fire(3)]),RunningHas(&["/key","/failures"])=>[2,1]),
        case!(61,run(&retried,&[fire(3)]),EqualState=>true),
        effects(62, run(&retried, &[fire(3)]), &[]),
        effects(63, run(&retried, &[at(5, "transient")]), &[timer(6, 400)]),
        effects(
            66,
            run(&four, &[want(4, 7), at(1, "transient")]),
            &[timer(3, 200), send(4, 4, 7)],
        ),
        effects(70, run(&[], &[want(1, 0), want(1, 5)]), &[send(0, 1, 0)]),
        effects(
            71,
            run(&[], &[want(1, 0), want(1, 5), at(0, "done")]),
            &[send(0, 1, 0), ended(1, 0, "done"), send(1, 1, 5)],
        ),
        effects(
            74,
            run(&four, &[want(1, 5), at(0, "done")]),
            &[ended(1, 0, "done"), send(3, 4, 0)],
        ),
        effects(
            77,
            run(&four, &[unwant(2)]),
            &[variant!(cancel,t:t(1)), send(3, 4, 0)],
        ),
        effects(
            83,
            under(&lease, &[], &leased),
            &(0..4)
                .flat_map(|n| [send(n, n + 1, 0), timer(n, 30000)])
                .collect::<Vec<_>>(),
        ),
        effects(
            86,
            under(&lease, &leased, &[fire(0)]),
            &[send(4, 5, 0), timer(4, 30000)],
        ),
        case!(87,under(&lease,&leased,&[fire(0)]),RunningHas(&["/key","/expired"])=>[1,true]),
        effects(
            88,
            under(&lease, &expired, &[at(0, "done")]),
            &[ended(1, 0, "done")],
        ),
        effects(92, under(&delay, &[], &[want(1, 0)]), &[timer(0, 2000)]),
        effects(
            93,
            under(&delay, &[], &[want(1, 0), fire(0)]),
            &[timer(0, 2000), send(1, 1, 0)],
        ),
        effects(
            98,
            under(&keep, &[], &[want(1, 0), at(0, "transient"), fire(1)]),
            &[send(0, 1, 0), timer(1, 200), send(2, 1, 0)],
        ),
        case!(108,batch.clone(),Path("/state/queue")=>[]),
        case!(109,batch,Path("/state/running")=>[]),
    ]);
}

fn key(peer: u64, thread: Option<u64>) -> Value {
    json!({"peer":peer,"thread":thread,"kind":"mention"})
}
fn visible(keys: &[Value]) -> Value {
    variant!(visible,keys:keys)
}
fn stats(key: Value, confirmed: bool) -> Value {
    variant!(stats,key:key,confirmed:confirmed)
}
fn jump(key: Value, lo: u64, hi: u64) -> Value {
    variant!(jump,key:key,lo:lo,hi:hi)
}
fn counters_fill(key: Value, lo: u64, hi: u64) -> Value {
    variant!(fill,key:key,lo:lo,hi:hi)
}
fn confirm(keys: &[Value]) -> Value {
    variant!(confirm,keys:keys)
}
fn read_all(key: Value, version: u64) -> Value {
    variant!(readAll,key:key,version:version)
}
fn counter_send(token: u64, request: Value) -> Value {
    variant!(send,token:t(token),request:request)
}
fn counter_reply(token: u64, content: u64) -> Value {
    answer(token, variant!(answered,content:content))
}
fn counter_commit(token: u64, plan: Value) -> Value {
    variant!(commit,token:t(token),plan:plan)
}
fn ack(token: u64, again: &[Value]) -> Value {
    commit(token, variant!(done,again:again,ended:json!([])))
}

#[test]
fn counters_queue_confirmation_and_retry_guards() {
    let chat = |peer| key(peer, None);
    let one = || chat(1);
    let one_key = || [one()];
    let two_keys = || [one(), chat(2)];
    let three_keys = || [one(), chat(2), chat(3)];
    let fill = |p| counters_fill(chat(p), 1, 10);
    let read = |v| read_all(one(), v);
    let send = counter_send;
    let q = |token| wait(token, 300);
    let cap = || wait(1, 1000);
    let confirmed =
        |token, content| counter_commit(token, variant!(confirmed,keys:one_key(),content:content));
    let filled = || counter_commit(1, variant!(filled,key:one(),lo:1,hi:10,content:90));
    let read_plan = |t, v| counter_commit(t, variant!(read,key:one(),version:v,content:90));
    let run = |p: &[Value], a: &[Value]| script("counters", p, a);
    let start = |visible: &[Value], wanted: &[Value]| json!(["counterStart", visible, wanted]);
    let arriving = [
        visible(&one_key()),
        visible(&two_keys()),
        visible(&three_keys()),
    ];
    let passed = [visible(&one_key()), visible(&[]), timer(0), timer(1)];
    let many: Vec<_> = (1..=101).map(chat).collect();
    let as_confirm = |keys: &[Value]| {
        keys.iter()
            .map(|key| variant!(confirm,key:key))
            .collect::<Vec<_>>()
    };
    let mixed = [one(), key(5, Some(1)), key(6, Some(2)), key(5, Some(3))];
    let jumps: Vec<_> = (1..=4).map(|p| jump(chat(p), 1, 10)).collect();
    let failed_once = [jump(one(), 1, 10), fail(0)];
    let shown = [visible(&one_key()), timer(0)];
    let error = definite(400, "PEER_ID_INVALID");
    let end = [answer(2, failure(error.clone())), ack(3, &[])];
    let ended = [&shown[..], &end].concat();
    let confirm_once = [counter_reply(2, 90), ack(3, &[])];
    let confirmed_once = [&shown[..], &confirm_once].concat();
    let reask = [stats(one(), false), timer(4)];
    let reasked = [&confirmed_once[..], &reask].concat();
    let reread = [read(5), read(5), read(6)];
    use Read::{EqualState, Path};
    check(&[
        effects(23, run(&[], &arriving), &[q(0), cap(), q(2), q(3)]),
        effects(25, run(&arriving, &[timer(0)]), &[]),
        effects(
            26,
            run(&arriving, &[timer(0), timer(3)]),
            &[send(4, confirm(&three_keys()))],
        ),
        effects(
            29,
            run(&[], &[arriving[0].clone(), arriving[1].clone(), timer(1)]),
            &[q(0), cap(), q(2), send(3, confirm(&two_keys()))],
        ),
        effects(35, run(&[], &passed), &[q(0), cap()]),
        case!(36,run(&[],&passed),Path("/state/wanted")=>[],Path("/state/running")=>[]),
        case!(41,start(&many,&as_confirm(&many)),Path("")=>[send(0,confirm(&many[..100])),send(1,confirm(&[chat(101)]))]),
        case!(47,start(&mixed,&as_confirm(&mixed)),Path("")=>
            [send(0,confirm(&[key(5,Some(1)),key(5,Some(3))])),send(1,confirm(&[key(6,Some(2))])),send(2,confirm(&one_key()))]),
        effects(
            52,
            run(&[], &jumps),
            &[send(0, fill(1)), send(1, fill(2)), send(2, fill(3))],
        ),
        case!(53,run(&[],&jumps),Path("/state/wanted")=>[fill(4)]),
        effects(
            57,
            run(&[], &failed_once),
            &[send(0, fill(1)), wait(1, 200)],
        ),
        case!(58,run(&[],&failed_once),Path("/state/running")=>[]),
        effects(
            59,
            run(&failed_once, &[timer(1), fail(2)]),
            &[send(2, fill(1)), wait(3, 400)],
        ),
        effects(
            64,
            run(&[], &shown),
            &[q(0), cap(), send(2, confirm(&one_key()))],
        ),
        effects(
            66,
            run(&shown, &end),
            &[counter_commit(
                3,
                variant!(rejected,request:confirm(&one_key()),error:error),
            )],
        ),
        case!(67,run(&shown,&end),Path("/state/ended")=>[one()]),
        effects(68, run(&ended, &[stats(one(), false)]), &[]),
        effects(
            69,
            run(&ended, &[visible(&[]), visible(&one_key())]),
            &[q(4), wait(5, 1000)],
        ),
        effects(73, run(&shown, &confirm_once), &[confirmed(3, 90)]),
        effects(
            75,
            run(&confirmed_once, &reask),
            &[wait(4, 1000), send(5, confirm(&one_key()))],
        ),
        effects(
            79,
            run(
                &reasked,
                &[
                    counter_reply(5, 91),
                    ack(6, &[]),
                    stats(one(), false),
                    timer(7),
                    counter_reply(8, 92),
                    ack(9, &[]),
                    stats(one(), false),
                ],
            ),
            &[
                confirmed(6, 91),
                wait(7, 2000),
                send(8, confirm(&one_key())),
                confirmed(9, 92),
                wait(10, 4000),
            ],
        ),
        effects(
            85,
            run(
                &reasked,
                &[
                    counter_reply(5, 91),
                    ack(6, &[]),
                    stats(one(), true),
                    timer(7),
                    stats(one(), false),
                ],
            ),
            &[confirmed(6, 91), wait(7, 30000), wait(8, 1000)],
        ),
        effects(
            88,
            run(&shown, &[counter_reply(2, 90), ack(3, &one_key())]),
            &[confirmed(3, 90), wait(4, 1000)],
        ),
        effects(
            92,
            run(
                &shown,
                &[counter_reply(2, 90), stats(one(), false), ack(3, &[])],
            ),
            &[confirmed(3, 90), wait(4, 1000)],
        ),
        case!(97,start(&one_key(),&[variant!(confirm,key:one()),counters_fill(chat(2),1,9)]),
            Path("")=>[send(0,counters_fill(chat(2),1,9)),send(1,confirm(&one_key()))]),
        effects(
            100,
            run(
                &[],
                &[jump(one(), 1, 10), counter_reply(0, 90), ack(1, &one_key())],
            ),
            &[send(0, fill(1)), filled(), send(2, fill(1))],
        ),
        effects(
            104,
            run(
                &[],
                &[read(5), counter_reply(0, 90), commit(1, json!("more"))],
            ),
            &[send(0, read(5)), read_plan(1, 5), send(2, read(5))],
        ),
        effects(109, run(&[], &reread), &[send(0, read(5))]),
        effects(
            110,
            run(&reread, &[counter_reply(0, 90), ack(1, &[])]),
            &[read_plan(1, 5), send(2, read(6))],
        ),
        case!(114,run(&[],&[counter_reply(9,1)]),EqualState=>true,Path("/effects")=>[]),
        case!(115,run(&[],&[ack(9,&[])]),EqualState=>true,Path("/effects")=>[]),
        case!(116,run(&[],&[timer(9)]),EqualState=>true,Path("/effects")=>[]),
    ]);
}

const INT_MAX: u64 = 2_147_483_647;
const TOP: u64 = INT_MAX - 1;
const PAUSE: u64 = 20_000;

fn range(start: u64, finish: u64) -> Value {
    variant!(range,start:start,finish:finish)
}
fn around(anchor: u64) -> Value {
    variant!(around,anchor:anchor)
}
fn history_entry(peer: u64, direction: Value, count: u64, flags: &[&str]) -> Value {
    let mut shape = json!({"aroundInfers":false,"sparseAround":false,"implicit":false,
                           "reconciles":false,"validates":false,"occupied":false});
    for &flag in flags {
        shape[flag] = json!(true);
    }
    json!({"key":{"peer":peer,"thread":null,"space":0},"direction":direction,"count":count,"shape":shape})
}
fn up(peer: u64, start: u64, end: u64) -> Value {
    history_entry(peer, range(start, end), 100, &[])
}
fn request_bounds(
    offset_id: u64,
    add_offset: i64,
    limit: u64,
    max_id: u64,
    min_id: u64,
    lo: u64,
    hi: u64,
) -> Value {
    json!({"offsetId":offset_id,"addOffset":add_offset,"limit":limit,"maxId":max_id,"minId":min_id,"lo":lo,"hi":hi})
}

#[test]
fn history_bounds_and_confirmation_guards() {
    let b = |dir: Value, count| json!(["bounds", dir, count]);
    let close = |entry: Value, ids: &[u64], total: Option<u64>, position: Option<u64>, inexact| {
        json!(["closed", entry, ids, total, position, inexact])
    };
    let a = |flags: &[&str]| history_entry(1, around(40), 100, flags);
    let r = || up(1, 10, 20);
    let down = |flags: &[&str]| history_entry(1, range(50, 1), 100, flags);
    let plan = |dir: Value, lo: u64, hi: u64, candidates: &[u64], limit| {
        json!(["confirmPlan", dir, [lo, hi], candidates, limit])
    };
    use Read::Path;
    check(&[
        exact(
            24,
            b(range(10, 20), 100),
            "",
            request_bounds(9, -100, 100, 21, 9, 10, 20),
        ),
        exact(
            26,
            b(range(50, 1), 100),
            "",
            request_bounds(51, 0, 100, 51, 0, 1, 50),
        ),
        exact(
            28,
            b(around(40), 100),
            "",
            request_bounds(40, -50, 100, INT_MAX, 0, 1, TOP),
        ),
        case!(30,b(around(40),150),Path("/limit")=>100),
        case!(32,b(range(5,INT_MAX),100),Path("/hi")=>(TOP)),
        case!(35,close(r(),&[],None,None,false),Path("")=>[10,20]),
        case!(37,close(r(),&[12,15],None,None,false),Path("")=>[10,15]),
        case!(38,close(down(&[]),&[30,40],None,None,false),Path("")=>[30,50]),
        case!(40,close(a(&[]),&[35,45],None,None,false),Path("")=>[35,45]),
        case!(42,close(a(&["aroundInfers"]),&[35,45],Some(2),None,false),Path("")=>[1,TOP]),
        case!(45,close(down(&["occupied"]),&[],None,None,false),Path("")=>[51,50]),
        case!(46,close(a(&["sparseAround"]),&[41],None,None,false),Path("")=>[1,TOP]),
        case!(47,close(a(&["sparseAround","occupied"]),&[41],None,None,false),Path("")=>[1,TOP]),
        case!(49,close(a(&["aroundInfers"]),&[35,40,45],None,Some(2),false),Path("")=>[35,TOP]),
        case!(51,close(a(&["aroundInfers"]),&[35,45],Some(2),None,true),Path("")=>[35,45]),
        case!(53,close(a(&["sparseAround"]),&[35,45,47],None,None,false),Path("")=>[1,TOP]),
        case!(55,close(a(&["implicit"]),&[35],None,None,false),Path("")=>[1,TOP]),
        case!(58,plan(around(50),1,100,&[48,53,10],2),Path("")=>[[48,53],[11,100]]),
        case!(59,plan(range(10,100),10,100,&[12,90],1),Path("")=>[[12],[10,89]]),
        case!(61,plan(around(50),1,100,&[52,48],1),Path("/0")=>[48]),
    ]);
}

fn history_want(source: &str, entry: Value) -> Value {
    variant!(wanted,source:source,entry:entry)
}
fn history_unwant(source: &str, entry: Value) -> Value {
    variant!(unwanted,source:source,entry:entry)
}
fn history_page(token: u64, ids: &[u64]) -> Value {
    answer(
        token,
        variant!(page,content:7,ids:ids,total:Value::Null,offsetIdOffset:Value::Null,inexact:false),
    )
}
fn history_send(token: u64, entry: Value, bounds: Value) -> Value {
    variant!(send,token:t(token),entry:entry,bounds:bounds)
}
fn history_commit(token: u64, entry: Value, closed: [u64; 2], gone: &[u64]) -> Value {
    variant!(commit,token:t(token),plan:json!({"entry":entry,"content":7,"closed":closed,"gone":gone}))
}
fn read_candidates(token: u64, entry: Value, closed: [u64; 2], ids: &[u64]) -> Value {
    variant!(readCandidates,token:t(token),entry:entry,closed:closed,ids:ids,content:7)
}

#[test]
fn history_pause_priority_and_commit_guards() {
    let one = || up(1, 10, 20);
    let far = || up(1, 30, 40);
    let want = history_want;
    let unwant = history_unwant;
    let page = history_page;
    let run = |p: &[Value], a: &[Value]| script("history", p, a);
    let w = [want("view", one())];
    let got_page = [w[0].clone(), page(0, &[12])];
    let paused = [&got_page[..], &[commit(1, json!("applied"))]].concat();
    let raced = [&got_page[..], &[commit(1, json!("raced"))]].concat();
    let reopen = [
        want("opener", one()),
        page(0, &[12]),
        commit(1, json!("guarded")),
        unwant("opener", one()),
    ];
    let paused_two = [
        &paused[..],
        &[
            want("view", up(2, 10, 20)),
            page(3, &[12]),
            commit(4, json!("applied")),
        ],
    ]
    .concat();
    let reset = |peer| variant!(resetPeer,peer:peer);
    let reset_one = [&paused[..], &[reset(1)]].concat();
    let preload = [
        want("preload", up(1, 1, 2)),
        want("preload", up(2, 1, 2)),
        want("preload", up(3, 1, 2)),
    ];
    let both_holes = [w[0].clone(), want("view", far())];
    let retained_want = [w[0].clone(), want("preload", far())];
    let started = |source| [want(source, far())];
    let interrupt = || {
        [
            cancel(0),
            history_send(1, one(), request_bounds(9, -100, 100, 21, 9, 10, 20)),
        ]
    };
    let far_send =
        |token| history_send(token, far(), request_bounds(29, -100, 100, 41, 29, 30, 40));
    let validates = || history_entry(1, range(20, 10), 3, &["reconciles", "validates"]);
    let confirming = || history_entry(1, around(40), 100, &["reconciles"]);
    let confirm_start = [want("view", confirming()), page(0, &[35, 45])];
    let candidates = |ids: &[u64]| variant!(candidates,token:t(1),ids:ids);
    let confirming_stage = [&confirm_start[..], &[candidates(&[41])]].concat();
    let sends = || Read::Sends("/entry/key/peer");
    check(&[
        case!(64,run(&[],&w),sends()=>[1]),
        effects(
            65,
            run(&w, &[page(0, &[12, 15])]),
            &[history_commit(1, one(), [10, 15], &[])],
        ),
        effects(
            69,
            run(&got_page, &[commit(1, json!("applied"))]),
            &[wait(2, PAUSE)],
        ),
        effects(
            76,
            run(&got_page, &[commit(1, json!("raced"))]),
            &[wait(2, 200)],
        ),
        effects(
            76,
            run(&got_page, &[commit(1, json!("guarded"))]),
            &[wait(2, PAUSE)],
        ),
        case!(82,run(&raced,&[timer(2)]),sends()=>[1]),
        case!(88,run(&paused,&[want("preload",one())]),sends()=>[]),
        case!(88,run(&paused,&[timer(2)]),sends()=>[1]),
        case!(94,run(&paused,&[reset(1)]),sends()=>[1]),
        case!(94,run(&paused,&[reset(2)]),sends()=>[]),
        case!(101,run(&reopen,&[want("opener",one())]),sends()=>[1]),
        case!(101,run(&reopen,&[want("view",one())]),sends()=>[]),
        case!(107,run(&paused_two,&[want("opener",one())]),sends()=>[1]),
        effects(116, run(&reset_one, &[timer(2)]), &[]),
        case!(123,run(&w,&[want("view",far())]),sends()=>[]),
        case!(127,run(&w,&[want("view",up(2,30,40))]),sends()=>[2]),
        case!(131,run(&preload,&[want("preload",up(4,1,2))]),sends()=>[]),
        case!(131,run(&preload,&[want("view",up(4,1,2))]),sends()=>[4]),
        case!(137,json!(["historyStart",[["view",one()],["preload",far()]]]),Read::Sends("/entry")=>[one()]),
        effects(
            142,
            run(&started("preload"), &[want("view", one())]),
            &interrupt(),
        ),
        effects(
            145,
            run(&started("thread"), &[want("view", one())]),
            &interrupt(),
        ),
        effects(
            148,
            run(&started("preload"), &[want("thread", one())]),
            &interrupt(),
        ),
        effects(
            152,
            run(&[want("thread", one())], &[want("view", one())]),
            &[],
        ),
        effects(
            156,
            run(
                &[want("preload", far()), page(0, &[35])],
                &[want("view", one())],
            ),
            &[],
        ),
        effects(
            161,
            run(
                &[want("preload", far()), w[0].clone(), page(1, &[12])],
                &[commit(2, json!("applied"))],
            ),
            &[wait(3, PAUSE), far_send(4)],
        ),
        effects(
            169,
            run(&started("view"), &[want("opener", one())]),
            &interrupt(),
        ),
        effects(
            172,
            run(&started("sparse"), &[want("view", one())]),
            &interrupt(),
        ),
        effects(
            175,
            run(&started("validation"), &[want("view", one())]),
            &interrupt(),
        ),
        effects(
            178,
            run(&started("view"), &[want("validation", one())]),
            &[],
        ),
        effects(
            182,
            run(&[want("validation", validates())], &[page(0, &[12, 15])]),
            &[read_candidates(1, validates(), [12, 20], &[12, 15])],
        ),
        effects(
            188,
            run(&both_holes, &[fail(0)]),
            &[wait(1, 200), far_send(2)],
        ),
        effects(
            194,
            run(&w, &[answer(0, failure(definite(400, "X")))]),
            &[wait(1, PAUSE)],
        ),
        effects(
            195,
            run(&w, &[answer(0, json!("unavailable"))]),
            &[wait(1, PAUSE)],
        ),
        effects(197, run(&w, &[unwant("view", one())]), &[cancel(0)]),
        effects(201, run(&retained_want, &[unwant("view", one())]), &[]),
        effects(
            207,
            run(&confirm_start[..1], &confirm_start[1..]),
            &[read_candidates(1, confirming(), [35, 45], &[35, 45])],
        ),
        effects(
            211,
            run(&confirm_start, &[candidates(&[])]),
            &[history_commit(2, confirming(), [35, 45], &[])],
        ),
        effects(
            216,
            run(
                &confirming_stage,
                &[variant!(confirmed,token:t(2),gone:[41])],
            ),
            &[history_commit(3, confirming(), [35, 45], &[41])],
        ),
        effects(
            222,
            run(
                &confirming_stage,
                &[variant!(confirmFailed,token:t(2),error:"transient")],
            ),
            &[wait(3, 200)],
        ),
        effects(228, run(&w, &[answer(5, json!("unavailable"))]), &[]),
    ]);
}

const LEASE: u64 = 30_000;
const HOUR: u64 = 3_600_000;
const BIRTHDAY: u64 = 28_800_000;
const APP: &str = "appConfiguration";
const TERMS: &str = "termsOfService";
const BIRTHDAYS: &str = "contactBirthdays";
const GLOBAL: &str = "globalNotificationSettings";
const ARCHIVE: &str = "archiveStats";
const REACTIONS: &str = "availableReactions";

fn launch(held: bool) -> Value {
    variant!(launched,held:held)
}
fn hold_refresh(on: bool) -> Value {
    variant!(held,on:on)
}
fn due(entry: &str) -> Value {
    variant!(due,entry:entry)
}
fn refresh_answer(token: u64, next: Option<u64>) -> Value {
    variant!(answered,token:t(token),next:next)
}
fn refresh_failed(token: u64) -> Value {
    variant!(failed,token:t(token))
}
fn refresh_send(token: u64, entry: &str, sends_hash: bool) -> [Value; 2] {
    [
        variant!(send,token:t(token),entry:entry,sendsHash:sends_hash),
        wait(token, LEASE),
    ]
}

struct DrainPlan {
    answers: Vec<Value>,
    periods: Vec<Option<u64>>,
    next: u64,
}

fn drain_plan(periods: impl IntoIterator<Item = Option<u64>>, start: u64) -> DrainPlan {
    let periods: Vec<_> = periods.into_iter().collect();
    let count = periods.len();
    let initially_sent = count.min(4);
    let mut tokens: Vec<u64> = (start..start + initially_sent as u64).collect();
    let mut next = start + initially_sent as u64;
    let mut answered = Vec::new();
    let mut period_tokens = Vec::new();
    for (i, period) in periods.into_iter().enumerate() {
        answered.push(refresh_answer(tokens[i], None));
        period_tokens.push(period.map(|_| {
            let token = next;
            next += 1;
            token
        }));
        if tokens.len() < count {
            tokens.push(next);
            next += 1;
        }
    }
    DrainPlan {
        answers: answered,
        periods: period_tokens,
        next,
    }
}

#[test]
fn refresh_launch_lease_and_restart_guards() {
    use refresh_rules::RULES;
    use Read::{Catalog, EqualState, Path, RefreshEntry as Entry, RefreshTimers, Sends};
    let run = |p: &[Value], a: &[Value]| script("refresh", p, a);
    let answered = |token| refresh_answer(token, None);
    let send = refresh_send;
    let release = [launch(true), hold_refresh(false)];
    let release_effects: Vec<_> = RULES[..4]
        .iter()
        .enumerate()
        .flat_map(|(i, (entry, _, _, hash))| send(i as u64, entry, *hash))
        .collect();
    let first: Vec<_> = RULES[..4].iter().map(|r| r.0).collect();
    let first_then = [due(ARCHIVE), launch(false)];
    let fifth = [&release[..], &[answered(0)]].concat();
    let sixth = [&fifth[..], &[answered(5)]].concat();
    let due_again = [&release[..], &[due(TERMS)]].concat();
    let failed = [&release[..], &[refresh_failed(0)]].concat();
    let retry_due = [&failed[..], &[timer(4)]].concat();
    let retried = [&retry_due[..], &[answered(5)]].concat();
    let plan = drain_plan(RULES.iter().map(|rule| rule.1), 0);
    let quiet = [&[launch(false)][..], &plan.answers].concat();
    let entries: Vec<_> = RULES.iter().map(|rule| rule.0).collect();
    let periods: Vec<_> = RULES.iter().map(|r| (r.0, r.1.is_some())).collect();
    let signals: Vec<_> = RULES.iter().filter(|r| r.2).map(|r| r.0).collect();
    let session = drain_plan(RULES.iter().filter(|r| r.2).map(|r| r.1), plan.next);
    let session_answers = [&[json!("sessionReset")][..], &session.answers].concat();
    let held_mid = [&release[..], &[hold_refresh(true), answered(0)]].concat();
    let expired = [&release[..], &[timer(0)]].concat();
    let held_expiry = [&release[..], &[hold_refresh(true), timer(0)]].concat();
    let lease_only = [&release[..], &(0..50).map(timer).collect::<Vec<_>>()].concat();
    let triggered = [&quiet[..], &[due(APP)]].concat();
    let period_timer = plan.periods[0].unwrap();
    let period_fires = [&triggered[..], &[timer(period_timer)]].concat();
    let rules = || json!(["refreshRules"]);
    let entries_sent = || Sends("/entry");
    check(&[
        effects(34, run(&[], &[due(REACTIONS)]), &[]),
        case!(39,run(&[],&first_then),entries_sent()=>(first.clone())),
        case!(40,run(&[],&[&first_then[..],&plan.answers].concat()),entries_sent()=>(entries.clone())),
        case!(41,run(&[],&[due(ARCHIVE),launch(true)]),entries_sent()=>[]),
        effects(44, run(&[], &[launch(true)]), &[]),
        effects(49, run(&[], &release), &release_effects),
        case!(54,run(&[],&[launch(false)]),entries_sent()=>(first)),
        effects(
            58,
            run(&release, &[answered(0)]),
            &[&[wait(4, HOUR)][..], &send(5, BIRTHDAYS, false)].concat(),
        ),
        effects(
            61,
            run(&fifth, &[answered(5)]),
            &[&[wait(6, BIRTHDAY)][..], &send(7, GLOBAL, false)].concat(),
        ),
        effects(63, run(&sixth, &[answered(7)]), &send(8, ARCHIVE, false)),
        effects(
            66,
            run(&release, &[refresh_answer(3, Some(60000))]),
            &[&[wait(4, 60000)][..], &send(5, BIRTHDAYS, false)].concat(),
        ),
        effects(72, run(&release, &[due(TERMS)]), &[]),
        effects(
            73,
            run(&due_again, &[answered(1)]),
            &[&[wait(4, HOUR)][..], &send(5, TERMS, false)].concat(),
        ),
        effects(
            80,
            run(&release, &[refresh_failed(0)]),
            &[&[wait(4, 200)][..], &send(5, BIRTHDAYS, false)].concat(),
        ),
        effects(82, run(&failed, &[timer(4)]), &[]),
        effects(
            84,
            run(&retry_due, &[answered(5)]),
            &[&[wait(6, BIRTHDAY)][..], &send(7, APP, true)].concat(),
        ),
        effects(
            85,
            run(&retried, &[refresh_failed(7)]),
            &[&[wait(8, 400)][..], &send(9, GLOBAL, false)].concat(),
        ),
        case!(87,run(&retried,&[answered(7)]),Entry(APP,"/failures")=>0),
        case!(90,run(&fifth,&[timer(99)]),EqualState=>true,Path("/effects")=>[]),
        case!(95,run(&[],&quiet),Path("/measure/0")=>0),
        case!(96,run(&[],&quiet),entries_sent()=>(entries.clone())),
        case!(97,run(&[],&quiet),RefreshTimers=>(periods)),
        case!(100,run(&quiet,&[timer(plan.periods[9].unwrap())]),entries_sent()=>[REACTIONS]),
        case!(103,run(&quiet,&[json!("sessionReset")]),entries_sent()=>(signals[..4])),
        case!(104,run(&quiet,&session_answers),entries_sent()=>(signals.clone())),
        case!(109,run(&release,&[hold_refresh(true),answered(0)]),entries_sent()=>[]),
        case!(110,run(&held_mid,&[hold_refresh(false)]),entries_sent()=>[BIRTHDAYS]),
        case!(112,run(&quiet,&[hold_refresh(true),due(APP)]),entries_sent()=>[]),
        case!(113,run(&quiet,&[hold_refresh(true),due(APP),hold_refresh(false)]),entries_sent()=>[APP]),
        case!(117,rules(),Path("/lease")=>(LEASE)),
        effects(122, run(&release, &[timer(0)]), &send(4, BIRTHDAYS, false)),
        case!(123,run(&release,&[timer(0)]),Entry(APP,"/inFlight")=>(t(0))),
        case!(124,run(&release,&[timer(0)]),Entry(APP,"/expired")=>true),
        case!(125,run(&release,&[timer(0)]),Path("/measure")=>[5,4]),
        effects(129, run(&expired, &[answered(0)]), &[wait(5, HOUR)]),
        case!(130,run(&expired,&[answered(0)]),Entry(APP,"/expired")=>false),
        effects(133, run(&expired, &[refresh_failed(0)]), &[wait(5, 200)]),
        case!(134,run(&expired,&[refresh_failed(0)]),Entry(APP,"/expired")=>false),
        case!(138,run(&fifth,&[timer(0)]),EqualState=>true,Path("/effects")=>[]),
        case!(139,run(&expired,&[timer(0)]),EqualState=>true,Path("/effects")=>[]),
        case!(144,run(&expired,&[due(APP),answered(1),answered(2)]),entries_sent()=>[GLOBAL,ARCHIVE]),
        case!(145,run(&expired,&[due(APP),answered(1),answered(2)]),Entry(APP,"/due")=>true),
        case!(149,run(&release,&[hold_refresh(true),timer(0)]),entries_sent()=>[]),
        case!(150,run(&held_expiry,&[hold_refresh(false)]),entries_sent()=>[BIRTHDAYS]),
        case!(161,run(&[],&lease_only),entries_sent()=>(entries)),
        case!(162,run(&[],&lease_only),Path("/measure")=>[50,0]),
        case!(169,run(&quiet,&[due(APP)]),entries_sent()=>[APP]),
        case!(170,run(&quiet,&[due(APP)]),Entry(APP,"/timer")=>(t(period_timer))),
        effects(172, run(&triggered, &[timer(period_timer)]), &[]),
        case!(173,run(&triggered,&[timer(period_timer)]),Entry(APP,"/due")=>true,Entry(APP,"/expired")=>false,Entry(APP,"/timer")=>null),
        case!(176,run(&period_fires,&[answered(plan.next)]),entries_sent()=>[APP]),
        effects(
            177,
            run(&period_fires, &[answered(plan.next)]),
            &[
                &[wait(plan.next + 1, HOUR)][..],
                &send(plan.next + 2, APP, true),
            ]
            .concat(),
        ),
        case!(181,rules(),Catalog("length")=>50),
        case!(182,rules(),Catalog("push")=>(signals)),
        case!(184,rules(),Catalog("hashless")=>(RULES.iter().filter(|r| !r.3).map(|r| r.0).collect::<Vec<_>>())),
        case!(187,rules(),Catalog("noPeriod")=>(RULES.iter().filter(|r| r.1.is_none()).map(|r| r.0).collect::<Vec<_>>())),
    ]);
}

fn next_seed(seed: &mut u64) -> u64 {
    *seed = seed
        .wrapping_mul(6364136223846793005)
        .wrapping_add(1442695040888963407);
    *seed >> 32
}

#[test]
fn seeded_boundaries_and_negative_controls() {
    use Read::{EqualState, Path};
    let mut seed = 0xA21D_7705_FF41_93B3;
    let mut cases = Vec::new();
    for _ in 0..16 {
        let id = 10 + next_seed(&mut seed) % 500;
        let width = 1 + next_seed(&mut seed) % 30;
        let request = next_seed(&mut seed) % 4;
        let delay = 1 + next_seed(&mut seed) % 120_000;
        let amount = 2 + next_seed(&mut seed) % 5;
        let limit = 1 + next_seed(&mut seed) % 4;

        let launch = [launch(false)];
        let arrival = refresh_answer(request, Some(delay));
        let stale = refresh_answer(request + 1000, Some(delay));
        cases.push(effects(
            0,
            script("refresh", &launch, &[arrival]),
            &[&[wait(4, delay)][..], &refresh_send(5, BIRTHDAYS, false)].concat(),
        ));
        cases.push(
            case!(0,script("refresh",&launch,&[stale]),EqualState=>true,Path("/effects")=>[]),
        );

        let entry = up(id, id, id + width);
        let ids = [id + width / 2, id + width];
        let single = history_entry(id, range(id + width, id), 100, &["occupied"]);
        cases.push(case!(0,json!(["closed",entry,ids,null,null,false]),Path("")=>[id,id+width]));
        cases.push(
            case!(0,json!(["closed",single,[],null,null,false]),Path("")=>[id+width+1,id+width]),
        );

        let slot = peer_slot("consumeContents", id);
        let neighbor = peer_slot("consumeContents", id + 1);
        let first = [add(operation(&slot, id, id))];
        let same = operation(&slot, id + width, id + width);
        let other = operation(&neighbor, id + width, id + width);
        cases.push(case!(0,script("outbox",&first,&[add(same.clone())]),Path("/effects")=>[],Path("/state/wanted")=>[same]));
        cases.push(effects(
            0,
            script("outbox", &first, &[add(other.clone())]),
            &[sent(1, other)],
        ));

        let keys: Vec<_> = (id..id + amount).map(|peer| key(peer, None)).collect();
        let shown = [visible(&keys[..1]), visible(&keys)];
        cases.push(effects(
            0,
            script("counters", &shown, &[timer(2)]),
            &[counter_send(3, confirm(&keys))],
        ));
        cases.push(case!(0,script("counters",&shown,&[timer(0)]),Path("/effects")=>[]));

        let mut policy = sched_policy();
        policy["limit"] = json!(limit);
        let pending: Vec<_> = (id..id + 6).map(|k| sched_want(k, width)).collect();
        let setup = json!(["sched", policy, false, [], pending, [sched_at(0, "done")]]);
        let expected = [
            sched_end(id, width, "done"),
            sched_send(limit, id + limit, width),
        ];
        cases.push(effects(0, setup, &expected));
        let wrong_stage = sched_answer(0, json!("committing"), "done");
        cases.push(case!(0,json!(["sched",policy,false,[],pending,[wrong_stage]]),EqualState=>true,Path("/effects")=>[]));
    }
    assert_eq!(cases.len(), 160);
    check(&cases);
}
