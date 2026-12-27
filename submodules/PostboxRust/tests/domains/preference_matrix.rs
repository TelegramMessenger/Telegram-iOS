use super::*;

type Entries = BTreeMap<&'static str, &'static str>;

fn scenario(
    id: &str,
    initial: &str,
    change: &str,
    observation: &str,
    keys: &str,
    persistence: &str,
) {
    let (key, other) = match keys {
        "adjacent" => ("01", "02"),
        "prefix" => ("10", "1000"),
        "high_bit" => ("ff", "80"),
        _ => unreachable!(),
    };
    let mut state = Entries::new();
    match initial {
        "missing" => (),
        "existing" => {
            state.insert(key, "aa");
        }
        "same" => {
            state.insert(key, "bb");
        }
        "other_only" => {
            state.insert(other, "cc");
        }
        _ => unreachable!(),
    }
    let mut rows = Vec::new();
    let mut seed = vec![json!("tx")];
    for (k, v) in &state {
        seed.push(json!(["put", k, v]));
    }
    push(&mut rows, id, Value::Array(seed), json!([]), json!([]));
    let watched = match observation {
        "target" => vec![key],
        "neighbor" => vec![other],
        "combined" | "disposed" => vec![other, key],
        _ => unreachable!(),
    };
    let snapshot = |entries: &Entries| {
        entries
            .iter()
            .filter(|(k, _)| watched.contains(k))
            .map(|(&k, &v)| (k, v))
            .collect::<Entries>()
    };
    let mut watch = vec![json!("watch")];
    watch.extend(watched.iter().map(|k| json!(k)));
    push(
        &mut rows,
        id,
        Value::Array(watch),
        json!([]),
        json!([snapshot(&state)]),
    );
    if observation == "disposed" {
        push(&mut rows, id, json!(["unwatch"]), json!([]), json!([]));
    }
    let prior = state.get(key).copied();
    let scan = state.values().copied().collect::<Vec<_>>();
    let mut commands = vec![json!("tx"), json!(["get", key])];
    let mut reads = vec![json!(prior)];
    let changes = match change {
        "insert" | "replace" => vec![Some("bb")],
        "delete" => vec![None],
        "restore" => vec![Some("dd"), prior],
        "transient" => vec![None, Some("ee"), None],
        _ => unreachable!(),
    };
    let mut changed = false;
    for next in changes {
        let old = state.get(key).copied();
        changed |= old != next && watched.contains(&key);
        if let Some(value) = next {
            if change == "replace" {
                commands.push(json!(["replace", key, value]));
                reads.push(json!(old));
            } else {
                commands.push(json!(["put", key, value]));
            }
            state.insert(key, value);
        } else {
            commands.push(json!(["delete", key]));
            state.remove(key);
        }
        commands.push(json!(["get", key]));
        reads.push(json!(next));
    }
    commands.push(json!(["scan"]));
    reads.push(json!(scan));
    let events = if changed && observation != "disposed" {
        json!([snapshot(&state)])
    } else {
        json!([])
    };
    push(
        &mut rows,
        id,
        Value::Array(commands),
        Value::Array(reads),
        events,
    );
    match persistence {
        "live" => (),
        "reopen" => push(&mut rows, id, json!(["restart"]), json!([]), json!([])),
        _ => unreachable!(),
    }
    let events = if persistence == "live" && observation != "disposed" && watched.contains(&other) {
        let mut updated = state.clone();
        updated.insert(other, "fe");
        json!([snapshot(&updated)])
    } else {
        json!([])
    };
    push(
        &mut rows,
        id,
        json!([
            "tx",
            ["get", key],
            ["get", other],
            ["scan"],
            ["put", other, "fe"],
            ["get", other]
        ]),
        json!([
            state.get(key),
            state.get(other),
            state.values().collect::<Vec<_>>(),
            "fe"
        ]),
        events,
    );
    check(rows);
}
include!(concat!(env!("OUT_DIR"), "/preference_matrix.rs"));
