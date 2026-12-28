mod common;
#[path = "common/guard_rng.rs"]
mod guard_rng;
use guard_rng::draw;
use serde_json::{json, Value};

const CHAT: &str = "chats 100 dialog:1:10 dialog:2:30 dialog:3:20 dialog:4:40 launch";
const TOPIC:&str="topics 100 topic:1:1:10:0 topic:1:2:30:0 topic:1:3:20:0 topic:2:4:40:0 topic:2:5:15:0 topic:3:6:5:0 topic:4:7:6:0 launch";
fn array(x: &Value) -> &[Value] {
    x.as_array().unwrap()
}
fn n(x: &Value) -> u64 {
    x.as_u64().unwrap()
}
fn key(x: &[Value]) -> [u64; 3] {
    [n(&x[0]), n(&x[1]), n(&x[2])]
}
fn chat_covered(w: &Value) -> bool {
    array(&w["dialogs"]).iter().all(|d| {
        array(&w["included"]).contains(&d[0])
            || array(&w["listed"]).contains(&d[0])
            || array(&w["holes"])
                .iter()
                .any(|h| key(array(h)) == [0; 3] || key(array(h)) > key(array(&d[1])))
    })
}
fn chat_synced(w: &Value) -> bool {
    array(&w["holes"]).is_empty() && chat_covered(w)
}
fn boundary(w: &Value, p: u64) -> Option<&Value> {
    array(&w["boundaries"]).iter().find(|b| b[0] == p)
}
fn has(w: &Value, field: &str, t: &Value) -> bool {
    array(&w[field])
        .iter()
        .any(|s| s[0] == t[0] && s[1] == t[1])
}
fn topic_covered(w: &Value) -> bool {
    array(&w["server"]).iter().all(|t| {
        has(w, "stored", t)
            || match boundary(w, n(&t[0])) {
                None => true,
                Some(b) => match n(&b[1]) {
                    0 => true,
                    1 => false,
                    2 => key(&array(b)[2..]) > key(&array(t)[2..]),
                    _ => panic!(),
                },
            }
    })
}
fn synced(w: &Value, p: u64) -> bool {
    boundary(w, p).is_some_and(|b| b[1] == 1)
        && array(&w["server"])
            .iter()
            .all(|t| t[0] != p || has(w, "stored", t))
}
fn clean(w: &Value, p: u64) -> bool {
    array(&w["stored"])
        .iter()
        .all(|t| t[0] != p || has(w, "server", t))
}
fn monotone(a: &Value, b: &Value) -> bool {
    array(&a["stored"]).iter().all(|t| {
        array(&b["stored"])
            .iter()
            .find(|s| s[0] == t[0] && s[1] == t[1])
            .is_none_or(|v| n(&v[5]) >= n(&t[5]))
    })
}
fn schedule(start: &str, cmd: &str) -> String {
    let mut steps = vec![start.to_owned()];
    for token in cmd.split(' ') {
        if let Some(limit) = token.strip_prefix('q') {
            let more = if start == TOPIC { ":confirm" } else { "" };
            steps.push(format!(
                "settle:{limit}:unwant:want:deliver:perform:answer{more}:fire"
            ));
        } else {
            steps.push(token.to_owned());
        }
    }
    steps.join(" ")
}
fn direct(start: &str, name: &str, total: usize) {
    let cases = include_str!("../checks/guards/lists.tsv")
        .lines()
        .map(|l| l.split('\t').collect::<Vec<_>>())
        .filter(|r| r[2].ends_with(name))
        .collect::<Vec<_>>();
    assert_eq!(cases.len(), total);
    let scripts = cases
        .iter()
        .map(|r| schedule(start, r[3]))
        .collect::<Vec<_>>();
    let args = scripts.iter().map(String::as_str).collect::<Vec<_>>();
    for (row, result) in cases.iter().zip(common::run("GuardLists", &args)) {
        let frames: Vec<Value> = serde_json::from_str(&result).unwrap();
        let w = &frames[0];
        let stored = || array(&w["stored"]);
        match row[4] {
            "synced" => assert!(chat_synced(w)),
            "included 4 2 3 1" => assert_eq!(w["included"], json!([4, 2, 3, 1])),
            "top hole" => assert_eq!(w["holes"], json!([[0, 0, 0]])),
            "no requests" => assert_eq!(w["requests"], 0),
            "answered 1" => assert_eq!(w["answered"], 1),
            "included 4" => assert_eq!(w["included"], json!([4])),
            "hole 40 40 4" => assert_eq!(w["holes"], json!([[40, 40, 4]])),
            "reset store" => assert_eq!(
                json!([w["holes"], w["included"], w["listed"]]),
                json!([[[0, 0, 0]], [], []])
            ),
            "timer 1" => assert_eq!(w["timers"], 1),
            "synced 1" => assert!(synced(w, 1)),
            "threads 2 3 1" => assert_eq!(
                stored().iter().map(|x| n(&x[1])).collect::<Vec<_>>(),
                [2, 3, 1]
            ),
            "top 2" => assert!(boundary(w, 2).is_none_or(|b| b[1] == 0)),
            "no requests empty store" => assert_eq!(
                json!([w["requests"], w["boundaries"], w["stored"]]),
                json!([0, [], []])
            ),
            "clean synced 1" => assert!(synced(w, 1) && clean(w, 1)),
            "contains 1" => assert!(stored().iter().any(|t| t[1] == 1)),
            "read 2 7" => assert_eq!(
                stored().iter().find(|t| t[0] == 1 && t[1] == 2).unwrap()[5],
                7
            ),
            "empty topics" => assert!(stored().is_empty()),
            "timer 1 contains 9" => assert!(w["timers"] == 1 && stored().iter().any(|t| t[1] == 9)),
            "three requests no effects" => assert!(w["requests"] == 3 && w["effects"] == 0),
            "all synced" => assert!((1..=4).all(|p| synced(w, p))),
            _ => panic!("unknown case"),
        }
    }
}

