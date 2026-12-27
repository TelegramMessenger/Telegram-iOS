use super::*;

struct ExternalTrace {
    case: &'static str,
    rows: Vec<Value>,
}

impl ExternalTrace {
    fn new(case: &'static str) -> Self {
        Self {
            case,
            rows: Vec::new(),
        }
    }

    fn step(&mut self, args: Vec<Value>, reads: Value) {
        let mut op = vec![json!("external")];
        op.extend(args);
        push(
            &mut self.rows,
            self.case,
            Value::Array(op),
            reads,
            json!([]),
        );
    }

    fn command(&mut self, command: &str, name: &str) {
        self.step(vec![json!(command), json!(name)], json!([]));
    }

    fn tx(&mut self, handle: &str, operations: Vec<Value>, reads: Value) {
        let mut args = vec![json!("tx"), json!(handle)];
        args.extend(operations);
        self.step(args, reads);
    }

    fn watch(&mut self, name: &str, handle: &str, query: Value) {
        self.step(
            vec![json!("watch"), json!(name), json!(handle), query],
            json!([]),
        );
    }

    fn drain(&mut self, names: &[&str], samples: Value) {
        let mut args = vec![json!("drain")];
        args.extend(names.iter().map(|name| json!(name)));
        self.step(args, samples);
    }

    fn restart(&mut self) {
        push(
            &mut self.rows,
            self.case,
            json!(["restart"]),
            json!([]),
            json!([]),
        );
    }

    fn check(self) {
        check(self.rows);
    }
}

fn storage_reads() -> Vec<Value> {
    vec![
        json!(["sequence"]),
        json!(["get", "01"]),
        json!(["get", "02"]),
        json!(["keychain", "fixture.external"]),
        json!(["notices"]),
    ]
}

#[test]
fn external_transactions_reload_new_tables_and_invalidate_cached_preferences() {
    let mut trace = ExternalTrace::new("D04-external-cache");
    trace.command("open", "writer");
    trace.command("open", "reader");
    trace.tx(
        "reader",
        storage_reads(),
        json!(["0", null, null, null, {}]),
    );
    trace.tx(
        "writer",
        vec![
            json!(["sequence"]),
            json!(["put", "01", "aa"]),
            json!(["putKeychain", "fixture.external", "000102"]),
            json!(["putNotice", "a0", "01", "1111"]),
        ],
        json!(["0"]),
    );
    trace.tx(
        "reader",
        storage_reads(),
        json!(["1", "aa", null, "000102", {"a001":"1111"}]),
    );
    trace.tx("writer", vec![], json!([]));
    trace.tx(
        "reader",
        storage_reads(),
        json!(["1", "aa", null, "000102", {"a001":"1111"}]),
    );
    trace.tx("writer", vec![json!(["put", "01", "bb"])], json!([]));
    trace.tx(
        "writer",
        vec![
            json!(["put", "01", null]),
            json!(["put", "02", ""]),
            json!(["putKeychain", "fixture.external", "80ff"]),
            json!(["putNotice", "a0", "01", null]),
        ],
        json!([]),
    );
    trace.tx(
        "reader",
        storage_reads(),
        json!(["2", null, "", "80ff", {}]),
    );
    trace.tx(
        "reader",
        storage_reads(),
        json!(["2", null, "", "80ff", {}]),
    );

    trace.command("open", "late");
    trace.tx("late", storage_reads(), json!(["0", null, "", "80ff", {}]));
    trace.tx(
        "reader",
        vec![
            json!(["sequence"]),
            json!(["put", "02", "c0"]),
            json!(["putNotice", "a0", "02", "2222"]),
        ],
        json!(["2"]),
    );
    for handle in ["writer", "late"] {
        trace.tx(
            handle,
            storage_reads(),
            json!(["1", null, "c0", "80ff", {"a002":"2222"}]),
        );
    }
    for handle in ["writer", "reader", "late"] {
        trace.command("close", handle);
    }
    trace.restart();
    trace.command("open", "reader");
    trace.tx(
        "reader",
        storage_reads(),
        json!(["0", null, "c0", "80ff", {"a002":"2222"}]),
    );
    trace.command("close", "reader");
    trace.check();
}

