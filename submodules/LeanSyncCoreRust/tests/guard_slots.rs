mod common;
#[path = "common/guard_rng.rs"]
mod guard_rng;
use guard_rng::draw;
use serde_json::{json, Value};

const REFS: &str = "refs 1:r,2:r,3:s,0:e,4:r launch";
const READS: &str = "read 1:-:5:20:5,2:-:3:9:3,1:7:0:4:0,3:-:8:8:8,4:-:1:30:1 launch";
const BEHIND: &str = "read 4:-:1:30:9:validate launch";

fn n(v: &Value) -> u64 {
    v.as_u64().unwrap()
}
fn chat(w: &Value, i: usize) -> &Value {
    &w["chats"][i]
}
fn chats(w: &Value) -> &[Value] {
    w["chats"].as_array().unwrap()
}
fn marks(c: &Value, refs: bool) -> (u64, u64) {
    if refs {
        (n(&c["gen"]), n(&c["settled"]))
    } else {
        (n(&c["localMark"]), n(&c["server"]))
    }
}
fn valid(w: &Value, refs: bool) -> bool {
    chats(w).iter().all(|c| {
        let (a, b) = marks(c, refs);
        if refs {
            (a <= b || !c["pending"].is_null())
                && c["targets"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .all(|t| t["deleted"] == false || t["stored"].is_null())
        } else {
            a <= b || c["pending"] == "push"
        }
    })
}
fn synced(w: &Value, refs: bool) -> bool {
    chats(w).iter().all(|c| {
        let (a, b) = marks(c, refs);
        a <= b && c["pending"].is_null()
    })
}
fn quiet(w: &Value, refs: bool) -> bool {
    let empty = if refs { json!(0) } else { json!([]) };
    w["timers"] == 0 && w["requests"] == 0 && w["effects"] == empty && w["inbox"] == empty
}
fn monotone(x: &Value, y: &Value, refs: bool) -> bool {
    chats(x).len() == chats(y).len()
        && chats(x).iter().all(|a| {
            let (s, t) = marks(a, refs);
            chats(y)
                .iter()
                .find(|b| b["key"] == a["key"])
                .is_some_and(|b| {
                    let (u, v) = marks(b, refs);
                    u >= s && v >= t
                })
        })
}
fn script(cmd: &str, refs: bool) -> String {
    let mut s = if refs { REFS } else { READS }.to_owned();
    for c in cmd.split(' ') {
        if c == "behind" {
            s = BEHIND.to_owned();
            continue;
        }
        s.push(' ');
        if let Some(limit) = c.strip_prefix('q') {
            s.push_str(&format!("settle:{limit}:want:deliver:perform:answer:fire"))
        } else {
            s.push_str(c)
        }
    }
    s
}
fn direct(refs: bool, name: &str, count: usize) {
    let cases = include_str!("../checks/guards/slots.tsv")
        .lines()
        .map(|l| l.split('\t').collect::<Vec<_>>())
        .filter(|r| r[2].ends_with(name))
        .collect::<Vec<_>>();
    assert_eq!(cases.len(), count);
    let scripts = cases.iter().map(|r| script(r[3], refs)).collect::<Vec<_>>();
    let args = scripts.iter().map(String::as_str).collect::<Vec<_>>();
    for (row, output) in cases.iter().zip(common::run("GuardSlots", &args)) {
        let frames: Vec<Value> = serde_json::from_str(&output).unwrap();
        let w = frames.last().unwrap();
        for part in row[4].split(' ') {
            let fields = part.split(':').collect::<Vec<_>>();
            let i = || fields[1].parse::<usize>().unwrap();
            let value = || fields[2].parse::<u64>().unwrap();
            let lookup = || {
                chat(w, 0)["targets"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .find(|t| t["id"] == i())
                    .map(|t| &t["stored"])
            };
            match fields[0] {
                "server" => assert_eq!(chat(w, i())["server"], value(), "{row:?}"),
                "local" => assert_eq!(chat(w, i())["localMark"], value(), "{row:?}"),
                "push" => assert_eq!(chat(w, i())["pending"], "push"),
                "settled" => assert!(chat(w, i())["pending"].is_null()),
                "send_push" => assert_eq!(
                    w["effects"],
                    json!([[1,{"peer":i(),"thread":null},value()]])
                ),
                "superseded" => assert_eq!(w["inbox"], json!([[1, "superseded"]])),
                "timer" => assert_eq!(w["timers"], 1),
                "prior_timer" => assert_eq!(frames[0]["timers"], 1),
                "previous_empty" => assert_eq!(frames[0]["requests"], 0),
                "unchanged" => {
                    assert_eq!(frames.len(), 2);
                    assert_eq!(frames[0]["chats"], w["chats"]);
                }
                "no_requests" => assert_eq!(w["requests"], 0),
                "three" => {
                    assert_eq!(w["requests"], 3);
                    assert_eq!(w["effects"], if refs { json!(0) } else { json!([]) });
                }
                "stored" => assert_eq!(lookup().unwrap(), &json!(value())),
                "missing" => assert!(lookup().is_none_or(Value::is_null)),
                "synced" => assert!(synced(w, refs), "{row:?}"),
                "quiet" => assert!(quiet(w, refs)),
                _ => panic!(),
            }
        }
    }
}
fn random(refs: bool, mut seed: u64) -> String {
    let mut inputs = Vec::new();
    for _ in 0..60 {
        inputs.push("snap".to_owned());
        let k = draw(&mut seed) % if refs { 26 } else { 24 };
        let i = draw(&mut seed) % 5;
        inputs.push(match (refs, k) {
            (_, 0) => "kill".into(),
            (_, 1) => "launch".into(),
            (false, 2) => "reset".into(),
            (false, 3 | 4) => format!("localPlus:{i}:{}", 1 + i % 2),
            (false, 5) => format!("remotePlus:{i}:{}:{}", 1 + i % 3, 1 - i % 2),
            (false, 6) => format!("arrive:{i}"),
            (false, 7) => format!("validate:{i}"),
            (true, 2 | 3) => format!("next:{i}:1:{}:{}", u8::from(i % 3 != 0), 1 - i % 2),
            (true, 4..=7) => format!(
                "{}:{i}:{}:2",
                ["delete", "edit", "app", "elsewhere"][k as usize - 4],
                i % 3
            ),
            (true, 23) => format!("refuse:{i}"),
            (_, 8 | 9) => format!("fail:{i}"),
            (_, 10 | 11) => format!("answer:{i}"),
            (_, 12..=14) => format!("perform:{i}"),
            (_, 15..=17) => format!("deliver:{i}"),
            (_, 18 | 22) => format!("fire:{i}"),
            _ => format!("want:{i}"),
        });
    }
    inputs.push("snap launch q900".into());
    script(&inputs.join(" "), refs)
}
fn sessions(refs: bool) {
    for start in (1..=300).step_by(25) {
        let scripts = (start..start + 25)
            .map(|seed| random(refs, seed))
            .collect::<Vec<_>>();
        let args = scripts.iter().map(String::as_str).collect::<Vec<_>>();
        for (i, text) in common::run("GuardSlots", &args).iter().enumerate() {
            let frames: Vec<Value> = serde_json::from_str(text).unwrap();
            let seed = start + i as u64;
            assert_eq!(frames.len(), 62);
            assert!(
                frames.iter().all(|f| chats(f).len() == 5 && valid(f, refs)),
                "{seed}"
            );
            assert!(
                frames[..61]
                    .windows(2)
                    .all(|f| monotone(&f[0], &f[1], refs)),
                "{seed}"
            );
            assert!(
                synced(&frames[61], refs) && quiet(&frames[61], refs),
                "{seed}"
            );
        }
    }
}
#[test]
fn reads_cases() {
    direct(false, "reads_cases", 20)
}
#[test]
fn refs_cases() {
    direct(true, "refs_cases", 11)
}
#[test]
fn reads_sessions() {
    sessions(false)
}
#[test]
fn refs_sessions() {
    sessions(true)
}
#[test]
fn dropped_debt_and_restored_deleted_rows_fail() {
    assert!(!valid(
        &json!({"chats":[{"server":3,"localMark":4,"pending":"validate"}]}),
        false
    ));
    assert!(!valid(
        &json!({"chats":[{"gen":2,"settled":2,"targets":[{"deleted":true,"stored":0}]}]}),
        true
    ));
    assert!(!monotone(
        &json!({"chats":[{"server":3,"localMark":4}]}),
        &json!({"chats":[{"server":4,"localMark":3}]}),
        false
    ));
}
