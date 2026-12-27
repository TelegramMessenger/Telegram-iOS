use super::*;

type Entry = (&'static str, &'static str);
const SEED: [Entry; 4] = [("00", "aa"), ("01", "bb"), ("ff", "cc"), ("ff00", "dd")];

#[derive(Default)]
struct Transaction {
    actions: Vec<Value>,
    reads: Vec<Value>,
    changed: bool,
}

impl Transaction {
    fn inspect(&mut self, model: &[Entry]) {
        self.actions.push(json!(["orderedIds", 1]));
        self.reads
            .push(json!(model.iter().map(|entry| entry.0).collect::<Vec<_>>()));
        self.actions.push(json!(["orderedItems", 1]));
        self.reads.push(json!(model));
        for key in ["00", "01", "ff", "ff00", "0000", "ee", "ee00"] {
            self.actions.push(json!(["orderedGet", 1, key]));
            self.reads
                .push(json!(model.iter().find(|entry| entry.0 == key)));
        }
    }

    fn commit(self, rows: &mut Vec<Value>, id: &str, model: &[Entry]) {
        let mut op = vec![json!("lists"), json!("tx")];
        op.extend(self.actions);
        push(
            rows,
            id,
            Value::Array(op),
            Value::Array(self.reads),
            json!([]),
        );
        let snapshots = if self.changed {
            json!([[model]])
        } else {
            json!([])
        };
        push(rows, id, json!(["lists", "drain"]), snapshots, json!([]));
    }
}

fn watch(rows: &mut Vec<Value>, id: &str, model: &[Entry]) {
    push(
        rows,
        id,
        json!(["lists", "watch", [["ordered", 1]]]),
        json!([[model]]),
        json!([]),
    );
}

fn scenario(id: &str, seed: &str, sequence: &str, capacity: &str, followup: &str, boundary: &str) {
    let count = match seed {
        "empty" => 0,
        "singleton" => 1,
        "pair" => 2,
        "full" => SEED.len(),
        _ => panic!("unknown seed {seed}"),
    };
    let moves: &[Entry] = match sequence {
        "refresh" => &[("00", "11"), ("00", "22")],
        "promote" => &[("01", "33"), ("ff", "44")],
        "prefix" => &[("0000", "55"), ("00", "66")],
        "churn" => &[("ee", "77"), ("ee00", "88")],
        "restore" => &[("ee", "99"), ("ff00", "aa")],
        _ => panic!("unknown sequence {sequence}"),
    };
    let limit = match capacity {
        "one" => Some(1),
        "three" => Some(3),
        "unbounded" => None,
        _ => panic!("unknown capacity {capacity}"),
    };
    let mut model = SEED[..count].to_vec();
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["lists", "tx", ["orderedReplace", 1, model]]),
        json!([]),
        json!([]),
    );
    watch(&mut rows, id, &model);
    let mut tx = Transaction::default();
    for &item in moves {
        tx.actions.push(json!(["orderedFront", 1, item, limit]));
        let old_count = model.len();
        model.retain(|entry| entry.0 != item.0);
        if model.len() == old_count && limit.is_some_and(|max| old_count >= max) {
            model.pop();
        }
        model.insert(0, item);
        tx.changed = true;
        tx.inspect(&model);
    }
    match boundary {
        "atomic" => (),
        "separate" | "reopen" => {
            tx.commit(&mut rows, id, &model);
            tx = Transaction::default();
            if boundary == "reopen" {
                push(&mut rows, id, json!(["restart"]), json!([]), json!([]));
                watch(&mut rows, id, &model);
            }
        }
        _ => panic!("unknown boundary {boundary}"),
    }
    match followup {
        "remove" => {
            tx.actions.push(json!(["orderedRemove", 1, "00"]));
            let old_count = model.len();
            model.retain(|entry| entry.0 != "00");
            tx.changed |= old_count != model.len();
        }
        "update" => {
            tx.actions.push(json!(["orderedUpdate", 1, "ff00", "abcd"]));
            if let Some(entry) = model.iter_mut().find(|entry| entry.0 == "ff00") {
                entry.1 = "abcd";
                tx.changed = true;
            }
        }
        "replace" => {
            model = vec![("ff00", "12"), ("0000", "34")];
            tx.actions.push(json!(["orderedReplace", 1, model]));
            tx.changed = true;
        }
        _ => panic!("unknown followup {followup}"),
    }
    tx.inspect(&model);
    tx.commit(&mut rows, id, &model);
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/list_matrix.rs"));