fn script(topic: bool, mut seed: u64) -> String {
    let mut commands = Vec::new();
    for _ in 0..60 {
        commands.push("snap".to_owned());
        let kind = draw(&mut seed) % if topic { 18 } else { 12 };
        let i = draw(&mut seed) % 4;
        let p = i % 2 + 1;
        let id = i + 1;
        commands.push(match (topic, kind) {
            (_, 0) => "kill".into(),
            (_, 1) => "launch".into(),
            (_, 2) => "reset".into(),
            (false, 3) => format!("move:{id}"),
            (false, 4) | (true, 7) => format!("fail:{i}"),
            (false, 5) => "toggle".into(),
            (false, 6) | (true, 10) => format!("answer:{i}"),
            (false, 7) | (true, 12) => format!("perform:{i}"),
            (false, 8) | (true, 13) => format!("deliver:{i}"),
            (false, 9) | (true, 14) => format!("fire:{i}"),
            (false, 10) => "want".into(),
            (false, 11) | (true, 16) => "unwant".into(),
            (true, 3) => format!("move:{p}:{id}"),
            (true, 4) => format!("create:{p}:{}", i + 20),
            (true, 5) => format!("delete:{p}:{id}"),
            (true, 6) => format!("read:1:{id}"),
            (true, 8) => format!("failConfirm:{i}"),
            (true, 9) => format!("toggle:{id}"),
            (true, 11) => format!("confirm:{i}"),
            (true, 15) => format!("want:{id}"),
            (true, 17) => "perform:0".into(),
            _ => unreachable!(),
        });
    }
    commands.push(
        if topic {
            "snap launch clear view:1:2:3:4 q900"
        } else {
            "snap launch view q400"
        }
        .to_owned(),
    );
    schedule(if topic { TOPIC } else { CHAT }, &commands.join(" "))
}

fn sessions(topic: bool) {
    for start in (1..=300).step_by(25) {
        let scripts = (start..start + 25)
            .map(|seed| script(topic, seed))
            .collect::<Vec<_>>();
        let args = scripts.iter().map(String::as_str).collect::<Vec<_>>();
        for (i, result) in common::run("GuardLists", &args).iter().enumerate() {
            let rows: Vec<Value> = serde_json::from_str(result).unwrap();
            let seed = start + i as u64;
            assert_eq!(rows.len(), 62);
            if topic {
                assert!(rows.iter().all(topic_covered), "seed {seed}");
                assert!(
                    rows[..61]
                        .windows(2)
                        .all(|pair| monotone(&pair[0], &pair[1])),
                    "seed {seed}"
                );
                assert!(
                    (1..=4).all(|p| synced(&rows[61], p) && clean(&rows[61], p)),
                    "seed {seed}"
                );
            } else {
                assert!(rows.iter().all(chat_covered), "seed {seed}");
                assert!(chat_synced(&rows[61]), "seed {seed}");
            }
        }
    }
}

#[test]
fn chat_cases() {
    direct(CHAT, "chat_cases", 12)
}
#[test]
fn topic_cases() {
    direct(TOPIC, "topic_cases", 16)
}
#[test]
fn chat_sessions() {
    sessions(false)
}
#[test]
fn topic_sessions() {
    sessions(true)
}

#[test]
fn missing_rows_and_lowered_reads_fail() {
    let chat = json!({"dialogs":[[1,[1,1,1]]],"holes":[[1,1,1]],"included":[],"listed":[]});
    assert!(!chat_covered(&chat));
    let topic = json!({"server":[[1,2,4,4,2,1]],"stored":[],"boundaries":[[1,2,4,4,2]]});
    assert!(!topic_covered(&topic));
    assert!(!monotone(
        &json!({"stored":[[1,2,4,4,2,7]]}),
        &json!({"stored":[[1,2,4,4,2,6]]})
    ));
}
