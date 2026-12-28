include!("../../tests/linked/r7_folders.rs");

#[test]
fn folder_pull_survives_coalescing_with_the_foreign_entry() {
    let difference: Vec<u8> = [0x5d75a138u32, 1700000000, 10]
        .iter()
        .flat_map(|word| word.to_le_bytes())
        .collect();
    let observed = run(json!({"core": true, "difference": difference, "startup": "coalesced"}));

    assert_eq!(observed["core"], json!(true));
    assert_eq!(observed["before"], json!(["foreign"]));
    assert_eq!(observed["differenceRequests"], json!(1));
    assert_eq!(
        observed["beforeOutboxRead"],
        json!(["foreign", "pull"]),
        "the manager must see both rows before Postbox services the outbox read: {observed}"
    );
    assert_eq!(observed["pullQueued"], json!(true));
    assert_eq!(observed["foreignCleaned"], json!(true));
    assert_eq!(observed["foreignLeft"], json!(0));
    assert_eq!(
        observed["pulls"],
        json!(1),
        "the coalesced folder slot must dispatch its valid pull: {observed}"
    );
    assert_eq!(observed["foreignPresentAtFirstPull"], json!(false));
    assert_eq!(observed["completedInTime"], json!(true));
}
