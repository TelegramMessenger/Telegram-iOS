use super::*;
use std::collections::BTreeSet;

struct Message {
    time: i32,
    text: &'static str,
    tags: u32,
    version: u32,
}

#[derive(Default)]
struct History {
    messages: BTreeMap<i32, Message>,
    removed: BTreeSet<i32>,
    times: BTreeSet<i32>,
    actions: Vec<Value>,
}

impl History {
    fn write(&mut self, op: &str, key: i32, time: i32, text: &'static str, tags: u32) {
        self.actions.push(json!([op, key, time, text, null, tags]));
        self.times.insert(time);
        let version = match self.messages.get(&key) {
            Some(previous) => previous.version + 1,
            None if op == "edit" => return,
            None => 0,
        };
        self.messages.insert(
            key,
            Message {
                time,
                text,
                tags,
                version,
            },
        );
    }

    fn remove(&mut self, key: i32) {
        self.actions.push(json!(["delete", [key]]));
        self.messages.remove(&key);
        self.removed.insert(key);
    }

    fn trim(&mut self, first: i32, last: i32) {
        self.actions.push(json!(["deleteRange", first, last]));
        self.messages.retain(|key, _| !(first..=last).contains(key));
        self.removed.extend(first..=last);
    }

    fn observe(&mut self, rows: &mut Vec<Value>, case: &str) {
        let mut op = vec![json!("messages"), json!(17), json!(0)];
        op.append(&mut self.actions);
        let mut reads = Vec::new();
        let mut expect = |query, result| {
            op.push(query);
            reads.push(result);
        };
        let ids: Vec<_> = self.messages.keys().copied().collect();
        expect(json!(["ids", 1, 9, 0, false]), json!(ids));
        expect(
            json!(["ids", 1, 9, 2, true]),
            json!(ids.iter().rev().take(2).collect::<Vec<_>>()),
        );
        let mut order: Vec<_> = self
            .messages
            .iter()
            .map(|(&key, msg)| (msg.time, key))
            .collect();
        order.sort_unstable();
        for (offset, (_, key)) in order.iter().rev().enumerate() {
            expect(json!(["at", offset]), json!(key));
        }
        expect(json!(["at", order.len()]), Value::Null);
        for time in &self.times {
            let first = order.iter().find(|(t, _)| t == time).map(|(_, key)| key);
            expect(json!(["exact", time]), json!(first));
        }
        for key in [2, 3, 4, 6] {
            expect(json!(["recent", key]), json!(self.removed.contains(&key)));
        }
        let focus = self
            .messages
            .get(&4)
            .map(|msg| json!([17, 0, 4, msg.time, msg.text, null, msg.tags, msg.version]));
        expect(json!(["get", 4]), json!(focus));
        push(rows, case, Value::Array(op), Value::Array(reads), json!([]));
    }
}

fn scenario(
    id: &str,
    layout: &str,
    mutation: &str,
    followup: &str,
    payload: &str,
    persistence: &str,
) {
    let mut rows = vec![];
    let mut history = History::default();
    let neighbors: &[(i32, i32)] = match layout {
        "ascending" => &[(2, 20), (6, 60)],
        "descending" => &[(2, 60), (6, 20)],
        "tied" => &[(2, 40), (6, 40)],
        "sparse" => &[(1, 20), (6, 60), (9, 70)],
        _ => unreachable!(),
    };
    let text = match payload {
        "empty" => "",
        "unicode" => "東京 👩🏽‍🚀 مرحبا",
        "multiline" => "line one\r\n\tline two\n",
        _ => unreachable!(),
    };
    for &(key, time) in neighbors {
        history.write("add", key, time, "neighbor", 0);
    }
    history.write("add", 4, 40, text, 1);
    history.observe(&mut rows, id);

    match mutation {
        "replay" => history.write("add", 4, 40, "replayed", 2),
        "earlier" => history.write("edit", 4, 10, text, 1),
        "later" => history.write("edit", 4, 80, text, 1),
        "tie" => history.write("edit", 4, history.messages[&6].time, "tied", 1),
        "undo" => {
            history.write("edit", 4, 50, "temporary", 2);
            history.write("edit", 4, 40, text, 1);
        }
        "replace" => {
            history.remove(4);
            history.write("add", 4, 35, "replacement", 0);
        }
        _ => unreachable!(),
    }
    history.observe(&mut rows, id);

    match followup {
        "trim" => history.trim(2, 4),
        "remove" => {
            history.remove(4);
            history.write("edit", 4, 55, "late edit", 2);
        }
        "restore" => {
            history.trim(3, 6);
            history.write("add", 4, 40, text, 1);
        }
        "retag" => {
            let current = &history.messages[&4];
            history.write("edit", 4, current.time, current.text, 3);
        }
        _ => unreachable!(),
    }
    history.observe(&mut rows, id);
    match persistence {
        "warm" => (),
        "reopen" => {
            push(&mut rows, id, json!(["restart"]), json!([]), json!([]));
            history.removed.clear();
        }
        _ => unreachable!(),
    }
    history.observe(&mut rows, id);
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/message_matrix.rs"));
