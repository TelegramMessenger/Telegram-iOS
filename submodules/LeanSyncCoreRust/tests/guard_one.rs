mod common;

const FRESH: &str = "main;1000;stored:1:-";
const UNSTARTED: &str = "main;1000";
const HELD: &str = "main;1000;stored:1:-;launched;run";
const LAUNCHED: &str = "main;1000;stored:1:-;post:3:launch;run";
const H: &str = "history:want:view:1:10:20:100";
const A: &str = "read:1:10";
const B: &str = "read:2:20";
const OUT: &str = "out:contents:p.1:5:5:0";
const CHAT: &str = "chat:1:0:2000:0";
const VIS: &str = "counter:1";
const CHANNEL: &str = "channel:300:51:60";

fn run(scripts: &[String]) -> Vec<String> {
    common::run(
        "Guardone",
        &scripts.iter().map(String::as_str).collect::<Vec<_>>(),
    )
}

fn observe(base: &str, events: &str, fields: &str) -> String {
    if events.is_empty() {
        format!("{base};show:{fields}")
    } else {
        format!("{base};{events};show:{fields}")
    }
}

fn post(tag: u32, input: &str) -> String {
    format!("post:{tag}:{input}")
}

fn stepped(base: &str, events: &str) -> String {
    format!("{base};{events}")
}

fn check(cases: &[(u32, String, String)]) {
    let test = format!("guard_one::{}", std::thread::current().name().unwrap());
    for line in include_str!("../checks/guards/one.tsv").lines() {
        let row = line.split('\t').collect::<Vec<_>>();
        if row[2] == test && row[3].starts_with("case(") {
            let id = row[1].parse::<u32>().unwrap();
            let matches = cases.iter().filter(|case| case.0 == id).count();
            assert_eq!(matches, 1, "missing or duplicate fixture {id} in {test}");
        }
    }
    for batch in cases.chunks(16) {
        let inputs: Vec<_> = batch.iter().map(|(_, input, _)| input.clone()).collect();
        for ((line, input, expected), actual) in batch.iter().zip(run(&inputs)) {
            assert_eq!(&actual, expected, "guard {line}, {input}");
        }
    }
}

fn case(
    line: u32,
    base: &str,
    script: &str,
    fields: &str,
    expected: impl Into<String>,
) -> (u32, String, String) {
    (line, observe(base, script, fields), expected.into())
}

fn posted(tag: u32) -> String {
    format!("some (One.Head.posted {tag})")
}

fn id(peer: u32) -> String {
    format!("{{ id := {peer} }}")
}
fn token(n: u32) -> String {
    format!("{{ n := {n} }}")
}
fn ids(peers: &[u32]) -> String {
    format!(
        "[{}]",
        peers.iter().copied().map(id).collect::<Vec<_>>().join(", ")
    )
}

fn priority(display: &str) -> String {
    format!("Sync.Input.priority ({display})")
}
fn read(peer: u32, marker: u32) -> String {
    format!("Sync.Input.readState (ReadState.Input.changed {{ peer := {peer}, thread := none }} {marker})")
}
fn reset(peers: &[u32], context: bool) -> String {
    format!(
        "Sync.Input.channels (Channels.Input.resetAsked {} {context})",
        ids(peers)
    )
}
fn account_launch() -> &'static str {
    "Sync.Input.account (Account.Input.launched)"
}
fn array(values: &[String]) -> String {
    format!("[{}]", values.join(", "))
}
fn some(value: &str) -> String {
    format!("some ({value})")
}

fn without_priority(machine: &str) -> Vec<&str> {
    machine
        .split('^')
        .filter(|item| !item.is_empty() && !item.starts_with("Priority."))
        .collect()
}

fn trim_priority_timer(entries: &str) -> Vec<&str> {
    entries
        .trim_matches(['[', ']'])
        .split("), (")
        .map(|s| s.trim_matches(['(', ')']))
        .filter(|s| !s.is_empty() && !s.starts_with("One.Domain.priority,"))
        .collect()
}

