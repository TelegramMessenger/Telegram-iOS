use serde_json::json;
use std::{collections::HashSet, env, fs, io::Write, path::PathBuf};

#[path = "seeded/runner.rs"]
mod runner;
use runner::{execute, mismatch};
#[path = "seeded/model.rs"]
mod model;
use model::{seed_at, sequence};

fn run(domain: u8) {
    let probe = PathBuf::from(env::var_os("POSTBOX_SWIFT").expect("Set POSTBOX_SWIFT"));
    let folder =
        PathBuf::from(env::var_os("POSTBOX_SEED_RESULTS").expect("Set POSTBOX_SEED_RESULTS"));
    let mut receipts = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(folder.join(format!("D{domain:02}.jsonl")))
        .unwrap();
    let mut seen = HashSet::new();
    let count = env::var("POSTBOX_SEED_COUNT").map_or(1000, |s| s.parse::<usize>().unwrap());
    assert!((1..=1000).contains(&count));
    for index in 0..count {
        let seed = seed_at(index);
        let name = format!("D{domain:02}-{seed}");
        let steps = sequence(domain, seed);
        assert!(!steps.is_empty());
        let ops: Vec<_> = steps.iter().map(|(op, _)| op).collect();
        assert!(
            seen.insert(serde_json::to_vec(&ops).unwrap()),
            "duplicate sequence {name}"
        );
        let observed = match execute(&probe, &name, &steps) {
            Ok(observed) => observed,
            Err((first, error)) => {
                let mut prefix = steps.len();
                for n in 1..steps.len() {
                    if let Err((at, reason)) = execute(&probe, &name, &steps[..n]) {
                        if at == first && reason == error {
                            prefix = n;
                            break;
                        }
                    }
                }
                let file = folder.join(format!("{name}.failure.json"));
                fs::write(&file,json!({"domain":domain,"seed":seed,"first_bad_index":first,"error":error,"shortest_prefix":&steps[..prefix],"original":steps}).to_string()).unwrap();
                panic!(
                    "{name} failed at index {first}: {error}, see {}",
                    file.display()
                );
            }
        };
        let target = observed
            .iter()
            .position(|v| v["reads"].as_array().is_some_and(|a| !a.is_empty()))
            .expect("no data observation");
        let mut changed = observed.clone();
        changed[target]["reads"] = json!([]);
        assert_eq!(mismatch(&observed, &changed), Some(target));
        writeln!(
            receipts,
            "{}",
            json!({"domain":domain,"seed":seed,"steps":steps,"observed":observed,"control":target})
        )
        .unwrap();
    }
}

macro_rules! domains {
    ($($name:ident=$n:literal),*) => {$(#[test] fn $name(){run($n);})*};
}
domains!(
    d01 = 1,
    d02 = 2,
    d03 = 3,
    d04 = 4,
    d05 = 5,
    d06 = 6,
    d07 = 7,
    d08 = 8,
    d09 = 9,
    d10 = 10,
    d11 = 11,
    d12 = 12,
    d13 = 13,
    d14 = 14,
    d15 = 15
);
