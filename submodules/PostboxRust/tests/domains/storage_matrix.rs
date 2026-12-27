use super::*;

struct Table {
    keys: [&'static str; 11],
    values: BTreeMap<usize, &'static str>,
}

impl Table {
    fn observe(&self, op: &mut Vec<Value>, start: usize, end: usize) -> Value {
        let keys = self.keys;
        let pair = |i: usize| json!([keys[i], self.values[&i]]);
        let mut window: Vec<_> = self
            .values
            .keys()
            .copied()
            .filter(|i| start.min(end) < *i && *i < start.max(end))
            .collect();
        if start > end {
            window.reverse();
        }
        let mut visited = Vec::new();
        let mut accepted = Vec::new();
        for &i in &window {
            visited.push(keys[i]);
            if i == 8 {
                break;
            }
            if !matches!(i, 2 | 3 | 6) {
                accepted.push(pair(i));
                if accepted.len() == 2 {
                    break;
                }
            }
        }
        let (a, b) = (keys[start], keys[end]);
        op.extend([
            json!(["count"]),
            json!(["scan", 0]),
            json!(["get", keys[5]]),
            json!(["exists", keys[6]]),
            json!(["countRange", a, b]),
            json!(["range", a, b, 0, 0]),
            json!(["rangeKeys", a, b, 3, 2]),
            json!([
                "filteredRange",
                a,
                b,
                2,
                [keys[2], keys[3], keys[6]],
                keys[8]
            ]),
        ]);
        json!([
            self.values.len(),
            self.values.keys().copied().map(pair).collect::<Vec<_>>(),
            self.values.get(&5),
            self.values.contains_key(&6),
            if start < end { window.len() } else { 0 },
            window.iter().copied().map(pair).collect::<Vec<_>>(),
            window.iter().take(2).map(|&i| keys[i]).collect::<Vec<_>>(),
            [accepted, visited]
        ])
    }
}

fn scenario(
    id: &str,
    layout: &str,
    transition: &str,
    bounds: &str,
    follow_up: &str,
    persistence: &str,
) {
    let keys = match layout {
        "binary" | "compact" => [
            "00", "0000", "00ff", "01", "0100", "7f", "80", "8000", "80ff", "ff", "ffff",
        ],
        "int64" => [
            "-9223372036854775808",
            "-65536",
            "-257",
            "-2",
            "-1",
            "0",
            "1",
            "255",
            "256",
            "65536",
            "9223372036854775807",
        ],
        _ => unreachable!(),
    };
    let (start, end) = match bounds {
        "ascending" => (0, 10),
        "descending" => (10, 0),
        "interior" => (2, 8),
        "reverse_interior" => (8, 2),
        "missing" => (1, 9),
        "equal" => (5, 5),
        _ => unreachable!(),
    };
    let mut table = Table {
        keys,
        values: BTreeMap::new(),
    };
    let mut rows = Vec::new();
    let mut op = vec![json!("storage"), json!(layout), json!(["begin"])];
    for (i, value) in [
        (5, ""),
        (2, "ff"),
        (10, "ff00"),
        (0, "00"),
        (8, "80"),
        (3, "0001"),
        (6, "0000"),
        (7, "fe"),
        (4, "01"),
    ] {
        op.push(json!(["set", keys[i], value]));
        table.values.insert(i, value);
    }
    op.extend([json!(["commit"]), json!(["begin"])]);
    match transition {
        "overwrite" => {
            op.push(json!(["set", keys[5], "80ff"]));
            table.values.insert(5, "80ff");
        }
        "insert_ignore" => {
            for i in [5, 9] {
                op.push(json!(["setOrIgnore", keys[i], "dead"]));
                table.values.entry(i).or_insert("dead");
            }
        }
        "erase" => {
            op.push(json!(["remove", keys[5], false]));
            table.values.remove(&5);
        }
        "erase_span" | "erase_singleton" => {
            let last = if transition == "erase_span" { 8 } else { 6 };
            op.push(json!(["removeRange", keys[last], keys[6]]));
            table.values.retain(|i, _| !(6..=last).contains(i));
        }
        _ => unreachable!(),
    }
    let reads = table.observe(&mut op, start, end);
    op.push(json!(["commit"]));
    push(&mut rows, id, Value::Array(op), reads, json!([]));
    match persistence {
        "restart" => push(&mut rows, id, json!(["restart"]), json!([]), json!([])),
        "reopen" => (),
        _ => unreachable!(),
    }

    let mut op = vec![json!("storage"), json!(layout)];
    let reads = table.observe(&mut op, start, end);
    op.push(json!(["begin"]));
    match follow_up {
        "refill" => {
            for i in [1, 5, 6, 7] {
                op.push(json!(["setOrIgnore", keys[i], "cafe"]));
                table.values.entry(i).or_insert("cafe");
            }
        }
        "replace_edges" => {
            for (i, value) in [(start, "fa"), (end, "fb")] {
                op.push(json!(["set", keys[i], value]));
                table.values.insert(i, value);
            }
        }
        "clear_reseed" => {
            op.push(json!(["clear"]));
            table.values.clear();
            for i in [9, 5, 1] {
                op.push(json!(["set", keys[i], "00ff00"]));
                table.values.insert(i, "00ff00");
            }
        }
        _ => unreachable!(),
    }
    op.extend([json!(["commit"]), json!(["checkpoint"])]);
    push(&mut rows, id, Value::Array(op), reads, json!([]));
    let mut op = vec![json!("storage"), json!(layout)];
    let reads = table.observe(&mut op, end, start);
    push(&mut rows, id, Value::Array(op), reads, json!([]));
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/storage_matrix.rs"));
