mod common;
#[path = "common/refresh_rules.rs"]
mod refresh_rules;
#[path = "common/refresh_sessions.rs"]
mod refresh_sessions;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
fn arr(v: &Value) -> &[Value] {
    v.as_array().unwrap()
}
fn n(v: &Value) -> u64 {
    v.as_u64().unwrap()
}
#[derive(Default)]
struct Mapping {
    forward: HashMap<u64, u64>,
    reverse: HashMap<u64, u64>,
}
impl Mapping {
    fn agrees(&mut self, old: &Value, new: &Value) -> bool {
        let (left, right) = (arr(old), arr(new));
        left.len() == right.len()
            && left.iter().zip(right).all(|(x, y)| {
                let (a, b) = (arr(&x[1]), arr(&y[1]));
                x[0] == y[0]
                    && x[2] == y[2]
                    && a.len() == b.len()
                    && a.iter().zip(b).all(|(u, v)| {
                        let (u, v) = (n(u), n(v));
                        *self.forward.entry(u).or_insert(v) == v
                            && *self.reverse.entry(v).or_insert(u) == u
                    })
            })
    }
}
fn compare(domain: &str, inputs: usize, effects: usize) {
    let skip = if domain == "Refresh" {
        let (cases, masks) = refresh_sessions::generate();
        assert_eq!(cases.len(), 270);
        assert_eq!(masks.iter().map(Vec::len).sum::<usize>(), 70);
        masks
    } else {
        vec![vec![]; 100]
    };
    let args = skip
        .iter()
        .enumerate()
        .map(|(i, s)| {
            format!(
                "{domain}:{}:40{}",
                i + 1,
                s.iter().map(|j| format!(":{j}")).collect::<String>()
            )
        })
        .collect::<Vec<_>>();
    let mut ins = vec![0; inputs];
    let mut outs = vec![0; effects];
    let (mut live, mut stale) = (0, 0);
    for (seed, trace) in common::run(
        "GuardEquiv",
        &args.iter().map(String::as_str).collect::<Vec<_>>(),
    )
    .iter()
    .enumerate()
    {
        let mut map = Mapping::default();
        let mut active = HashSet::new();
        let mut seen = HashSet::new();
        let rows: Vec<Value> = serde_json::from_str(trace).unwrap();
        assert_eq!(rows.len(), 40);
        for (i, row) in rows.iter().enumerate() {
            ins[n(&row[0]) as usize] += 1;
            let named = row[1].as_u64();
            assert_eq!(
                row[2],
                json!(named.map(|t| *map.forward.get(&t).unwrap_or(&t)))
            );
            if skip[seed].contains(&i) {
                assert_eq!(named, Some(2000000));
            }
            if let Some(t) = named {
                if seen.contains(&t) {
                    stale += 1;
                }
                if active.remove(&t) {
                    live += 1;
                    seen.insert(t);
                }
            }
            assert!(
                map.agrees(&row[3], &row[4]),
                "{domain} seed {} step {i} {row}",
                seed + 1
            );
            for e in arr(&row[3]) {
                outs[n(&e[0]) as usize] += 1;
            }
            for t in arr(&row[6]) {
                active.remove(&n(t));
            }
            active.extend(arr(&row[5]).iter().map(n));
        }
    }
    assert_eq!(ins.iter().sum::<usize>(), 4000);
    assert!(
        ins.iter().chain(&outs).all(|&x| x >= 20),
        "{ins:?} {outs:?}"
    );
    assert!(live >= 20 && stale >= 20, "{live} {stale}");
}
#[test]
fn chatlist_comparison() {
    compare("ChatList", 5, 4)
}
#[test]
fn counters_comparison() {
    compare("Counters", 7, 3)
}
#[test]
fn history_comparison() {
    compare("History", 9, 6)
}
#[test]
fn outbox_comparison() {
    compare("Outbox", 5, 4)
}
#[test]
fn readstate_comparison() {
    compare("ReadState", 6, 4)
}
#[test]
fn refresh_comparison() {
    compare("Refresh", 7, 2)
}
#[test]
fn refs_comparison() {
    compare("Refs", 5, 4)
}
#[test]
fn topiclist_comparison() {
    compare("TopicList", 7, 5)
}
#[test]
fn rejects_aliases_payload_changes_and_reordering() {
    let mut m = Mapping::default();
    let x = json!([[0, [1], "a"], [1, [2], "b"]]);
    assert!(m.agrees(&x, &json!([[0, [9], "a"], [1, [8], "b"]])));
    for y in [
        json!([[0, [9], "a"], [1, [9], "b"]]),
        json!([[0, [9], "z"], [1, [8], "b"]]),
        json!([[1, [8], "b"], [0, [9], "a"]]),
        json!([[0, [9], "a"]]),
    ] {
        assert!(!m.agrees(&x, &y));
    }
    assert!(!m.agrees(&json!([[0, [3], "a"]]), &json!([[0, [9], "a"]])));
}
