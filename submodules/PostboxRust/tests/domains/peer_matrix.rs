use super::*;

#[derive(Clone, Copy, Default)]
struct Settings {
    current: Option<(i32, Option<i32>)>,
    pending: Option<i32>,
}

impl Settings {
    fn override_value(self) -> Option<(i32, Option<i32>)> {
        self.pending.map(|value| (value, None))
    }

    fn deadline(self) -> Option<i32> {
        self.current.and_then(|(_, deadline)| deadline)
    }

    fn seed(self, peer: i32, commands: &mut Vec<Value>) {
        if let Some((value, deadline)) = self.current {
            commands.push(json!(["currentSettings", peer, value, deadline]));
        }
        if let Some(value) = self.pending {
            commands.push(json!(["pendingSettings", peer, value]));
        }
    }
}

fn earliest(peers: &[Settings; 2]) -> Option<i32> {
    peers.iter().filter_map(|entry| entry.deadline()).min()
}

fn snapshot(rows: &mut Vec<Value>, id: &str, peers: &[Settings; 2]) {
    let mut actions = vec![json!("peers"), json!("tx")];
    let mut reads = vec![];
    let mut all = json!({});
    let mut pending = json!({});
    for (index, entry) in peers.iter().enumerate() {
        let peer = index + 1;
        let effective = entry.override_value().or(entry.current);
        actions.push(json!(["readSettings", peer]));
        reads.push(json!([effective, entry.override_value()]));
        if let Some(setting) = effective {
            all[peer.to_string()] = json!(setting);
        }
        if let Some(setting) = entry.override_value() {
            pending[peer.to_string()] = json!(setting);
        }
    }
    actions.push(json!(["allSettings"]));
    reads.push(all);
    for cutoff in [9, 10, 29, 30, 49, 50] {
        let mut due = json!({});
        for (index, entry) in peers.iter().enumerate() {
            if let Some((value, Some(deadline))) = entry.current {
                if deadline <= cutoff {
                    due[(index + 1).to_string()] = json!([value, deadline]);
                }
            }
        }
        actions.push(json!(["dueSettings", cutoff]));
        reads.push(due);
    }
    push(
        rows,
        id,
        Value::Array(actions),
        Value::Array(reads),
        json!([]),
    );
    push(
        rows,
        id,
        json!(["peers", "watch", "pending"]),
        json!([pending]),
        json!([]),
    );
    push(
        rows,
        id,
        json!(["peers", "watch", "behavior"]),
        json!([earliest(peers)]),
        json!([]),
    );
}

fn scenario(id: &str, initial: &str, server: &str, local: &str, neighbor: &str, storage: &str) {
    let first = match initial {
        "absent" => Settings::default(),
        "permanent" => Settings {
            current: Some((1, None)),
            pending: None,
        },
        "timed" => Settings {
            current: Some((1, Some(30))),
            pending: None,
        },
        "pending" => Settings {
            current: None,
            pending: Some(4),
        },
        "masked" => Settings {
            current: Some((1, Some(30))),
            pending: Some(4),
        },
        _ => panic!("unexpected initial settings {initial}"),
    };
    let second = match neighbor {
        "absent" => Settings::default(),
        "timed" => Settings {
            current: Some((7, Some(30))),
            pending: None,
        },
        "masked" => Settings {
            current: Some((7, Some(30))),
            pending: Some(0),
        },
        _ => panic!("unexpected neighbor {neighbor}"),
    };
    let mut rows = vec![];
    let mut setup = vec![json!("peers"), json!("tx")];
    first.seed(1, &mut setup);
    second.seed(2, &mut setup);
    push(&mut rows, id, Value::Array(setup), json!([]), json!([]));
    let before = [first, second];
    snapshot(&mut rows, id, &before);

    let deadline = match server {
        "disable" => None,
        "earlier" => Some(10),
        "same_deadline" => Some(30),
        "later" => Some(50),
        _ => panic!("unexpected server update {server}"),
    };
    let mut update = vec![
        json!("peers"),
        json!("tx"),
        json!(["currentSettings", 1, 2, deadline]),
        json!(["readSettings", 1]),
    ];
    let current = Some((2, deadline));
    let pending = match local {
        "preserve" => first.pending,
        "mute" => Some(4),
        "unmute" => Some(0),
        "cancel" => None,
        _ => panic!("unexpected local update {local}"),
    };
    if local != "preserve" {
        update.push(json!(["pendingSettings", 1, pending]));
    }
    let after = [Settings { current, pending }, second];
    let previous_override = first.override_value();
    push(
        &mut rows,
        id,
        Value::Array(update),
        json!([[previous_override.or(current), previous_override]]),
        json!([]),
    );
    let events = if earliest(&before) == earliest(&after) {
        json!([])
    } else {
        json!([earliest(&after)])
    };
    push(&mut rows, id, json!(["peers", "events"]), events, json!([]));
    match storage {
        "warm" => (),
        "reopen" => push(&mut rows, id, json!(["restart"]), json!([]), json!([])),
        _ => panic!("unexpected storage mode {storage}"),
    }
    snapshot(&mut rows, id, &after);
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/peer_matrix.rs"));
