mod common;
#[path = "common/guard_rng.rs"]
mod guard_rng;
use guard_rng::draw;
use serde_json::{json, Value};
const START: &str = "consume/1,remove/1,view/7,view/8,pin/0,draft/1,story/1,log/0 launch";
fn list(x: &Value) -> &[Value] {
    x.as_array().unwrap()
}
fn kept(logs: &Value) -> bool {
    let [changes, stored, server, rejected] = list(logs) else {
        return false;
    };
    list(changes).iter().all(|e| {
        [stored, server, rejected]
            .iter()
            .any(|l| list(l).contains(e))
    }) && list(stored).iter().all(|e| list(changes).contains(e))
}
fn monotone(before: &Value, after: &Value) -> bool {
    [0, 2, 3]
        .iter()
        .all(|&k| list(&before[k]).iter().all(|e| list(&after[k]).contains(e)))
}
fn quiet(w: &Value) -> bool {
    w["requests"] == json!([]) && w["inbox"] == 0 && w["timers"] == 0 && w["effects"] == json!([])
}
fn done(w: &Value) -> bool {
    quiet(w) && w["logs"][1] == json!([]) && kept(&w["logs"])
}
fn run(inputs: &[String]) -> Vec<Value> {
    common::run(
        "GuardOut",
        &inputs.iter().map(String::as_str).collect::<Vec<_>>(),
    )
    .iter()
    .map(|s| serde_json::from_str(s).unwrap())
    .collect()
}
#[test]
fn out_cases() {
    let rows = include_str!("../checks/guards/out.tsv")
        .lines()
        .map(|s| s.split('\t').collect::<Vec<_>>())
        .filter(|r| r[2] == "guard_out::out_cases")
        .collect::<Vec<_>>();
    assert_eq!(rows.len(), 21);
    let inputs = rows
        .iter()
        .map(|r| format!("{START} {}", r[3]))
        .collect::<Vec<_>>();
    for (r, frames) in rows.iter().zip(run(&inputs)) {
        let w = &frames[0];
        let expected: Value = serde_json::from_str(r[4]).unwrap();
        assert!(!expected.as_object().unwrap().is_empty());
        for (key, value) in expected.as_object().unwrap() {
            let got = match key.as_str() {
                "done" => json!(done(w)),
                "quiet" => json!(quiet(w)),
                "count" => json!(list(&w["requests"]).len()),
                "stored" => w["logs"][1].clone(),
                "server" => w["logs"][2].clone(),
                "rejected" => w["logs"][3].clone(),
                _ => w.get(key).unwrap().clone(),
            };
            assert_eq!(&got, value, "{} {key}", r[1]);
        }
    }
}
fn script(mut seed: u64) -> (String, Vec<u64>) {
    let mut input = format!("{START} snap");
    let mut changes = vec![];
    for _ in 0..200 {
        let k = draw(&mut seed) % 48;
        let n = draw(&mut seed) % 8;
        if (4..=8).contains(&k) {
            changes.push(18 * changes.len() as u64 + 2 * n + u64::from(k == 8));
        }
        let cmd = match k {
            0 if n != 0 => {
                input.push_str(" snap");
                continue;
            }
            0 => "kill",
            1..=3 => "launch",
            4..=7 => "change",
            8 => "pull",
            9 | 10 => "fail",
            11 => "reject",
            12..=16 => "answer",
            17..=22 | 40..=43 => "perform",
            23..=28 | 44..=47 => "deliver",
            29..=31 => "fire",
            _ => "feed",
        };
        input.push_str(&format!(" {cmd}:{n} snap"));
    }
    input.push_str(" launch settle:2000:want:deliver:perform:answer:fire");
    (input, changes)
}
#[test]
fn out_sessions() {
    for start in (1..=300).step_by(15) {
        let (inputs, expected): (Vec<_>, Vec<_>) = (start..start + 15).map(script).unzip();
        for (i, frames) in run(&inputs).iter().enumerate() {
            let seed = start + i as u64;
            let rows = list(frames);
            assert_eq!(rows.len(), 202);
            assert!(rows[..201].iter().all(kept), "{seed}");
            assert!(
                rows[..201].windows(2).all(|p| monotone(&p[0], &p[1])),
                "{seed}"
            );
            assert_eq!(rows[200][0], json!(expected[i]), "{seed}");
            assert_eq!(rows[201]["logs"][0], json!(expected[i]), "{seed}");
            assert!(done(&rows[201]), "{seed}");
        }
    }
}
#[test]
fn dropped_change_and_rollback_are_detected() {
    assert!(!kept(&json!([[0, 18], [], [18], []])));
    assert!(!kept(&json!([[0], [18], [0], []])));
    assert!(!monotone(
        &json!([[0], [], [], [0]]),
        &json!([[0], [0], [], []])
    ));
}
