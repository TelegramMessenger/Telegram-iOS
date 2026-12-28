use super::*;

fn hash_observation(row: &Value) -> Value {
    let [equal, left, right] = row.as_array().unwrap().as_slice() else {
        panic!("expected equality and two finalized hash values")
    };
    let integer = |value: &Value| value.as_str().unwrap().parse::<i64>().unwrap();
    json!([equal.as_bool().unwrap(), integer(left) == integer(right)])
}

pub(super) fn normalize_hashes(reads: &mut Value) {
    for row in reads.as_array_mut().unwrap() {
        let good = hash_observation(row);
        let mut wrong = row.clone();
        wrong[2] = json!((row[1].as_str().unwrap().parse::<i64>().unwrap() ^ 1).to_string());
        assert_eq!(hash_observation(&wrong), json!([true, false]));
        assert_eq!(good, json!([true, true]));
        *row = good;
    }
}

#[test]
fn independently_allocated_equal_keys_hash_equally_from_identical_states() {
    let mut requests = vec![json!("storage"), json!("key")];
    let mut expected = vec![];
    for n in [0, 1, 2, 7, 8, 9, 15, 16, 17, 31, 32, 33, 255, 256, 257] {
        let bytes: Vec<_> = (0..n).map(|i| ((i * 127) % 256) as u8).collect();
        let left: String = bytes.iter().map(|b| format!("{b:02x}")).collect();
        let right = left.to_ascii_uppercase();
        for prefix in [json!(null), json!(0), json!(-19)] {
            requests.push(json!(["hashPair", left, right, prefix]));
            expected.push(json!([true, true]));
        }
    }
    let mut rows = vec![];
    push(
        &mut rows,
        "KEY-PAIR",
        Value::Array(requests),
        Value::Array(expected),
        json!([]),
    );
    check(rows);
}

fn scan(layout: &str, descending: bool, case: &str) {
    let key = |i: usize| {
        if layout == "binary" {
            format!("{i:02x}")
        } else {
            (i as i64 - 9).to_string()
        }
    };
    let value = |i: usize| format!("ab{i:02x}");
    let mut setup = vec![json!("storage"), json!(layout), json!(["begin"])];
    for i in (1..=17).rev() {
        setup.push(json!(["set", key(i), value(i)]));
    }
    setup.push(json!(["commit"]));
    let mut rows = vec![];
    push(&mut rows, case, Value::Array(setup), json!([]), json!([]));
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    let order: Vec<_> = (1..=17)
        .map(|i| if descending { 18 - i } else { i })
        .collect();
    let (start, end) = if descending {
        (key(18), key(0))
    } else {
        (key(0), key(18))
    };
    let cases: &[(usize, &[usize], Option<usize>)] = &[
        (0, &[], None),
        (0, &[0, 3, 4, 11], None),
        (0, &[1, 5], Some(9)),
        (1, &[0, 1, 2, 3], None),
        (2, &[0], None),
        (3, &[0, 1, 2, 3, 4, 5, 6], None),
        (3, &[0, 1, 2, 3, 4, 5, 7, 9], None),
        (3, &[0, 1, 2, 3, 4, 5], None),
        (3, &[0, 1, 2, 3, 4, 5], Some(0)),
        (3, &[0, 1, 2, 3, 4, 5], Some(6)),
        (3, &[0, 1, 2, 3, 4, 5, 6], Some(9)),
        (3, &[0, 1, 2, 3, 4, 5, 6], Some(10)),
        (3, &[0, 1, 2, 3, 4, 5, 6], Some(11)),
        (17, &[], None),
        (18, &[], None),
        (13, &[0, 2, 11, 16], None),
        (
            3,
            &[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16],
            None,
        ),
    ];
    for &(limit, skip, stop) in cases {
        let skipped: Vec<_> = skip.iter().map(|&pos| key(order[pos])).collect();
        let stop_key = stop.map(|pos| key(order[pos]));
        let allowed: Vec<_> = (0..stop.unwrap_or(order.len()))
            .filter(|pos| !skip.contains(pos))
            .collect();
        let visited_until_stop = stop.map_or(order.len(), |pos| pos + 1);
        let nth = limit
            .checked_sub(1)
            .and_then(|i| allowed.get(i))
            .map(|pos| pos + 1);
        let value_end = nth.unwrap_or(visited_until_stop);
        let key_end = nth
            .map_or(visited_until_stop, |rank| rank.div_ceil(limit) * limit)
            .min(visited_until_stop);
        let visited = |len| order[..len].iter().map(|&i| key(i)).collect::<Vec<_>>();
        let pairs: Vec<_> = allowed
            .iter()
            .copied()
            .take_while(|&pos| pos < value_end)
            .map(|pos| [key(order[pos]), value(order[pos])])
            .collect();
        let keys: Vec<_> = allowed
            .iter()
            .copied()
            .take_while(|&pos| pos < key_end)
            .map(|pos| key(order[pos]))
            .collect();
        push(
            &mut rows,
            case,
            json!([
                "storage",
                layout,
                ["filteredRange", start, end, limit, skipped, stop_key],
                ["filteredRangeKeys", start, end, limit, skipped, stop_key]
            ]),
            json!([[pairs, visited(value_end)], [keys, visited(key_end)]]),
            json!([]),
        );
    }
    verify_schedule(rows);
}