#[test]
fn one_routing_guards() {
    let samples = [
        "launch",
        CHANNEL,
        CHAT,
        H,
        "topic:1",
        A,
        OUT,
        "begin",
        "ref:1:1:1",
        VIS,
        "refresh:0",
    ];
    let mut scripts = Vec::new();
    for sample in samples {
        scripts.extend([
            observe(
                FRESH,
                &format!("post:7:{sample};run"),
                "machine,timerIds.*,sansPriority",
            ),
            observe(
                FRESH,
                &format!("raw:{sample}"),
                "machine,timerRequests,sansPriority",
            ),
            observe(FRESH, &format!("post:3:{sample}"), "sync"),
        ]);
    }
    scripts.push(observe(FRESH, "", "sync"));
    let output = run(&scripts);
    for (sample, frames) in samples.into_iter().zip(output.chunks_exact(3)) {
        let actual: Vec<_> = frames[0].split('~').collect();
        let direct: Vec<_> = frames[1].split('~').collect();
        assert_eq!(actual.len(), 3);
        assert_eq!(direct.len(), 3);
        assert_eq!(
            without_priority(actual[0]),
            without_priority(direct[0]),
            "machine effects {sample}"
        );
        assert_eq!(
            trim_priority_timer(actual[1]),
            trim_priority_timer(direct[1]),
            "timer requests {sample}"
        );
        assert_eq!(actual[2], direct[2], "machine state {sample}");
        assert_eq!(
            &frames[2],
            output.last().unwrap(),
            "posting {sample} leaves all machines unchanged"
        );
    }
    assert_ne!(
        output[0], output[3],
        "account launch and channel push route to distinct effects"
    );
    let posted2 = stepped(FRESH, &format!("post:1:{A};post:2:{B}"));
    let first = stepped(&posted2, "run");
    let actual = run(&[
        observe(&first, "", "effects,sync,head"),
        observe(FRESH, &format!("raw:{A}"), "sync"),
        observe(&first, "run", "effects,sync"),
        observe(FRESH, &format!("raw:{A};raw:{B}"), "sync"),
        observe(FRESH, "", "state"),
        observe(FRESH, "run", "state,effects"),
        observe(HELD, "run;show:sync;post:7:ref:1:1:0;run", "sync,effects"),
        observe(FRESH, "show:sync;post:7:ref:1:1:0;run", "sync"),
    ]);
    let first_fields: Vec<_> = actual[0].split('~').collect();
    assert_eq!(first_fields[0].split('^').next_back(), Some("more"));
    assert_eq!(first_fields[1], actual[1]);
    assert_eq!(first_fields[2], posted(2));
    let second_fields: Vec<_> = actual[2].split('~').collect();
    assert!(!second_fields[0].split('^').any(|e| e == "more"));
    assert_eq!(second_fields[1], actual[3]);
    assert_eq!(actual[5], format!("{}~", actual[4]));
    let held: Vec<_> = actual[6].split('~').collect();
    assert_eq!(held[0], held[1]);
    assert_eq!(held[2], "");
    let open: Vec<_> = actual[7].split('~').collect();
    assert_ne!(open[0], open[1]);
    check(&[
        case(64, &posted2, "", "head", posted(1)),
        case(73, FRESH, &post(3, A), "effects", "more"),
        case(
            77,
            FRESH,
            "launched",
            "pending",
            array(&[
                priority("Priority.Input.chainStarted"),
                account_launch().into(),
            ]),
        ),
        case(
            78,
            FRESH,
            "launched;run",
            "head",
            "some (One.Head.launched)",
        ),
    ]);
}

