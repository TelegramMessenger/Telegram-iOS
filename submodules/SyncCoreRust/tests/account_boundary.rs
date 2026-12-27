mod common;

#[test]
fn callbacks_use_the_operation_token_even_when_batch_or_event_ids_differ() {
    let kinds = [
        "read", "send", "commit", "replay", "timer", "wait", "reset", "first", "dispatch", "end",
        "custom", "probe",
    ];
    for token in ["0", "18446744073709551616"] {
        let cases = kinds.map(|kind| format!("effect:{kind}:{token}"));
        let results = common::run("AccountBoundary", &cases.each_ref().map(String::as_str));
        assert_eq!(results, [token; 12]);
    }
}

#[test]
fn barrier_and_status_notifications_do_not_require_acknowledgments() {
    let results = common::run("AccountBoundary", &["effect:barrier:7", "effect:status:7"]);
    assert_eq!(results, ["-", "-"]);
}

#[test]
fn guarded_write_identity_includes_order_namespace_and_nested_updates() {
    let variations = [
        "difference",
        "unguarded",
        "emptyGuard",
        "guardPts",
        "sources",
        "merges",
        "chat",
        "channel",
        "id",
        "edited",
        "payload",
        "edit",
        "span",
        "updatePayload",
        "date",
        "state",
        "qts",
        "seq",
    ];
    let mut cases = vec!["plan:original:original".to_owned()];
    for variant in variations {
        cases.push(format!("plan:original:{variant}"));
        cases.push(format!("plan:{variant}:original"));
        cases.push(format!("plan:{variant}:{variant}"));
    }
    let args: Vec<_> = cases.iter().map(String::as_str).collect();
    let results = common::run("AccountBoundary", &args);
    assert_eq!(results[0], "true");
    let (triples, remainder) = results[1..].as_chunks::<3>();
    assert!(remainder.is_empty());
    assert_eq!(triples.len(), variations.len());
    for (variant, triple) in variations.iter().zip(triples) {
        assert_eq!(triple, &["false", "false", "true"], "variation {variant}");
    }
}

#[test]
fn answer_identity_includes_constructor_and_associated_payload() {
    let kinds = [
        "page",
        "empty",
        "full",
        "slice",
        "long",
        "wait",
        "server",
        "transient",
    ];
    let mut cases = Vec::new();
    for kind in kinds {
        cases.push(format!("reply:{kind}:400:{kind}:400"));
        cases.push(format!("reply:{kind}:400:{kind}:401"));
    }
    let args: Vec<_> = cases.iter().map(String::as_str).collect();
    let results = common::run("AccountBoundary", &args);
    assert_eq!(
        results,
        [
            "true", "false", "true", "false", "true", "false", "true", "false", "true", "false",
            "true", "false", "true", "false", "true", "true"
        ]
    );
    let different = common::run(
        "AccountBoundary",
        &[
            "reply:full:400:slice:400",
            "reply:empty:400:full:400",
            "reply:long:400:wait:400",
            "reply:server:400:wait:400",
        ],
    );
    assert_eq!(different, ["false"; 4]);
}