#[test]
fn binary_ascending() {
    scan("binary", false, "FILTER-BA");
}
#[test]
fn binary_descending() {
    scan("binary", true, "FILTER-BD");
}
#[test]
fn signed_ascending() {
    scan("int64", false, "FILTER-SA");
}
#[test]
fn signed_descending() {
    scan("int64", true, "FILTER-SD");
}

fn verify_schedule(rows: Vec<Value>) {
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let store = tempfile::tempdir().unwrap();
        fs::create_dir(store.path().join("db")).unwrap();
        let mut offset = 0;
        for batch in rows.split_inclusive(|row| row["op"][0] == "restart") {
            let actual = run_batch(&exe, store.path(), batch);
            let expected = &want[offset..offset + batch.len()];
            compare(expected, &actual).unwrap();
            for (i, row) in actual.iter().enumerate() {
                if row["reads"] == json!([]) {
                    continue;
                }
                let reject = |wrong: Value| {
                    assert!(super::reply::compare(&expected[i..=i], &[wrong]).is_err())
                };
                if row["case"] == "FILTER-COUNT" {
                    for slot in 0..4 {
                        let mut wrong = row.clone();
                        wrong["reads"][slot] = json!([10002, 10000, 10001, 10000][slot]);
                        reject(wrong);
                    }
                } else {
                    for overload in 0..2 {
                        for stream in 0..2 {
                            let mut wrong = row.clone();
                            let sequence = wrong["reads"][overload][stream].as_array_mut().unwrap();
                            match sequence.len() {
                                0 => sequence.push(json!("extra")),
                                1 => sequence.clear(),
                                _ => sequence.swap(0, 1),
                            }
                            reject(wrong);
                        }
                    }
                    if row["reads"][0][0].as_array().unwrap().len()
                        < row["reads"][1][0].as_array().unwrap().len()
                    {
                        let mut wrong = row.clone();
                        wrong["reads"][1][0] = json!(row["reads"][0][0]
                            .as_array()
                            .unwrap()
                            .iter()
                            .map(|pair| pair[0].clone())
                            .collect::<Vec<_>>());
                        wrong["reads"][1][1] = row["reads"][0][1].clone();
                        reject(wrong);
                    }
                }
            }
            offset += batch.len();
        }
        assert_eq!(offset, want.len());
    }
}

#[test]
fn public_matching_count_crosses_a_partial_ten_thousand_row_page() {
    let mut rows = vec![];
    let peers: Vec<_> = (1..=10_002).collect();
    for group in peers.chunks(500) {
        let mut setup = vec![json!("reindex")];
        setup.extend(group.iter().map(|id| json!(["seed", id, 0, id])));
        push(
            &mut rows,
            "FILTER-COUNT",
            Value::Array(setup),
            json!([]),
            json!([]),
        );
    }
    push(
        &mut rows,
        "FILTER-COUNT",
        json!(["reindex", ["contacts", peers]]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        "FILTER-COUNT",
        json!([
            "reindex",
            ["matching", 0, [], []],
            ["matching", 0, [], [5000]],
            ["matching", 0, [], [5000, 5001]],
            ["matching", 0, [], [5000, 5001, 5002]]
        ]),
        json!([10000, 10001, 10000, 9999]),
        json!([]),
    );
    verify_schedule(rows);
}