#[test]
fn one_start_guards() {
    let kept = stepped(UNSTARTED, &format!("post:3:{H};post:3:{OUT};post:3:{VIS}"));
    let started = stepped(&kept, "stored:1:-");
    let kept_chat = stepped(UNSTARTED, &post(3, CHAT));
    let ran_a = stepped(UNSTARTED, &format!("post:3:{A};post:3:{B};stored:1:-;run"));
    let results = run(&[
        observe(UNSTARTED,&format!("show:sync;post:3:{H};show:effects;post:3:{OUT};show:effects;post:3:{VIS};show:effects"),"sync,head"),
        observe(&started,"run;run;run","sync,head"),
        observe(UNSTARTED,&format!("raw:{H};raw:{OUT};raw:{VIS}"),"sync"),
        observe(&ran_a,"","sync"),
        observe(FRESH,&format!("raw:{A}"),"sync"),
    ]);
    let kept_fields: Vec<_> = results[0].split('~').collect();
    assert_eq!(kept_fields[0], kept_fields[4]);
    assert_eq!(&kept_fields[1..4], ["readStored", "", ""]);
    assert_eq!(kept_fields[5], "none");
    assert_eq!(results[1], format!("{}~none", results[2]));
    assert_eq!(results[3], results[4]);
    check(&[
        case(115, UNSTARTED, "post:3:launch", "effects", "more"),
        case(119, UNSTARTED, &post(3, CHANNEL), "effects", ""),
        case(
            120,
            UNSTARTED,
            &format!("post:3:{CHANNEL};stored:1:-"),
            "head",
            "none",
        ),
        case(124, &kept, "stored:1:-", "effects", "more"),
        case(129, &kept, "stored:0:-", "head", "none"),
        case(135, &kept_chat, "stored:1:empty", "head", "none"),
        case(136, &kept_chat, "stored:1:1.0.2000.0", "head", posted(3)),
        case(143, &ran_a, &post(9, VIS), "head", posted(9)),
        case(147, "ext", &post(3, A), "head", posted(3)),
        case(148, "ext", &post(3, A), "effects", "more"),
    ]);
}

fn projected_pos(peer: u32, pts: u32) -> String {
    format!("Sync.Input.channels (Channels.Input.pushed (Channels.ChannelGroup.tooLong {} (some {{ pts := 10, invalidated := none }}) true (some {pts})) 60)",id(peer))
}
fn range_history() -> &'static str {
    "{ key := { peer := 1, thread := none, space := 0 }, direction := History.Direction.range 10 20, count := 100, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } }"
}
fn read_key() -> &'static str {
    "{ peer := 1, thread := none }"
}
fn ref_key() -> &'static str {
    "{ peer := 1, kind := Refs.Kind.reply }"
}
fn outbox_entry(kind: &str, peer: u32, first: u32, last: u32) -> String {
    format!("{{ slot := {{ tag := Outbox.Tag.{kind}, key := Outbox.EntryKey.peer {peer} }}, first := {first}, last := {last} }}")
}

#[test]
fn one_coordinator_guards() {
    let pending = stepped(FRESH, "post:3:reset:301:1;run");
    let end = format!("Account.Effect.endChain {} #[]", token(9));
    let paged = "paced:0:8:301.50.10.60,302.60.10.60";
    check(&[
        case(166,FRESH,"post:3:reset:301:1;run","context","true"),
        case(167,&pending,"glueEnded:9","effects",format!("{end}^chainEnded 9 true^readFirstPage some 0")),
        case(169,FRESH,"glueEnded:9","effects",format!("{end}^chainEnded 9 false^readFirstPage some 0")),
        case(171,FRESH,"configExtension;glueEnded:9","effects",format!("{end}^chainEnded 9 false")),
        case(175,FRESH,"glueSettled","effects","channelResetsEnded"),
        case(179,FRESH,"owed:301,302","input",some(&reset(&[301,302],false))),
        case(180,FRESH,"owed:301,302","nextTag","some none"),
        case(182,FRESH,"owed:301,302;run;owed:301,302","input","none"),
        case(183,FRESH,"owed:301,302;run;owed:301,302","effects",""),
        case(186,FRESH,"named:303,303,304:-:1","input",some(&reset(&[303,304],true))),
        case(188,FRESH,"named:303,304:-:0","input",some(&reset(&[303,304],false))),
        case(190,FRESH,"named:-:-:1","input","none"),
        case(198,FRESH,paged,"effects","more"),
        case(199,FRESH,paged,"head","some (One.Head.made (One.Domain.channels))"),
        case(202,FRESH,"post:3:pos:301.50.10.60;run","effects",format!("Channels.Effect.readState {} {}",token(0),id(301))),
        case(197,FRESH,&format!("{paged};show:input;run;show:input;run;show:input;run;show:input;run"),"input",
          [some(&projected_pos(301,50)),some(&projected_pos(302,60)),
           some(&format!("Sync.Input.chatList (ChatList.Input.committed {} (ChatList.CommitResult.applied))",token(0))),
           "none".into(),"none".into()].join("~")),
    ]);
}