#[test]
fn external_unsent_view_refreshes_on_reader_transaction_and_disposes() {
    let mut trace = ExternalTrace::new("D04-external-unsent");
    let first_message = json!(["120", 0, 1]);
    let other_message = json!(["120", 0, 2]);
    let later_message = json!(["120", 0, 3]);
    trace.command("open", "writer");
    trace.command("open", "reader");
    trace.watch("writer-outbox", "writer", json!(["unsent"]));
    trace.watch("reader-outbox", "reader", json!(["unsent"]));
    trace.drain(&["writer-outbox", "reader-outbox"], json!([[[]], [[]]]));

    trace.tx(
        "writer",
        vec![
            json!(["addMessage", first_message, true]),
            json!(["addMessage", other_message, false]),
        ],
        json!([]),
    );
    trace.drain(
        &["writer-outbox", "reader-outbox"],
        json!([[[first_message]], []]),
    );
    trace.tx(
        "reader",
        vec![
            json!(["sequence"]),
            json!(["outbox"]),
            json!(["messageExists", other_message]),
        ],
        json!(["1", [first_message], true]),
    );
    trace.drain(
        &["writer-outbox", "reader-outbox"],
        json!([[], [[first_message]]]),
    );
    trace.tx("writer", vec![json!(["put", "09", "abcd"])], json!([]));
    trace.tx("reader", vec![json!(["sequence"])], json!(["2"]));
    trace.drain(&["writer-outbox", "reader-outbox"], json!([[], []]));

    trace.command("unwatch", "reader-outbox");
    trace.tx(
        "writer",
        vec![
            json!(["deleteMessage", first_message]),
            json!(["addMessage", later_message, true]),
            json!(["recentlyDeleted", first_message]),
        ],
        json!([true]),
    );
    trace.tx(
        "reader",
        vec![
            json!(["sequence"]),
            json!(["outbox"]),
            json!(["messageExists", first_message]),
            json!(["recentlyDeleted", first_message]),
        ],
        json!(["3", [later_message], false, false]),
    );
    trace.drain(
        &["writer-outbox", "reader-outbox"],
        json!([[[later_message]], []]),
    );

    trace.watch("reader-resubscribed", "reader", json!(["unsent"]));
    trace.drain(&["reader-resubscribed"], json!([[[later_message]]]));
    trace.command("close", "reader");
    trace.tx(
        "writer",
        vec![json!(["deleteMessage", later_message])],
        json!([]),
    );
    trace.command("open", "reader");
    trace.watch("reader-reopened", "reader", json!(["unsent"]));
    trace.drain(
        &["writer-outbox", "reader-resubscribed", "reader-reopened"],
        json!([[[]], [], [[]]]),
    );
    trace.command("close", "reader");
    trace.command("close", "writer");
    trace.check();
}

#[test]
fn combined_preferences_and_notices_deliver_local_writes_until_disposed() {
    let mut trace = ExternalTrace::new("D04-external-combined");
    trace.command("open", "writer");
    trace.command("open", "reader");
    trace.watch(
        "combined",
        "writer",
        json!(["combined", ["01"], "a0", "01"]),
    );
    trace.drain(&["combined"], json!([[[{}, null]]]));
    trace.tx("writer", vec![json!(["put", "02", "bb"])], json!([]));
    trace.drain(&["combined"], json!([[]]));
    trace.tx(
        "writer",
        vec![
            json!(["put", "01", "aa"]),
            json!(["putNotice", "a0", "01", "abcd"]),
        ],
        json!([]),
    );
    trace.drain(&["combined"], json!([[[{"01":"aa"}, "abcd"]]]));
    trace.watch("fresh", "reader", json!(["preferences", ["01", "02"]]));
    trace.drain(&["fresh"], json!([[{"01":"aa", "02":"bb"}]]));
    trace.tx("reader", vec![json!(["sequence"])], json!(["1"]));

    trace.command("unwatch", "combined");
    trace.tx(
        "writer",
        vec![
            json!(["put", "01", null]),
            json!(["putNotice", "a0", "01", null]),
        ],
        json!([]),
    );
    trace.drain(&["combined"], json!([[]]));
    trace.tx(
        "reader",
        storage_reads(),
        json!(["2", null, "bb", null, {}]),
    );
    trace.watch(
        "combined-fresh",
        "writer",
        json!(["combined", ["01"], "a0", "01"]),
    );
    trace.drain(&["combined-fresh"], json!([[[{}, null]]]));
    trace.command("close", "reader");
    trace.command("close", "writer");
    trace.check();
}

#[test]
fn live_timeout_lags_one_write_and_external_counters_need_a_fresh_view() {
    let mut t = ExternalTrace::new("EX-CLOCK");
    t.command("open", "r");
    t.command("open", "w");
    t.watch("count", "r", json!(["counter", 47]));
    t.watch("min", "r", json!(["timeout"]));
    t.drain(&["count", "min"], json!([[null], [null]]));
    t.tx(
        "r",
        vec![json!(["counter", 47, 3, false]), json!(["timeout", 47, 90])],
        json!([]),
    );
    t.drain(&["count", "min"], json!([[[3, 0, false]], []]));
    t.tx(
        "r",
        vec![json!(["counter", 48, 4, true]), json!(["timeout", 48, 100])],
        json!([]),
    );
    t.drain(&["count", "min"], json!([[], [["47", 90]]]));
    t.tx(
        "w",
        vec![json!(["counter", 47, 7, true]), json!(["timeout", 48, 80])],
        json!([]),
    );
    t.drain(&["count", "min"], json!([[], []]));
    t.tx("r", vec![], json!([]));
    t.drain(&["count", "min"], json!([[], []]));
    t.watch("freshCount", "r", json!(["counter", 47]));
    t.watch("freshMin", "r", json!(["timeout"]));
    t.drain(
        &["freshCount", "freshMin"],
        json!([[[7, 0, true]], [["48", 80]]]),
    );
    t.tx("w", vec![json!(["put", "11", "aa"])], json!([]));
    t.tx("r", vec![], json!([]));
    t.drain(&["count", "min"], json!([[], []]));
    t.tx("r", vec![json!(["timeout", 48, null])], json!([]));
    t.drain(&["min", "freshMin"], json!([[["48", 80]], []]));
    t.watch("latest", "r", json!(["timeout"]));
    t.drain(&["latest"], json!([[["47", 90]]]));
    t.command("close", "w");
    t.command("close", "r");
    t.check()
}
