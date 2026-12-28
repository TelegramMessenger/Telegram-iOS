use serde_json::{json, Value};

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-r7_folders", &[input])
        .pop()
        .unwrap()
}

#[test]
fn foreign_entry_in_the_folder_log_is_dropped_before_the_pull() {
    for core in [false, true] {
        check_folder(core, "immediate");
    }
}

fn check_folder(core: bool, startup: &str) {
    let difference: Vec<u8> = [0x5d75a138u32, 1700000000, 10]
        .iter()
        .flat_map(|word| word.to_le_bytes())
        .collect();
    let observed = run(json!({"core": core, "difference": difference, "startup": startup}));
    assert_eq!(
        observed["before"],
        json!(["foreign"]),
        "core {core}: fixture log: {observed}"
    );
    assert_eq!(observed["core"], json!(core), "core {core}: {observed}");
    assert_eq!(
        observed["pullQueued"],
        json!(true),
        "core {core}: no pull in the operation log: {observed}"
    );
    assert_eq!(
        (
            observed["foreignCleaned"].as_bool(),
            observed["foreignLeft"].as_u64()
        ),
        (Some(true), Some(0)),
        "core {core}: foreign entry cleanup: {observed}"
    );
    assert_eq!(
        observed["pulls"],
        json!(1),
        "core {core}: dialog-filter pull count: {observed}"
    );
    assert_eq!(
        observed["foreignPresentAtFirstPull"],
        json!(false),
        "core {core}: foreign entry at the first pull: {observed}"
    );
    assert_eq!(
        observed["completedInTime"],
        json!(true),
        "core {core}: cleanup and pull must both complete within 25 seconds: {observed}"
    );
}