#[test]
fn one_chain_guards() {
    let launch_effects = format!("chainStarted^Priority.Effect.hold (Priority.Class.background)^readFirstPage none^Account.Effect.readPollInputs {}^wake (none, some 10000)",token(0));
    let page = stepped(LAUNCHED, "firstPage:-.0.0.30:0");
    check(&[
        case(229, LAUNCHED, "", "effects", launch_effects),
        case(
            231,
            LAUNCHED,
            "",
            "timerIds.priority,timerDetails.priority",
            "[(One.Domain.priority, 0)]~[(0, One.ClockKind.connected, 10000, none)]",
        ),
        case(232, LAUNCHED, "", "chain", "true/1"),
        case(242, &page, "run", "known", "true"),
        case(243, &page, "run;pageEnd:0", "input", "none"),
        case(
            244,
            &page,
            "run;pageEnd:1",
            "input",
            some(&priority("Priority.Input.chainEnded")),
        ),
        case(247, "ext", "firstPage:-.0.0.30:0", "input", "none"),
    ]);
    let effects = run(&[observe(LAUNCHED, "inChain:0;prescan:5", "effects")]);
    let effects: Vec<_> = effects[0].split('^').collect();
    assert!(effects.contains(&"chainStarted"));
    assert!(effects
        .first()
        .is_some_and(|e| !e.is_empty() && *e != "chainStarted"));
}

#[test]
fn one_ranking_guards() {
    check(&[
        (
            212,
            "rank;-.0.0.30,302.0.0.20;301;301.0.0.0.25;2".into(),
            "[301]".into(),
        ),
        (
            213,
            "rank;-.0.0.30,302.0.0.20;303;303.0.0.0.10;2".into(),
            "[302]".into(),
        ),
        (
            214,
            "rank;-.0.0.30,302.0.0.20;304;-;2".into(),
            "[302, 304]".into(),
        ),
        (
            216,
            "rank;-.0.0.30,302.0.0.20;302;302.0.0.0.40;1".into(),
            "[302]".into(),
        ),
        (
            217,
            "rank;-.1.65535.1,302.0.0.20;301;301.0.0.0.1000;1".into(),
            "[]".into(),
        ),
        (
            221,
            "rank;-.0.0.30,302.0.0.20;301;301.1.0.0.25;2".into(),
            "[]".into(),
        ),
        (
            222,
            "rank;-.0.0.30,301.0.0.25,302.0.0.20;301;301.1.0.0.25;3".into(),
            "[302]".into(),
        ),
        (
            223,
            "rank;-.0.0.30,302.0.0.20;301,303;301.1.0.0.40,303.0.0.0.35;3".into(),
            "[303]".into(),
        ),
        (
            224,
            "rank;-.0.0.30,301.0.0.25;301;301.0.0.0.25;2".into(),
            "[301]".into(),
        ),
    ]);
}

fn random(seed: &mut u64) -> u32 {
    *seed = seed
        .wrapping_mul(6364136223846793005)
        .wrapping_add(1442695040888963407);
    (*seed >> 32) as u32
}

#[test]
fn seeded_rank_cutoffs_keep_unranked_and_skip_committed_tops() {
    let mut seed = 0x5eeda11;
    let mut cases = Vec::new();
    for index in 0..48 {
        let a = 4 * (random(&mut seed) % 17);
        let b = 4 * (random(&mut seed) % 17) + 1;
        let c = 4 * (random(&mut seed) % 17) + 2;
        let d = 4 * (random(&mut seed) % 17) + 3;
        let cap = (random(&mut seed) % 5) as usize;
        let a_stored = random(&mut seed) % 2 == 0;
        let b_stored = random(&mut seed) % 2 == 0;
        let mut ranks = [
            (100, a, !a_stored),
            (101, b, !b_stored),
            (102, c, true),
            (0, d, false),
        ];
        ranks.sort_by_key(|entry| std::cmp::Reverse(entry.1));
        let mut expected: Vec<_> = ranks[..cap]
            .iter()
            .filter(|entry| entry.2)
            .map(|entry| entry.0)
            .collect();
        expected.push(103);
        cases.push((
            index,
            format!(
                "rank;102.0.0.{c},-.0.0.{d};100,101,103;100.{}.0.0.{a},101.{}.0.0.{b};{cap}",
                u8::from(a_stored),
                u8::from(b_stored)
            ),
            format!("{expected:?}"),
        ));
    }
    check(&cases);
}

