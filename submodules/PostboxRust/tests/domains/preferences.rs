use super::{json, push, Value};

pub(super) fn commit_and_reopen() -> Vec<Value> {
    let mut rows = Vec::new();
    let mut expect = |op, reads, events| push(&mut rows, "P01", op, reads, events);
    expect(json!(["watch", "01", "01"]), json!([]), json!([{}]));
    expect(
        json!([
            "tx",
            ["get", "01"],
            ["put", "01", "aa"],
            ["replace", "01", "bb"],
            ["get", "01"],
            ["scan"]
        ]),
        json!([null, "aa", "bb", []]),
        json!([{"01":"bb"}]),
    );
    expect(json!(["tx", ["put", "01", "bb"]]), json!([]), json!([]));
    expect(json!(["tx", ["put", "02", "cc"]]), json!([]), json!([]));
    expect(
        json!(["tx", ["put", "01", "aa"], ["put", "01", "bb"]]),
        json!([]),
        json!([{"01":"bb"}]),
    );
    expect(json!(["tx", ["delete", "01"]]), json!([]), json!([{}]));
    expect(json!(["tx", ["delete", "01"]]), json!([]), json!([]));
    expect(json!(["restart"]), json!([]), json!([]));
    expect(
        json!(["tx", ["get", "01"], ["get", "02"]]),
        json!([null, "cc"]),
        json!([]),
    );
    rows
}
