use super::*;

const PHASES: &[&str] = &[
    "sourceOpened",
    "checkpointed",
    "exclusive",
    "exportPrepared",
    "exported",
    "verified",
    "sourceSidecarsRemoved",
    "renamed",
    "sourceClosed",
    "cleanedUp",
];

struct DurabilityTrace {
    case: &'static str,
    rows: Vec<Value>,
}

impl DurabilityTrace {
    fn new(case: &'static str) -> Self {
        Self {
            case,
            rows: Vec::new(),
        }
    }

    fn step(&mut self, store: &str, action: Value, observed: Value) {
        push(
            &mut self.rows,
            self.case,
            json!(["durability", store, action]),
            json!([observed]),
            json!([]),
        );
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

    fn open(
        &mut self,
        store: &str,
        credentials: &Value,
        mode: &str,
        actions: Value,
        observed: Value,
    ) {
        self.step(store, json!(["open", credentials, mode, actions]), observed);
    }

    fn probe(&mut self, store: &str, credentials: &Value, state: &str) {
        self.step(store, json!(["probe", credentials]), json!([state]));
    }

    fn migrate(&mut self, store: &str, credentials: &Value, outcome: Value, phases: &[&str]) {
        self.step(
            store,
            json!(["migrate", credentials, null, null]),
            json!([outcome, phases]),
        );
    }

    fn check(self) {
        check(self.rows);
    }
}

fn rows_and_search() -> Value {
    json!([
        ["scan"],
        ["search", "inbox", "ember"],
        ["search", "archive", "ember"]
    ])
}

fn persisted_rows() -> Value {
    json!([
        [
            ["00", ""],
            ["01", "0080ff"],
            ["0100", "c3a900"],
            ["ff", "beef"]
        ],
        [["inbox", "entry-1"]],
        []
    ])
}

fn populate(trace: &mut DurabilityTrace, store: &str, credentials: &Value) {
    trace.open(
        store,
        credentials,
        "owner",
        json!([
            ["put", "0100", "c3a900"],
            ["put", "ff", "beef"],
            ["put", "00", ""],
            ["put", "01", "0080ff"],
            ["index", "inbox", "entry-1", "ember orange"],
            ["index", "archive", "entry-2", "violet orange"]
        ]),
        json!([true, [], []]),
    );
}

#[test]
fn value_box_non_owners_read_previous_key_and_owner_rotates() {
    let mut trace = DurabilityTrace::new("D02-rotation");
    let store = "rotated";
    let previous = json!([17, null, true]);
    let rotating = json!([34, 17, true]);
    let current = json!([34, null, false]);
    populate(&mut trace, store, &previous);
    trace.restart();

    trace.probe(store, &rotating, "previous");
    for mode in ["reader", "temporary", "nonOwner"] {
        trace.open(
            store,
            &rotating,
            mode,
            rows_and_search(),
            json!([true, [], persisted_rows()]),
        );
        trace.probe(store, &rotating, "previous");
    }
    trace.open(store, &current, "reader", json!([]), json!([false, [], []]));
    trace.open(
        store,
        &rotating,
        "owner",
        rows_and_search(),
        json!([true, [0], persisted_rows()]),
    );
    trace.step(store, json!(["files"]), json!([true, false]));
    trace.step(
        store,
        json!(["header"]),
        json!(["53514c69746520666f726d6174203300", "0202"]),
    );

    trace.restart();
    trace.probe(store, &previous, "unreadable");
    trace.probe(store, &current, "current");
    trace.open(
        store,
        &previous,
        "reader",
        json!([]),
        json!([false, [], []]),
    );
    trace.open(
        store,
        &current,
        "owner",
        json!([
            ["get", "00"],
            ["get", "02"],
            ["put", "01", "102030"],
            ["get", "01"],
            ["index", "inbox", "entry-3", "jade"]
        ]),
        json!([true, [], ["", null, "102030"]]),
    );
    trace.restart();
    trace.open(
        store,
        &current,
        "reader",
        json!([["get", "01"], ["search", null, "jade"]]),
        json!([true, [], ["102030", [["inbox", "entry-3"]]]]),
    );
    trace.check();
}

#[test]
fn value_box_standalone_migration_distinguishes_store_states() {
    let mut trace = DurabilityTrace::new("D02-migration");
    let parameters = json!([34, 17, true]);
    let keep_plaintext = json!([34, 17, false]);
    let current = json!([34, null, false]);

    trace.probe("empty", &parameters, "missing");
    trace.migrate("empty", &parameters, json!(["missing"]), &[]);
    trace.step("empty", json!(["files"]), json!([false, false]));

    populate(&mut trace, "plaintext", &Value::Null);
    trace.probe("plaintext", &parameters, "plaintext");
    trace.open(
        "plaintext",
        &keep_plaintext,
        "reader",
        rows_and_search(),
        json!([true, [], persisted_rows()]),
    );
    trace.open(
        "plaintext",
        &parameters,
        "temporary",
        json!([]),
        json!([false, [], []]),
    );
    trace.migrate("plaintext", &keep_plaintext, json!(["plaintextKept"]), &[]);
    trace.probe("plaintext", &parameters, "plaintext");
    trace.migrate(
        "plaintext",
        &parameters,
        json!(["migrated", ["plaintext"]]),
        PHASES,
    );
    trace.migrate("plaintext", &current, json!(["alreadyCurrent"]), &[]);

    let unrelated = json!([51, null, true]);
    populate(&mut trace, "other", &unrelated);
    trace.probe("other", &parameters, "unreadable");
    trace.migrate("other", &parameters, json!(["unreadable"]), &[]);
    trace.step("other", json!(["files"]), json!([true, false]));

    trace.restart();
    trace.open(
        "other",
        &unrelated,
        "reader",
        rows_and_search(),
        json!([true, [], persisted_rows()]),
    );
    trace.open(
        "plaintext",
        &current,
        "reader",
        rows_and_search(),
        json!([true, [], persisted_rows()]),
    );
    trace.check();
}

#[test]
fn value_box_failed_rotation_cleans_up_and_retries_with_all_data() {
    let mut trace = DurabilityTrace::new("D02-rotation-retry");
    let previous = json!([17, null, true]);
    let rotating = json!([34, 17, true]);
    let current = json!([34, null, false]);
    for stop in [0, 2, 4, 6] {
        let store = format!("failure-{stop}");
        populate(&mut trace, &store, &previous);
        trace.step(
            &store,
            json!(["migrate", rotating, PHASES[stop], null]),
            json!([
                [
                    "failed",
                    ["previous"],
                    format!("{}: injected", PHASES[stop])
                ],
                &PHASES[..=stop]
            ]),
        );
        trace.step(&store, json!(["files"]), json!([true, false]));
        trace.step(
            &store,
            json!(["header"]),
            json!(["53514c69746520666f726d6174203300", "0202"]),
        );
        trace.probe(&store, &rotating, "previous");
        trace.open(
            &store,
            &rotating,
            "reader",
            rows_and_search(),
            json!([true, [], persisted_rows()]),
        );
        trace.open(
            &store,
            &previous,
            "owner",
            json!([["put", "ff00", "55443322"]]),
            json!([true, [], []]),
        );
        trace.migrate(&store, &rotating, json!(["migrated", ["previous"]]), PHASES);
        trace.step(&store, json!(["files"]), json!([true, false]));
    }

    trace.restart();
    for stop in [0, 2, 4, 6] {
        let store = format!("failure-{stop}");
        trace.probe(&store, &rotating, "current");
        trace.open(
            &store,
            &current,
            "reader",
            rows_and_search(),
            json!([
                true,
                [],
                [
                    [
                        ["00", ""],
                        ["01", "0080ff"],
                        ["0100", "c3a900"],
                        ["ff", "beef"],
                        ["ff00", "55443322"]
                    ],
                    [["inbox", "entry-1"]],
                    []
                ]
            ]),
        );
    }
    trace.check();
}

#[test]
fn value_box_rotation_retries_after_low_disk_space() {
    let mut trace = DurabilityTrace::new("D02-rotation-low-space");
    let store = "low-space";
    let previous = json!([17, null, true]);
    let rotating = json!([34, 17, true]);
    populate(&mut trace, store, &previous);
    trace.step(
        store,
        json!(["migrate", rotating, null, 0]),
        json!([["failed", ["previous"], "lowDiskSpace"], []]),
    );
    trace.step(store, json!(["files"]), json!([true, false]));
    trace.probe(store, &rotating, "previous");
    trace.open(
        store,
        &previous,
        "reader",
        rows_and_search(),
        json!([true, [], persisted_rows()]),
    );

    trace.restart();
    trace.migrate(store, &rotating, json!(["migrated", ["previous"]]), PHASES);
    trace.probe(store, &rotating, "current");
    trace.open(
        store,
        &json!([34, null, false]),
        "reader",
        rows_and_search(),
        json!([true, [], persisted_rows()]),
    );
    trace.check();
}
