use super::*;

const PEER: i64 = 7;
const PEER_WITH_SAME_LOCAL_ID: i64 = (1 << 32) | PEER;

#[derive(Clone, Copy)]
enum StateKey {
    Local,
    Group(i32),
    Peer(i64),
}

type StoryState = Option<(&'static str, i32)>;

impl StateKey {
    fn write(self, state: StoryState) -> Value {
        let payload = state.map(|(payload, _)| payload);
        match self {
            Self::Local => json!(["putLocal", payload]),
            Self::Group(group) => json!(["putGroupState", group, payload]),
            Self::Peer(peer) => json!(["putPeer", peer, payload, state.map(|(_, seen)| seen)]),
        }
    }

    fn read(self) -> Value {
        match self {
            Self::Local => json!(["local"]),
            Self::Group(group) => json!(["groupState", group]),
            Self::Peer(peer) => json!(["peer", peer]),
        }
    }

    fn read_value(self, state: StoryState) -> Value {
        match (self, state) {
            (Self::Peer(_), Some((payload, seen))) => json!([payload, seen]),
            _ => Self::view_value(state),
        }
    }

    fn view_value(state: StoryState) -> Value {
        json!(state.map(|(payload, _)| payload))
    }
}

struct CompanionChange {
    write: Value,
    read: Value,
    read_value: Value,
    view: Value,
    view_value: Value,
}

impl CompanionChange {
    fn new(name: &str, other_group: i32) -> Self {
        match name {
            "peer_state" => Self {
                write: json!(["putPeer", PEER_WITH_SAME_LOCAL_ID, "cafe", 12]),
                read: json!(["peer", PEER_WITH_SAME_LOCAL_ID]),
                read_value: json!(["cafe", 12]),
                view: json!(["peer", PEER_WITH_SAME_LOCAL_ID]),
                view_value: json!("cafe"),
            },
            "group_membership" => Self {
                write: json!([
                    "replaceGroup",
                    other_group,
                    "d00d",
                    [PEER_WITH_SAME_LOCAL_ID, PEER, PEER]
                ]),
                read: json!(["group", other_group]),
                read_value: json!(["d00d", [PEER, PEER_WITH_SAME_LOCAL_ID]]),
                view: json!(["group", other_group]),
                view_value: json!([PEER, PEER_WITH_SAME_LOCAL_ID]),
            },
            "story_payload" => Self {
                write: json!(["putStory", PEER, 11, "1122"]),
                read: json!(["story", PEER, 11]),
                read_value: json!("1122"),
                view: json!(["story", PEER, 11]),
                view_value: json!("1122"),
            },
            "story_items" => {
                let items = json!([[11, "ab", 99, true, false]]);
                Self {
                    write: json!(["replaceItems", PEER, items]),
                    read: json!(["items", PEER]),
                    read_value: items.clone(),
                    view: json!(["items", PEER]),
                    view_value: items,
                }
            }
            _ => unreachable!(),
        }
    }
}

fn request(rows: &mut Vec<Value>, id: &str, operation: &str, args: Vec<Value>, expected: Value) {
    let mut op = vec![json!("stories"), json!(operation)];
    op.extend(args);
    push(rows, id, json!(op), expected, json!([]));
}

fn restart(rows: &mut Vec<Value>, id: &str) {
    push(rows, id, json!(["restart"]), json!([]), json!([]));
}

fn scenario(
    id: &str,
    target: &str,
    baseline: &str,
    transition: &str,
    companion: &str,
    session: &str,
) {
    let key = match target {
        "local" => StateKey::Local,
        "hidden" => StateKey::Group(0),
        "filtered" => StateKey::Group(1),
        "peer" => StateKey::Peer(PEER),
        _ => unreachable!(),
    };
    let initial = match baseline {
        "missing" => None,
        "zero" => Some(("00", i32::MIN)),
        "embedded" => Some(("de00ad00ff00", 11)),
        "long" => Some(("0123456789abcdeffedcba987654321000ff11", i32::MAX)),
        _ => unreachable!(),
    };
    let replacement = Some(("5a00", 2));
    let writes = match transition {
        "clear" => vec![None],
        "replace" => vec![replacement],
        "clear_restore" => vec![None, initial],
        "replace_restore" => vec![replacement, initial],
        _ => unreachable!(),
    };
    let group = match key {
        StateKey::Group(index) => Some(index),
        _ => None,
    };
    let companion = CompanionChange::new(companion, if group == Some(0) { 1 } else { 0 });

    let mut rows = vec![];
    let mut seed = vec![];
    if let Some(group) = group {
        seed.push(json!(["replaceGroup", group, null, [9]]));
    }
    if initial.is_some() {
        seed.push(key.write(initial));
    }
    seed.push(key.read());
    request(
        &mut rows,
        id,
        "tx",
        seed,
        json!([[key.read_value(initial)], []]),
    );

    if session == "reopen" {
        restart(&mut rows, id);
    }
    request(
        &mut rows,
        id,
        "watch",
        vec![key.read()],
        json!([[StateKey::view_value(initial)]]),
    );

    let mut actions = vec![key.read(), companion.write];
    let mut reads = vec![key.read_value(initial)];
    for value in writes.iter().copied() {
        actions.extend([key.write(value), key.read()]);
        reads.push(key.read_value(value));
    }
    let final_state = *writes.last().unwrap();
    actions.push(companion.read);
    reads.push(companion.read_value);
    if let Some(group) = group {
        actions.push(json!(["group", group]));
        reads.push(json!([StateKey::view_value(final_state), [9]]));
    }
    let final_value = StateKey::view_value(final_state);
    let updates = if StateKey::view_value(initial) == final_value {
        json!([])
    } else {
        json!([[final_value]])
    };
    request(&mut rows, id, "tx", actions, json!([reads, updates]));

    if session == "reopen" {
        restart(&mut rows, id);
    }
    let mut keys = vec![key.read(), companion.view];
    let mut snapshot = vec![final_value, companion.view_value];
    if let Some(group) = group {
        keys.push(json!(["group", group]));
        snapshot.push(json!([9]));
    }
    request(&mut rows, id, "snapshot", keys, json!(snapshot));
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/story_matrix.rs"));