fn effects_only(text: &str, filter: impl Fn(&str) -> bool) -> Vec<&str> {
    text.split('^')
        .filter(|s| !s.is_empty() && filter(s))
        .collect()
}

#[test]
fn one_hold_guards() {
    let preload = "post:3:history:want:preload:1:10:20:100";
    let validate = "post:3:validate:1:10";
    let pull = "post:3:out:contents:p.1:5:5:1";
    let invisible = "post:3:ref:1:1:0";
    let stickers = "post:3:out:stickers:p.0:1:1:0";
    let released = stepped(
        HELD,
        &format!("{preload};{validate};{invisible};{pull};priorityHeld:0;priorityGlue:0"),
    );
    let waiting = stepped(&released, stickers);
    check(&[
        case(262, HELD, "", "held", "true"),
        case(
            265,
            HELD,
            preload,
            "history",
            format!("[(History.Source.preload, {})]", range_history()),
        ),
        case(266, HELD, &post(3, H), "hasNext", "true"),
        case(267, HELD, validate, "read", format!("[{}]", read_key())),
        case(268, HELD, &post(3, A), "hasNext", "true"),
        case(269, HELD, pull, "outboxCount", "1"),
        case(271, HELD, &post(3, OUT), "hasNext", "true"),
        case(272, HELD, stickers, "outboxCount", "1"),
        case(274, HELD, invisible, "refs", format!("[{}]", ref_key())),
        case(285, &released, "", "held", "false"),
        case(286, &released, "", "history,outboxCount", "[]~0"),
        case(
            289,
            HELD,
            &format!("{preload};post:3:history:drop:preload:1:10:20:100"),
            "history",
            "[]",
        ),
        case(
            290,
            HELD,
            &format!("{preload};post:3:history:drop:view:1:10:20:100"),
            "historyCount",
            "1",
        ),
        case(
            292,
            HELD,
            &format!("{pull};post:3:outDrop:contents:p.1"),
            "outboxCount",
            "0",
        ),
        case(
            293,
            HELD,
            &format!("{invisible};post:3:refDrop:1"),
            "refs",
            "[]",
        ),
        case(
            294,
            HELD,
            &format!("{preload};{preload}"),
            "historyCount",
            "1",
        ),
        case(297, FRESH, validate, "read", format!("[{}]", read_key())),
        case(298, FRESH, preload, "history", "[]"),
        case(300, "ext", validate, "read", "[]"),
        case(304, &waiting, "", "idleCount", "1"),
    ]);
    let output = run(&[
        observe(HELD, &format!("show:sync;{preload}"), "sync"),
        observe(&released, "", "effects"),
        observe(&waiting, "glueIdle", "effects"),
        observe(HELD, "glueRead:0:301", "effects,readsCount"),
    ]);
    let (before, after) = output[0].split_once('~').unwrap();
    assert_eq!(before, after);
    assert_eq!(
        effects_only(&output[1], |effect| effect.starts_with("One.Reoffer.")
            || effect.starts_with("released ")),
        [
            format!(
                "One.Reoffer.history (History.Source.preload) {}",
                range_history()
            ),
            format!("One.Reoffer.readState {}", read_key()),
            format!("One.Reoffer.refs {}", ref_key()),
            format!(
                "One.Reoffer.outbox {} true",
                outbox_entry("consumeContents", 1, 5, 5)
            ),
            "released false".to_owned()
        ]
    );
    assert_eq!(
        effects_only(&output[2], |effect| effect.starts_with("One.Reoffer.")),
        [format!(
            "One.Reoffer.outbox {} false",
            outbox_entry("installedStickers", 0, 1, 1)
        )]
    );
    let (effects, kept) = output[3].split_once('~').unwrap();
    assert!(
        effects == format!("Channels.Effect.readState {} {}", token(0), id(301)) || kept == "1"
    );
}

fn fired(domain: &str, t: u32) -> String {
    let mut name = domain.to_owned();
    name.get_mut(..1).unwrap().make_ascii_uppercase();
    format!("Sync.Input.{domain} ({name}.Input.timerFired {})", token(t))
}

fn refresh_held(held: bool) -> String {
    format!("Sync.Input.refresh (Refresh.Input.held {held})")
}

