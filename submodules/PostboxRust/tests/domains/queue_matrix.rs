use super::*;

struct Message<'a> {
    key: (&'static str, i32, i32),
    delivery: Option<&'a str>,
    action: Option<&'static str>,
}

impl Message<'_> {
    fn delete(&mut self) -> Value {
        self.delivery = None;
        self.action = None;
        json!(["delete", self.key])
    }

    fn set_action(&mut self, action: Option<&'static str>) -> Value {
        self.action = action;
        json!(["pending-set", 1, self.key, action])
    }
}

fn snapshot(rows: &mut Vec<Value>, id: &str, messages: [&Message; 2]) {
    let mut queued = Vec::new();
    let mut failed = BTreeMap::new();
    let mut pending = Vec::new();
    let mut counts = BTreeMap::new();
    for message in messages {
        let (peer, namespace, number) = message.key;
        let peer_failures = failed.entry(peer).or_insert_with(Vec::new);
        match message.delivery {
            Some("unsent" | "sending") => queued.push(message.key),
            Some("failed" | "failed-unsent") => {
                queued.push(message.key);
                peer_failures.push(message.key);
            }
            Some("sent") | None => (),
            other => panic!("unknown delivery state {other:?}"),
        }
        let count = counts.entry((peer, namespace)).or_insert(0);
        if let Some(payload) = message.action {
            pending.push(json!([peer, namespace, number, payload]));
            *count += 1;
        }
    }
    let mut query = vec![
        json!("ops"),
        json!("tx"),
        json!(["outbox"]),
        json!(["pending-list", 1]),
    ];
    let mut reads = vec![json!(queued), json!(pending)];
    for (peer, entries) in failed {
        query.push(json!(["failed-list", peer]));
        reads.push(json!(entries));
    }
    for ((peer, namespace), count) in counts {
        query.push(json!(["pending-count", 1, peer, namespace]));
        reads.push(json!(count));
    }
    push(rows, id, json!(query), json!(reads), json!([]));
}

fn scenario(
    id: &str,
    initial: &str,
    transition: &str,
    neighbor: &str,
    followup: &str,
    persistence: &str,
) {
    let mut rows = Vec::new();
    let mut target = Message {
        key: ("51", 0, 7),
        delivery: Some(if initial == "failed_unsent" {
            "failed-unsent"
        } else {
            initial
        }),
        action: Some("target"),
    };
    let mut other = Message {
        key: match neighbor {
            "adjacent" => ("51", 0, 8),
            "namespace" => ("51", 1, 7),
            "peer" => ("52", 0, 7),
            _ => panic!("unknown neighbor {neighbor}"),
        },
        delivery: Some("unsent"),
        action: Some("neighbor"),
    };
    push(
        &mut rows,
        id,
        json!([
            "ops",
            "tx",
            ["add", other.key, other.delivery],
            ["add", target.key, target.delivery],
            ["pending-set", 1, other.key, other.action],
            ["pending-set", 1, target.key, target.action]
        ]),
        json!([]),
        json!([]),
    );
    snapshot(&mut rows, id, [&target, &other]);
    target.delivery = Some(transition);
    push(
        &mut rows,
        id,
        json!(["ops", "tx", ["update", target.key, transition]]),
        json!([]),
        json!([]),
    );
    snapshot(&mut rows, id, [&target, &other]);
    let operation = match followup {
        "delete_target" => target.delete(),
        "delete_neighbor" => other.delete(),
        "clear_action" => target.set_action(None),
        "replace_action" => target.set_action(Some("revised")),
        _ => panic!("unknown followup {followup}"),
    };
    push(
        &mut rows,
        id,
        json!(["ops", "tx", operation]),
        json!([]),
        json!([]),
    );
    match persistence {
        "live" => (),
        "reopen" => push(&mut rows, id, json!(["restart"]), json!([]), json!([])),
        _ => panic!("unknown persistence {persistence}"),
    }
    snapshot(&mut rows, id, [&target, &other]);
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/queue_matrix.rs"));
