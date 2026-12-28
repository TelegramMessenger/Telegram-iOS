use super::*;

#[test]
fn value_box_checkpoint_copies_committed_wal_pages_into_the_main_file() {
    let mut rows = Vec::new();
    let case = "D02-checkpoint-main-file";
    let key = "01a4";
    let initial = "001180fe";
    let committed = "002280ff";
    push(
        &mut rows,
        case,
        json!([
            "queries",
            "source",
            ["begin"],
            ["set", "binary", key, initial],
            ["commit"]
        ]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        case,
        json!(["queries", "checkpointWAL", key, committed]),
        json!([initial, committed, committed]),
        json!([]),
    );
    check(rows);
}