#[test]
fn one_timer_guards() {
    let capped = stepped(FRESH, "at:1000:500:0:post:7:begin;at:1000:500:0:run");
    let cap_fired = stepped(&capped, "at:99999999:10500:0:wake");
    let refresh = stepped(
        FRESH,
        "at:1000:500:50000:post:7:refresh:0;at:1000:500:50000:run",
    );
    let retry = stepped(
        &refresh,
        "at:2000:600:51000:post:7:refreshFail:0;at:2000:600:51000:run",
    );
    let host_refresh = stepped(FRESH, "refreshEnabled;launched");
    let periods = stepped(
        &host_refresh,
        "seedTimer:refresh:4:7200:up:57200;seedTimer:refresh:3:7200:up:50500",
    );
    let foreground = stepped(&periods, "at:1100:0:56500:foreground");
    let resume = stepped(&host_refresh, "launchHold:0;at:1100:300:0:foreground");
    let resume_end = stepped(&resume, "at:999999:10300:0:wake");
    let draft = stepped(
        FRESH,
        "at:1000:0:0:post:7:out:drafts:t.1:5:5:0;at:1000:0:0:run",
    );
    let draft_slot = "{ tag := Outbox.Tag.drafts, key := Outbox.EntryKey.thread 1 none }";
    let flushed = stepped(&draft, "at:1010:0:0:flush:drafts:t.1");
    let history_timer = stepped(FRESH, "seedTimer:history:8:100:up:-");
    check(&[
        case(333,&capped,"","timerRequests","[]"),
        case(334,&capped,"","timerDetails.priority","[(0, One.ClockKind.connected, 10500, none)]"),
        case(335,&capped,"","holdStart","500"),
        case(337,&capped,"","wakes","[(none, some 10500)]"),
        case(338,&capped,"at:2000:600:0:wake","wakes","[]"),
        case(340,&capped,"at:99999999:10499:88888888:wake","fired","[]"),
        case(343,&cap_fired,"","fired","[0]"),
        case(348,&refresh,"","timerRequests","[]"),
        case(349,&refresh,"","refreshSends","[0, 1, 2, 3]"),
        case(350,&refresh,"","timerDetails.refresh","[(0, One.ClockKind.connected, 30500, none), (1, One.ClockKind.connected, 30500, none), (2, One.ClockKind.connected, 30500, none), (3, One.ClockKind.connected, 30500, none)]"),
        case(353,&refresh,"at:3601000:10500:0:wake","fired","[]"),
        case(354,&refresh,"at:3601000:30499:0:wake","fired","[]"),
        case(355,&refresh,"at:3601000:30500:0:wake","fired","[0, 1, 2, 3]"),
        case(359,&retry,"","wakeAt","(some 2200, some 30500)"),
        case(360,&retry,"","wakes","[(some 2200, some 30500)]"),
        case(362,&retry,"at:2199:600:51000:wake","fired","[]"),
        case(363,&retry,"at:2200:600:51000:wake","fired","[4]"),
        case(365,"main;2;stored:1:-","post:7:refresh:0;run","timerDues.*","[60, 60, 60, 60]"),
        case(367,FRESH,"seedTimer:history:8:300:up:-;seedTimer:history:7:200:up:-;at:2000:0:0:wake","fired","[7, 8]"),
        case(372,&host_refresh,"","refreshLaunched","true"),
        case(375,&foreground,"","fired","[3]"),
        case(376,&foreground,"","refreshInputs",array(&[refresh_held(true),fired("refresh",3)])),
        case(377,&foreground,"","timerDue.refresh.4","some 1800"),
        case(378,&host_refresh,"seedTimer:refresh:4:7200:up:50000;seedTimer:refresh:3:7200:up:50400;at:1100:0:56500:foreground","fired","[3, 4]"),
        case(384,&periods,"at:8000:0:56500:foreground","refreshInputs",array(&[refresh_held(true),fired("refresh",3),fired("refresh",4)])),
        case(388,&periods,"at:1100:0:10:foreground","fired","[]"),
        case(389,&periods,"at:1100:0:10:foreground","timerDues.refresh","[7200, 7200]"),
        case(393,&resume,"","resume","true/some 10300"),
        case(394,&resume,"at:999999:10299:0:wake","resume","true/some 10300"),
        case(396,&resume_end,"","resume","false/none"),
        case(397,&resume_end,"","lastRefresh",some(&refresh_held(false))),
        case(398,&resume,"release:0","resume","false/none"),
        case(403,&draft,"","timerRequests","[]"),
        case(404,&draft,"","slots",format!("[{draft_slot}]")),
        case(406,&draft,"show:slotTokens;at:1010:0:0:flush:drafts:t.1","fired","[0]~[0]"),
        case(407,&flushed,"","delays,timerCount.outbox","[]~0"),
        case(409,&flushed,"run;at:99999:0:0:wake","fired","[]"),
        case(412,&history_timer,"at:2000:0:0:pageEnd:0","pending",array(&[priority("Priority.Input.chainEnded"),fired("history",8)])),
        case(414,&history_timer,&format!("at:2000:0:0:post:1:{A}"),"pending",array(&[read(1,10),fired("history",8)])),
        case(417,FRESH,&format!("post:1:{A};post:2:{B};seedTimer:history:8:100:up:-;at:2000:0:0:run"),"pending",array(&[read(2,20),fired("history",8)])),
        case(420,FRESH,"seedTimer:history:8:300:up:-;at:2000:0:0:wake","head",format!("some (One.Head.fired (One.Domain.history) {})",token(8))),
        case(477,&capped,"","timerRequests","[]"),
    ]);
    let actual = run(&[
        observe(&cap_fired, "at:99999999:10500:0:run", "effects"),
        observe(&retry, "", "firstUpTimer.refresh"),
        observe(&flushed, "at:1010:0:0:run", "effects"),
    ]);
    assert!(actual[0].split('^').any(|effect| effect == "released true"));
    assert_eq!(actual[1], "some (4, 2200, some 51200)");
    let entry = format!("{{ slot := {draft_slot}, first := 5, last := 5 }}");
    assert!(actual[2]
        .split('^')
        .any(|effect| effect == format!("Outbox.Effect.send {} {entry}", token(1))));
}

