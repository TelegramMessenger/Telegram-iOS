mod common;

fn fixtures(table: &str, test: &str) -> Vec<(String, String)> {
    table
        .lines()
        .filter_map(|line| {
            let fields: Vec<_> = line.split('\t').collect();
            (fields[2] == format!("guard_direct::{test}"))
                .then(|| (fields[3].to_owned(), fields[4].to_owned()))
        })
        .collect()
}

fn gate_result(row: &str, expected: &str) -> String {
    let f: Vec<_> = row.split('/').collect();
    expected
        .split(' ')
        .map(|clause| {
            let key = clause.split_once('=').unwrap().0;
            let value = match key {
                "gate" => f[0],
                "packets" => f[3],
                "ids" => f[4].split_once(':').unwrap().1,
                "salts" => &f[4][..1],
                "resend" => &f[4][6..8],
                _ => panic!(),
            };
            format!("{key}={value}")
        })
        .collect::<Vec<_>>()
        .join(" ")
}

#[test]
fn gate_examples() {
    let cases = fixtures(include_str!("../checks/guards/gate.tsv"), "gate_examples");
    assert_eq!(cases.len(), 23);
    let inputs = cases.iter().map(|c| c.0.as_str()).collect::<Vec<_>>();
    for ((input, expected), result) in cases.iter().zip(common::run("GuardGate", &inputs)) {
        let row = result.rsplit(';').next().unwrap();
        assert_eq!(&gate_result(row, expected), expected, "{input}");
    }
}

