#[allow(dead_code)]
#[path = "../../tests/common/mod.rs"]
mod common;

fn require_linked_backend() {
    assert!(std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some());
    assert!(std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_none());
}

mod sparse {
    include!("../../tests/linked/z4_sparse.rs");

    #[test]
    fn immediate() {
        let mut core_input = scenario(
            &[USER],
            vec![
                list(USER, Value::Null),
                state(json!({"total": 2})),
                fill("failed", USER, 60),
                completed("failed", 1),
                fill("again", USER, 60),
                completed("again", 1),
                state(json!({"anyLoading": true})),
            ],
            json!({
                "updates.getDifference": [words(&[0x5d75a138, 7200, 0])],
                (POSITIONS): [positions(2, &[(60, 600, 0), (30, 300, 1)])],
                (SEARCH): ["CHANNEL_PRIVATE", words(&[0x74535f21, 0])]
            }),
        );
        for index in [3, 5] {
            if index == 5 || std::env::var_os("POLL_FIRST").is_some() {
                core_input["actions"][index]["op"] = json!("predicateCompleted");
            }
        }
        core_input["core"] = json!(true);
        let core_out = run(core_input);
        let kept = listing(2, json!([[0, 60], [1, 30]]));
        assert_eq!(
            core_out["trace"],
            json!([kept, 1, 1, listing(0, json!([]))])
        );
    }
}