#[test]
fn one_page_progress_guards() {
    let read_page = stepped(
        LAUNCHED,
        "post:7:end;run;post:9:reset:301:0;firstPage:301.0.0.20:0",
    );
    let page = stepped(LAUNCHED, "firstPage:301.0.0.20:0;run");
    let sd4 = stepped(&page, "named:302:302.0.0.0.99:1;run;run;run");
    let nd4 = stepped(&page, "post:9:reset:301:0;run;run;run;pageEnd:1;run;run");
    let rl2 = stepped(
        FRESH,
        "post:7:launch;run;at:999999:10000:0:wake;run;run;run",
    );
    let failed = stepped(LAUNCHED, "post:7:poll:0:100:0:0:0;run;post:7:fail:1;run");
    check(&[
        case(
            428,
            &read_page,
            "run",
            "pending",
            array(&[priority(&format!(
                "Priority.Input.firstPage {} false []",
                ids(&[301])
            ))]),
        ),
        case(430, &read_page, "run;run", "priPending", "[301]"),
        case(440, &sd4, "", "priPage,page", "[302, 301]~[302, 301]"),
        case(
            443,
            &sd4,
            "show:work;post:5:pending:-;run",
            "priPending",
            "[302]~[302]",
        ),
        case(
            450,
            &nd4,
            "",
            "committed,phase",
            "true~Priority.Status.catchingUp",
        ),
        case(
            451,
            &nd4,
            "named:302:302.0.0.0.99:1;run;run;run",
            "page,priPage",
            "[302, 301]~[302, 301]",
        ),
        case(453, LAUNCHED, "firstPage:301.0.0.20:1;run", "hole", "true"),
        case(460, &rl2, "", "held", "false"),
        case(
            461,
            &rl2,
            "at:999999:10000:0:launched;run;run;run;run;run",
            "held,priHeld,timerCount.priority",
            "true~true~1",
        ),
        case(475, &failed, "", "timerCount.account", "1"),
    ]);
    let output = run(&[
        observe(&read_page, "run;run", "effects"),
        observe(&sd4, "pageEnd:1;run", "effects"),
        observe(&failed, "", "effects"),
    ]);
    let current = "Priority.Effect.status (Priority.Status.chatListCurrent)";
    for effects in &output[..2] {
        assert!(!effects.split('^').any(|effect| effect == current));
    }
    assert!(output[2]
        .split('^')
        .any(|effect| effect == format!("Account.Effect.startTimer {} 200", token(2))));
}