fn draw(seed: &mut u64) -> u64 {
    *seed = seed.wrapping_add(0x9E3779B97F4A7C15);
    let mut x = *seed;
    x = (x ^ (x >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
    x = (x ^ (x >> 27)).wrapping_mul(0x94D049BB133111EB);
    x ^ (x >> 31)
}

fn gate_rules(input: &str, rows: &str) -> bool {
    let mut previous = "closed/0//0/-";
    let mut packets = 0;
    if rows.split(';').count() != input.split(' ').count() {
        return false;
    }
    for (word, row) in input.split(' ').zip(rows.split(';')) {
        let f: Vec<_> = row.split('/').collect();
        let old: Vec<_> = previous.split('/').collect();
        let entries = |text: &str| {
            text.split(',')
                .filter(|e| !e.is_empty())
                .map(|e| e.to_owned())
                .collect::<Vec<_>>()
        };
        let current = entries(f[2]);
        if current
            .iter()
            .any(|e| e.starts_with("10q0") && &e[4..] != "0")
        {
            return false;
        }
        let next = f[3].parse::<usize>().unwrap();
        if next == packets + 1 {
            let (flags, ids) = f[4].split_once(':').unwrap();
            let b = flags.as_bytes();
            if b[1] == b'1' {
                if b[0] == b'1' && b[2] == b'1' {
                    return false;
                }
                if &flags[2..6] == "1110" {
                    return false;
                }
                for id in ids.split(',').filter(|s| !s.is_empty()) {
                    if current[id.parse::<usize>().unwrap()].starts_with("00") {
                        return false;
                    }
                }
            }
            if &flags[6..] == "10" {
                return false;
            }
        } else if next != packets || old[4] != f[4] {
            return false;
        }
        packets = next;
        if matches!(old[0], "closed" | "marked") && !matches!(f[0], "closed" | "marked") {
            let op = word
                .split(':')
                .map(|x| x.parse::<u64>().unwrap())
                .collect::<Vec<_>>();
            let before = entries(old[2]);
            let i = op[1] as usize % (before.len() + 1);
            let allowed = match op[0] {
                2 | 8 | 9 => {
                    (op[0] == 2 || op[2] == 1)
                        && before.get(i).is_some_and(|e| e.starts_with('1'))
                        && before
                            .iter()
                            .enumerate()
                            .all(|(j, e)| j == i || !e.starts_with('1') || e.as_bytes()[2] == b'e')
                }
                16 => old[1] == "1",
                17 => before.len() > 3 && old[0] == "closed",
                _ => false,
            };
            if !allowed {
                return false;
            }
        }
        previous = row;
    }
    true
}

#[test]
fn seeded_gate() {
    for start in (1..=300).step_by(10) {
        let scripts = (start..start + 10)
            .map(|seed: u64| {
                let mut rng = seed.wrapping_mul(0x2545F4914F6CDD1D).wrapping_add(1);
                (0..80)
                    .map(|_| {
                        format!(
                            "{}:{}:{}",
                            draw(&mut rng) % 18,
                            draw(&mut rng),
                            draw(&mut rng) % 2
                        )
                    })
                    .collect::<Vec<_>>()
                    .join(" ")
            })
            .collect::<Vec<_>>();
        let inputs = scripts.iter().map(String::as_str).collect::<Vec<_>>();
        for (script, rows) in inputs.iter().zip(common::run("GuardGate", &inputs)) {
            assert!(gate_rules(script, &rows), "{script}");
        }
    }
}

#[test]
fn invalid_gate_observations_are_rejected() {
    for bad in [
        "marked/0/00s01/1/01010001:0",
        "marked/1/10q01/0/-",
        "answered/0//0/-",
        "marked/1/10s02/1/01111110:0",
        "closed/0//1/11110001:",
    ] {
        assert!(!gate_rules("3:0:0", bad), "{bad}");
    }
}

const INDEX: &str = include_str!("../checks/guards/counter.tsv");

#[test]
fn index_examples() {
    let cases = fixtures(INDEX, "index_examples");
    assert_eq!(cases.len(), 16);
    let inputs = cases.iter().map(|c| c.0.as_str()).collect::<Vec<_>>();
    for ((input, expected), result) in cases.iter().zip(common::run("GuardCounter", &inputs)) {
        let mut frames = result.rsplit(';');
        let row = frames.next().unwrap();
        match expected.as_str() {
            "unchanged" => assert_eq!(row, frames.next().unwrap()),
            "none" => assert_eq!(row, "none"),
            _ => {
                let fields = row.split('/').collect::<Vec<_>>();
                for pair in expected.split(' ') {
                    let (name, value) = pair.split_once('=').unwrap();
                    let column = ["members", "nonMembers", "holes", "count", "confirmed"]
                        .iter()
                        .position(|s| *s == name)
                        .unwrap();
                    assert_eq!(fields[column], value, "{input} {name}");
                }
            }
        }
    }
}

fn index_ops(mut seed: u64, steps: usize) -> String {
    (0..steps)
        .map(|_| {
            let kind = draw(&mut seed) % 10;
            let a = draw(&mut seed) % 36;
            let b = draw(&mut seed) % 12;
            let c = draw(&mut seed) % 7;
            let d = draw(&mut seed) % 4;
            let mut members = Vec::new();
            let mut args = match kind {
                0 => format!("r:{}:{c}:{}", a % 31, 1 - d % 2),
                1..=3 => format!("m:{}:{}", a % 35 + 1, 1 - b % 2),
                4..=5 => format!("d:{}", a % 35 + 1),
                6..=7 => format!(
                    "f:{}:{}:{}",
                    a % 30 + 1,
                    a % 30 + 1 + b,
                    if c == 6 { 99 } else { c }
                ),
                _ => format!("c:{}", 1 - b % 2),
            };
            if matches!(kind, 0 | 6 | 7) {
                for k in 0..d {
                    let id = if kind == 0 {
                        (a % 31).saturating_sub(k * 3)
                    } else {
                        a % 30 + 1 + (k * 5 + c) % (b + 1)
                    };
                    if id != 0 && !members.contains(&id) {
                        members.push(id);
                        args.push_str(&format!(":{id}"));
                    }
                }
            }
            args
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn index_rules(row: &str) -> bool {
    if row == "none" {
        return true;
    }
    let fields = row.split('/').collect::<Vec<_>>();
    let ids = |text: &str| {
        text.split(',')
            .filter(|s| !s.is_empty())
            .map(|s| s.parse::<u64>().unwrap())
            .collect::<Vec<_>>()
    };
    let members = ids(fields[0]);
    let other = ids(fields[1]);
    let holes = fields[2]
        .split(',')
        .filter(|s| !s.is_empty())
        .map(|h| {
            let (a, b) = h.split_once('-').unwrap();
            (a.parse::<u64>().unwrap(), b.parse::<u64>().unwrap())
        })
        .collect::<Vec<_>>();
    let count = fields[3].parse::<usize>().unwrap();
    members.len() <= count
        && (!holes.is_empty() || members.len() == count)
        && members.windows(2).all(|w| w[0] < w[1])
        && other.windows(2).all(|w| w[0] < w[1])
        && other
            .iter()
            .all(|id| !members.contains(id) && holes.iter().any(|(a, b)| a <= id && id <= b))
        && holes.iter().all(|(a, b)| a <= b)
        && holes.windows(2).all(|w| w[0].1 < w[1].0)
}

#[test]
fn seeded_index() {
    for start in (1..=300).step_by(25) {
        let scripts = (start..start + 25)
            .map(|seed| index_ops(seed, 40))
            .collect::<Vec<_>>();
        let inputs = scripts.iter().map(String::as_str).collect::<Vec<_>>();
        for (script, rows) in inputs.iter().zip(common::run("GuardCounter", &inputs)) {
            assert_eq!(rows.split(';').count(), 40);
            assert!(rows.split(';').all(index_rules), "{script}");
        }
    }
}

#[test]
fn canonical_index() {
    let cases = fixtures(INDEX, "canonical_index");
    assert_eq!(cases.len(), 2);
    for (seed, expected) in cases {
        let script = format!("canonical {}", index_ops(seed.parse().unwrap(), 10));
        assert_eq!(
            common::run("GuardCounter", &[&script])[0],
            expected,
            "seed {seed}"
        );
    }
}

#[test]
fn malformed_indexes_are_rejected() {
    for row in [
        "1,2///1/true/1",
        "1///2/true/1",
        "2,1//1-2/2/false/2",
        "1/1/1-2/1/false/1",
        "1/3/1-2/1/false/1",
        "1//2-1/1/false/1",
        "1//1-2,2-3/1/false/1",
        "1/3,2/1-3/1/false/1",
    ] {
        assert!(!index_rules(row), "{row}");
    }
}

#[test]
fn server_examples() {
    let cases = fixtures(
        include_str!("../checks/guards/server.tsv"),
        "server_examples",
    );
    assert_eq!(cases.len(), 66);
    let scripts = cases
        .iter()
        .flat_map(|(input, _)| {
            input
                .split('|')
                .map(|ops| format!("1700000000 {ops}").trim_end().to_owned())
        })
        .collect::<Vec<_>>();
    let args = scripts.iter().map(String::as_str).collect::<Vec<_>>();
    let mut rows = common::run("GuardServer", &args).into_iter();
    for (input, expected) in cases {
        let results = input
            .split('|')
            .map(|_| {
                rows.next()
                    .unwrap()
                    .split(' ')
                    .map(|pair| {
                        let (k, v) = pair.split_once('=').unwrap();
                        (k.to_owned(), v.to_owned())
                    })
                    .collect::<std::collections::BTreeMap<_, _>>()
            })
            .collect::<Vec<_>>();
        if expected == "summary matches initial" {
            assert_eq!(results[0]["summary"], results[1]["summary"]);
        } else {
            assert_eq!(results.len(), expected.split('|').count());
            for (result, clauses) in results.iter().zip(expected.split('|')) {
                for clause in clauses.split(' ') {
                    let (k, v) = clause.split_once('=').unwrap();
                    assert_eq!(result[k], v, "{input} {k}");
                }
            }
        }
    }
    assert!(rows.next().is_none());
}

#[test]
fn chat_examples() {
    check_fields(
        include_str!("../checks/guards/chat.tsv"),
        "chat_examples",
        "ChatList",
        24,
    );
}

#[test]
fn read_examples() {
    check_fields(
        include_str!("../checks/guards/read.tsv"),
        "read_examples",
        "ReadState",
        34,
    );
}

fn check_fields(table: &str, test: &str, probe: &str, count: usize) {
    let cases = fixtures(table, test);
    assert_eq!(cases.len(), count);
    let inputs = cases.iter().map(|c| c.0.as_str()).collect::<Vec<_>>();
    for ((input, expected), row) in cases.iter().zip(common::run(probe, &inputs)) {
        let fields = row
            .split(' ')
            .map(|p| p.split_once('=').unwrap())
            .collect::<std::collections::BTreeMap<_, _>>();
        for clause in expected.split(' ') {
            let (k, v) = clause.split_once('=').unwrap();
            assert_eq!(fields[k], v, "{input} {k}");
        }
    }
}

#[test]
fn reference_examples() {
    let cases = fixtures(
        include_str!("../checks/guards/refs.tsv"),
        "reference_examples",
    );
    assert_eq!(cases.len(), 22);
    let inputs = cases.iter().map(|c| c.0.as_str()).collect::<Vec<_>>();
    for ((input, expected), row) in cases.iter().zip(common::run("Refs", &inputs)) {
        let fields = row.split(' ').collect::<Vec<_>>();
        let actual = if expected.starts_with("W[") {
            fields[1].to_owned()
        } else {
            fields[..expected.split(' ').count()].join(" ")
        };
        assert_eq!(&actual, expected, "{input}");
    }
}

#[test]
fn topic_examples() {
    let cases = fixtures(
        include_str!("../checks/guards/topics.tsv"),
        "topic_examples",
    );
    assert_eq!(cases.len(), 28);
    let inputs = cases.iter().map(|c| c.0.as_str()).collect::<Vec<_>>();
    for ((input, expected), row) in cases.iter().zip(common::run("TopicList", &inputs)) {
        let (effects, state) = row.rsplit('|').next().unwrap().split_once('~').unwrap();
        let mut fields = state
            .split(';')
            .map(|p| p.split_once('=').unwrap())
            .collect::<std::collections::BTreeMap<_, _>>();
        fields.insert("effects", effects);
        for clause in expected.split(' ') {
            let (k, v) = clause.split_once('=').unwrap();
            assert_eq!(fields[k], v, "{input} {k}");
        }
    }
}

#[test]
fn priority_examples() {
    let cases = fixtures(
        include_str!("../checks/guards/priority.tsv"),
        "priority_examples",
    );
    assert_eq!(cases.len(), 23);
    let inputs = cases.iter().map(|c| c.0.as_str()).collect::<Vec<_>>();
    for ((input, expected), row) in cases.iter().zip(common::run("Priority", &inputs)) {
        let fields = ["effects", "phase", "held", "timer", "committed", "current"]
            .into_iter()
            .zip(row.split('/'))
            .collect::<std::collections::BTreeMap<_, _>>();
        for clause in expected.split(' ') {
            let (k, v) = clause.split_once('=').unwrap();
            assert_eq!(fields[k], v, "{input} {k}");
        }
    }
}
