#[allow(dead_code)]
#[path = "../tests/common/mod.rs"]
mod common;

fn require_linked_backend() {
    assert!(std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some());
    assert!(std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_none());
}

mod sparse {
    include!("../tests/linked/z4_sparse.rs");

    #[test]
    fn gated_sparse_failure_then_empty_response() {
        let mut input = scenario(
            &[USER],
            vec![
                requested("updates.getDifference", 1),
                list(USER, Value::Null),
                requested(POSITIONS, 1),
                release("positions"),
                state(json!({"total": 2})),
                fill("failed", USER, 60),
                requested(SEARCH, 1),
                completed("failed", 1),
                fill("again", USER, 60),
                requested(SEARCH, 2),
                completions("failed"),
                completions("again"),
                release("empty"),
                completed("again", 1),
                state(json!({"total": 0})),
                completions("failed"),
                completions("again"),
            ],
            json!({
                "updates.getDifference": [words(&[0x5d75a138, 7200, 0])],
                (POSITIONS): [held("positions", positions(2, &[(60, 600, 0), (30, 300, 1)]))],
                (SEARCH): ["CHANNEL_PRIVATE", held("empty", words(&[0x74535f21, 0]))]
            }),
        );
        input["core"] = json!(true);
        input["methods"] = json!([SEARCH, POSITIONS]);
        let out = run(input);
        let query = search_request(user_input(), 1, 60);
        assert_eq!(
            out["rpc"],
            json!({(SEARCH): [query, query], (POSITIONS): [positions_request(user_input())]})
        );
        assert_eq!(
            out["trace"],
            json!([
                listing(2, json!([[0, 60], [1, 30]])),
                1,
                1,
                0,
                1,
                listing(0, json!([])),
                1,
                1
            ])
        );
    }

    #[test]
    fn concurrent_sparse_fill_completes_only_the_duplicate_while_held() {
        let mut input = scenario(
            &[USER],
            vec![
                requested("updates.getDifference", 1),
                list(USER, Value::Null),
                state(json!({"total": 2})),
                fill("original", USER, 60),
                requested(SEARCH, 1),
                fill("duplicate", USER, 60),
                completed("duplicate", 1),
                completions("original"),
                state(json!({"total": 2})),
                release("empty"),
                completed("original", 1),
                state(json!({"total": 0})),
                completions("original"),
                completions("duplicate"),
            ],
            json!({
                "updates.getDifference": [words(&[0x5d75a138, 7200, 0])],
                (POSITIONS): [positions(2, &[(60, 600, 0), (30, 300, 1)])],
                (SEARCH): [held("empty", words(&[0x74535f21, 0]))]
            }),
        );
        input["core"] = json!(true);
        let out = run(input);
        let kept = listing(2, json!([[0, 60], [1, 30]]));
        assert_eq!(
            out["rpc"],
            json!({(SEARCH): [search_request(user_input(), 1, 60)]})
        );
        assert_eq!(
            out["trace"],
            json!([kept, 1, 0, kept, 1, listing(0, json!([])), 1, 1])
        );
    }
}