#[test]
fn seeded_due_timer_order_uses_deadline_then_insertion_order() {
    let mut seed = 0x51acced;
    let mut cases = Vec::new();
    for scenario in 0..48 {
        let mut timers = (0..5)
            .map(|token| (10 + random(&mut seed) % 5, token))
            .collect::<Vec<_>>();
        let cutoff = 10 + random(&mut seed) % 5;
        let seed_inputs: Vec<_> = timers
            .iter()
            .map(|(deadline, token)| format!("seedTimer:history:{token}:{deadline}:up:-"))
            .collect();
        timers.sort_unstable();
        let fired: Vec<_> = timers
            .into_iter()
            .filter(|entry| entry.0 <= cutoff)
            .map(|entry| entry.1)
            .collect();
        let input = format!("{};at:{cutoff}:0:0:wake", seed_inputs.join(";"));
        cases.push(case(scenario, FRESH, &input, "fired", format!("{fired:?}")));
    }
    check(&cases);
}

#[test]
fn priority_hold_guards() {
    let seed = "1.read.4.1,2.read.5.0,3.view.6,4.poll.1";
    let mut checks = vec![
        (
            82,
            format!("priorityRead;pending;{seed};1,2,3,4,5"),
            "[1, 2]".into(),
        ),
        (
            83,
            format!("priorityRead;reset;{seed};4.1"),
            "some { id := 1 }".into(),
        ),
        (84, format!("priorityRead;reset;{seed};5.2"), "none".into()),
        (
            85,
            format!("priorityRead;hold;{seed};4.1;begin"),
            "true".into(),
        ),
        (
            86,
            format!("priorityRead;hold;{seed};4.1;begin+seedPage:1"),
            "false".into(),
        ),
        (
            87,
            format!("priorityRead;hold;{seed};4.1;begin+page:1,2:0:2+end+pending:-"),
            "false".into(),
        ),
        (100, "outHeld;out:contents:p.1:1:1:0".into(), "false".into()),
        (103, "outHeld;out:gifs:g:1:1:1".into(), "true".into()),
        (104, "outHeld;out:gifs:g:1:1:0".into(), "false".into()),
        (105, "outHeld;out:stickers:g:1:1:0".into(), "true".into()),
        (106, "outHeld;out:stories:p.1:1:1:0".into(), "true".into()),
        (107, "outHeld;out:pinned:f.0:1:1:0".into(), "false".into()),
        (
            98,
            "readHeld;classified;read:1:5;validate:2:3".into(),
            "true".into(),
        ),
        (99, "tagBackground;stories".into(), "true".into()),
        (99, "outHeld;out:stories:p.1:1:1:0".into(), "true".into()),
        (108, "entryHeld;filters;1".into(), "true".into()),
        (108, "entryHeld;filters;0".into(), "false".into()),
        (
            109,
            "historyClass;preload".into(),
            "Priority.Class.background".into(),
        ),
        (
            109,
            "historyClass;validation".into(),
            "Priority.Class.visible".into(),
        ),
    ];
    for source in ["view", "opener", "thread", "sparse"] {
        checks.push((
            110,
            format!("historyClass;{source}"),
            "Priority.Class.visible".into(),
        ));
    }
    checks.push((0, format!("priorityRead;reset;{seed};5.1"), "none".into()));
    check(&checks);

    let scripts = [
        "readHeld;initial;read:1:5;validate:2:3",
        "readHeld;1;read:1:5;validate:2:3",
        "readHeld;0;read:1:5;validate:2:3",
        "readHeld;raw;read:1:5;validate:2:3",
        "readHeld;1;read:1:5;read:2:3",
        "readHeld;raw;read:1:5;read:2:3",
    ]
    .map(str::to_owned);
    let observed = run(&scripts);
    assert_eq!(
        observed[1],
        format!("{{ state := {}, effects := #[] }}", observed[0])
    );
    assert_eq!(observed[4], observed[5]);
    assert_eq!(observed[2], observed[3]);
    assert_ne!(observed[1], observed[2]);
}
