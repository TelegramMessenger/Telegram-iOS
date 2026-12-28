use super::*;

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn coding(seed: u64) -> Vec<(Value, Value)> {
    let mut rng = Rng::new(seed);
    let mut steps = vec![];
    let mut bytes = vec![];
    for i in 0..5 {
        let n = match rng.pick(6) {
            0 => i32::MIN,
            1 => i32::MAX,
            _ => rng.pick(1 << 32) as i32,
        };
        let text = format!(
            "{}{:x}",
            ["", "é", "\0", "\u{feff}", "東京"][rng.pick(5)],
            rng.pick(65536)
        );
        let mut wire = vec![1, b'n', 0];
        wire.extend(n.to_le_bytes());
        wire.extend([1, b's', 4]);
        wire.extend((text.len() as i32).to_le_bytes());
        wire.extend(text.as_bytes());
        wire.extend([1, b'z', 11]);
        steps.push((
            json!(["encode", n, hex(text.as_bytes())]),
            json!([hex(&wire)]),
        ));
        bytes.push((hex(&wire), n, text));
        let (stored, number, string) = &bytes[rng.pick(i + 1)];
        steps.push((json!(["decode", stored]), json!([number, string, true])));
    }
    steps
}

fn storage(seed: u64) -> Vec<(Value, Value)> {
    let mut rng = Rng::new(seed);
    let mut db = BTreeMap::new();
    let mut steps = vec![];
    let layout = if rng.pick(2) == 0 {
        "binary"
    } else {
        "compact"
    };
    let keys = ["00", "0000", "01", "0100", "80", "ff", "ff00"];
    for i in 0..10 {
        let k = keys[rng.pick(keys.len())];
        let value = if i > 0 && rng.pick(5) == 0 {
            String::new()
        } else {
            format!("{:08x}", rng.pick(1 << 32))
        };
        let old = db.get(&k).cloned();
        let op = match if i == 0 { 0 } else { rng.pick(4) } {
            0 | 1 => {
                db.insert(k, value.clone());
                json!(["set", k, value])
            }
            2 => {
                db.entry(k).or_insert_with(|| value.clone());
                json!(["setOrIgnore", k, value])
            }
            _ => {
                db.remove(&k);
                json!(["remove", k, false])
            }
        };
        let all: Vec<_> = db.iter().map(|(key, value)| json!([key, value])).collect();
        let mut range: Vec<_> = db
            .iter()
            .filter(|(key, _)| **key > "00" && **key < "ff")
            .map(|(key, value)| json!([key, value]))
            .collect();
        let (a, b) = if rng.pick(2) == 0 {
            ("00", "ff")
        } else {
            range.reverse();
            ("ff", "00")
        };
        range.truncate(2);
        steps.push((
            json!([
                "storage",
                layout,
                ["get", k],
                ["begin"],
                op,
                ["commit"],
                ["get", k],
                ["scan", 0],
                ["range", a, b, 2, 0]
            ]),
            json!([old, db.get(k), all, range]),
        ));
        if i == 4 && seed % 16 == 0 {
            steps.push((json!(["restart"]), json!([])));
        }
    }
    steps
}

fn schema(seed: u64) -> Vec<(Value, Value)> {
    let mut rng = Rng::new(seed);
    let version = [12, 13, 14, 15, 16, 17, 18, 19, 20, 22, 23, 24][rng.pick(12)];
    let progress = match version {
        18 => json!([0]),
        20 | 22 => json!([0, 10000]),
        _ => json!([]),
    };
    let mut db = BTreeMap::new();
    let keys = ["00", "0000", "01", "80", "ffff"];
    let mut entries = vec![];
    for i in 0..7 {
        let key = keys[rng.pick(keys.len())];
        let value = if i == 0 {
            String::new()
        } else {
            format!("{:08x}", rng.pick(1 << 32))
        };
        db.insert(key, value.clone());
        entries.push(json!([35, key, value]));
    }
    let queries: Vec<_> = keys.iter().map(|k| json!([35, k])).collect();
    let before: Vec<_> = keys.iter().map(|k| json!(db.get(k))).collect();
    let inspect = json!(["inspect", queries]);
    let mut initial = vec![json!(version), json!(7777)];
    initial.extend(before.clone());
    let mut after = vec![
        json!("inplace"),
        json!(version),
        json!(version + 1),
        json!(7777),
        json!(true),
        progress.clone(),
    ];
    after.extend(before);
    vec![
        (
            json!([
                "p3mig",
                "open-chain",
                version,
                entries,
                [inspect, ["uncommitted-upgrade", version], inspect]
            ]),
            json!([initial, [version, progress], initial]),
        ),
        (
            json!(["p3mig", "step", version, entries, queries, 7777]),
            json!(after),
        ),
    ]
}

fn preferences(seed: u64) -> Vec<(Value, Value)> {
    let mut rng = Rng::new(seed);
    let mut db = BTreeMap::new();
    let mut steps = vec![];
    let keys = ["00", "0000", "01", "80", "ff"];
    for i in 0..12 {
        let k = keys[rng.pick(keys.len())];
        let old = db.get(&k).cloned();
        let scan: Vec<_> = db.values().cloned().collect();
        let value = if i != 0 && rng.pick(5) == 0 {
            String::new()
        } else {
            format!("{:08x}", rng.pick(1 << 32))
        };
        let op = if i > 0 && rng.pick(4) == 0 {
            db.remove(&k);
            json!(["delete", k])
        } else {
            db.insert(k, value.clone());
            json!(["put", k, value])
        };
        steps.push((
            json!(["tx", ["get", k], op, ["get", k], ["scan"]]),
            json!([old, db.get(k), scan]),
        ));
        if i == 6 && seed % 16 == 0 {
            steps.push((json!(["restart"]), json!([])));
        }
    }
    steps
}

pub(super) fn sequence(domain: u8, seed: u64) -> Vec<(Value, Value)> {
    match domain {
        1 => coding(seed),
        2 => storage(seed),
        3 => schema(seed),
        4 => preferences(seed),
        _ => unreachable!(),
    }
}
