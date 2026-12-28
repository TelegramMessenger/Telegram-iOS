use serde_json::{json, Value};

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-r7_folders", &[input])
        .pop()
        .unwrap()
}

#[test]
fn foreign_entry_in_the_folder_log_is_dropped_before_the_pull() {
    let difference: Vec<u8> = [0x5d75a138u32, 1700000000, 10]
        .iter()
        .flat_map(|word| word.to_le_bytes())
        .collect();
    for core in [false, true] {
        assert_eq!(
            run(json!({"core": core, "difference": difference})),
            json!({"before": ["foreign"], "foreignLeft": 0, "core": core, "pulls": 1}),
            "core {core}"
        );
    }
}
