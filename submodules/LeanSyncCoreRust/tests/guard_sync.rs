mod common;
#[path = "common/guard_rng.rs"]
mod guard_rng;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
const CURRENT: u64 = 1;
include!("common/sync_checks.rs");
fn history_end(w: &Value) {
    for row in array(&w["views"]) {
        if !array(&w["left"]).contains(&row[0]) {
            assert!(array(&row[1]).is_empty());
        }
    }
    for row in array(&w["chats"]) {
        let server = array(&row[0]);
        let stored = array(&row[1]);
        let anchor = row[3].as_u64();
        let next = number(&row[7]);
        let hole = |x: &Value| in_ranges(&row[2], number(x));
        for id in server {
            assert!(
                stored.contains(id)
                    || hole(id)
                    || (anchor.is_none() && stored.iter().all(|x| number(x) < number(id)))
            );
            assert!(anchor.is_none_or(|a| a >= number(id)) || stored.contains(id));
        }
        for id in stored {
            assert!(
                server.contains(id)
                    || array(&row[4]).contains(id)
                    || (flag(&row[5]) && (hole(id) || array(&row[6]).contains(id)))
            );
            assert!(number(id) < next);
        }
        assert!(anchor.unwrap_or(0) < next);
        assert!(array(&row[4]).iter().all(|id| stored.contains(id)));
        assert_eq!(
            stored.iter().map(number).collect::<BTreeSet<_>>().len(),
            stored.len()
        );
        assert_eq!(row[8], 0);
        for span in array(&row[2]) {
            assert!(
                1 <= number(&span[0])
                    && number(&span[0]) <= number(&span[1])
                    && number(&span[1]) <= 2147483646
            );
        }
    }
    for row in array(&w["deleted"]) {
        assert!(!array(&row[1]).contains(&row[0]) && !array(&row[2]).contains(&row[0]));
    }
    for row in array(&w["answers"]) {
        assert_eq!(
            array(row).iter().map(number).collect::<BTreeSet<_>>().len(),
            array(row).len()
        );
        assert!(array(row).iter().all(|id| number(id) <= 2147483646));
    }
    for k in ["rs", "rf"] {
        assert!(array(&w[k])
            .iter()
            .all(|r| number(&r[0]) <= number(&r[1]) && !flag(&r[2])));
    }
    assert!(array(&w["rx"]).iter().all(|x| !flag(x)));
    assert_eq!(w["out"], json!([0, 0]));
}
fn settled(w: &Value) {
    let f = &w["end"];
    check_stores(&f["stores"]);
    let account = &f["stores"]["account"];
    let channels = &f["stores"]["channels"];
    assert_eq!(account["state"][0], account["pts"]);
    for c in array(&channels["server"]) {
        if !array(&channels["left"]).contains(&c[0]) {
            assert_eq!(channel_state(channels, number(&c[0]))[0], c[1]);
        }
    }
    assert_eq!(w["choice"], Value::Null);
    assert_eq!(w["head"], Value::Null);
    assert_eq!(w["held"], false);
    for k in ["kept", "positions", "ends"] {
        assert_eq!(f[k], json!([]));
    }
}
fn store_changed(a: &Value, b: &Value) -> bool {
    [
        ("account", "state"),
        ("account", "messages"),
        ("account", "holes"),
        ("channels", "states"),
        ("channels", "owed"),
        ("channels", "holes"),
        ("channels", "messages"),
    ]
    .iter()
    .any(|&(d, k)| a["stores"][d][k] != b["stores"][d][k])
}
fn run(mode: &str, seed: u64, counts: &mut [usize; 15]) -> bool {
    let limit = match mode {
        "moves" => None,
        "overtake" => Some(2 + seed % 5),
        _ if seed % 3 == 1 => Some(2 + seed / 3 % 5),
        _ => None,
    }
    .map_or("-".to_string(), |n| n.to_string());
    let page = if matches!(mode, "fresh" | "overtake") {
        1 + seed % 3
    } else {
        50
    };
    let steps = match mode {
        "moves" => 200,
        "history" => 600,
        _ => 300,
    };
    let arg = format!("seed:{seed}:{mode}:{limit}:{page}:{steps}:3:4000");
    let raw = common::run("WorldBounds", &[&arg]);
    let result: Value = serde_json::from_str(&raw[0]).unwrap();
    let frames = array(&result[0]);
    let events = array(&result[1]);
    assert_eq!(frames.len(), steps + 1);
    assert_eq!(events.len(), steps);
    let mut moves = 0;
    for (i, pair) in frames.windows(2).enumerate() {
        let (a, b) = (&pair[0], &pair[1]);
        let event = &events[i];
        if mode == "moves" {
            if store_changed(a, b)
                || array(&a["channelEffects"]).len() != array(&b["channelEffects"]).len()
                || array(&a["positions"]).len() != array(&b["positions"]).len()
                || (i > 0 && events[i - 1][2] != event[2])
            {
                moves += 1;
            }
            continue;
        }
        let observe = event[0]
            .as_u64()
            .is_some_and(|mut state| guard_rng::draw(&mut state) % 20 == 6)
            && flag(&a["channelCore"])
            && !array(&a["positions"]).is_empty();
        let action = if observe {
            json!({"observe":{"index":0}})
        } else {
            json!([mode, seed, i])
        };
        check_world_transition(a, true, b, &action);
        check_stores(&b["stores"]);
        assert!(event[3].is_null() || event[3][0] != "other");
        counts[0] += usize::from(a["phase"] != CURRENT && b["phase"] == CURRENT);
        counts[1] += usize::from(!flag(&a["held"]) && flag(&b["held"]));
        let (x, y) = (array(&a["kept"]).len(), array(&b["kept"]).len());
        counts[2] += y.saturating_sub(x);
        counts[3] += x.saturating_sub(y);
        if observe {
            counts[4] += 1;
            let id = number(&a["positions"][0][0]);
            counts[5] += usize::from(
                !has_work(channel(a, id).unwrap()) && has_work(channel(b, id).unwrap()),
            );
        }
        counts[6] += usize::from(
            flag(&a["held"]) && !flag(&b["held"]) && a["phase"] == 0 && b["phase"] == 0,
        );
        let w = &event[1];
        if store_changed(a, b) && !w.is_null() {
            let row = if w == "account" {
                0
            } else if w == "extension" {
                1
            } else if w == "login" {
                6
            } else if w[0] == "channel" {
                2 + usize::from(flag(&w[1]))
            } else {
                assert_eq!(w[0], "reset");
                4 + usize::from(
                    number(&w[1]) < a["stores"]["account"]["state"][0].as_u64().unwrap_or(0),
                )
            };
            counts[7 + row] += 1;
        }
    }
    if mode == "moves" {
        assert!(moves > 50);
        return true;
    }
    let end = &result[2];
    settled(end);
    if mode == "history" {
        history_end(end);
    }
    array(&end["left"]).is_empty()
}
#[test]
fn moves_taken() {
    assert!(run("moves", 1, &mut [0; 15]));
}
#[test]
fn initial_runs() {
    let mut counts = [0; 15];
    for seed in 46..=65 {
        run("initial", seed, &mut counts);
    }
    assert!(counts[..12].iter().all(|&c| c > 0), "{counts:?}");
}
#[test]
fn fresh_and_overtake() {
    let mut counts = [0; 15];
    for seed in 1..=10 {
        run("fresh", seed, &mut counts);
    }
    assert!(counts[13] > 0);
    for seed in [3, 83, 89, 93, 154] {
        let mut c = [0; 15];
        run("overtake", seed, &mut c);
        assert!(c[12] > 0);
    }
}
#[test]
fn history_runs() {
    let ended = (1..=5)
        .filter(|&seed| run("history", seed, &mut [0; 15]))
        .count();
    assert!(ended >= 3);
}
