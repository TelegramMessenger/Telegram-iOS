mod common;

#[test]
fn newer_store_splits_the_close_but_only_the_remaining_page_raises_the_anchor() {
    let actual = common::run(
        "WriteTransitions",
        &[
            "commit:-:6:20:new:older",
            "commit:newer:6:20:new:missing",
            "commit:-:6:20:same:ahead",
            "commit:deleted:6:20:new:older",
            "commit:empty,deleted:6:20:full:older",
        ],
    );
    assert_eq!(actual, [
        "applied/store(0.0.0,6-20)[11, 8];delete[];close(0.0.0,6-14);close(0.0.0,17-18);close(0.0.0,20-20);all(7-7);all(9-10);anchor(11)",
        "applied/store(0.0.0,6-20)[11, 8];delete[];close(0.0.0,6-20);all(1-4);all(7-7);anchor(11)",
        "applied/store(0.0.0,6-20)[11, 8];delete[];close(0.0.0,6-20)",
        "applied/store(0.0.0,6-20)[];delete[];close(0.0.0,6-14);close(0.0.0,17-18);close(0.0.0,20-20)",
        "applied/store(0.0.0,6-20)[];delete[]",
    ]);
}

#[test]
fn stale_commit_marks_the_survivors_but_uses_the_full_answer_for_thread_progress() {
    let actual = common::run(
        "WriteTransitions",
        &[
            "commit:thread,gap,invalidate,gone,rewrite:6:20:new:older",
            "commit:tag,gap,invalidate:6:20:new:older",
            "commit:custom,gap,invalidate:6:20:same:older",
            "commit:thread,gap,invalidate,boundary:6:20:new:older",
            "commit:thread,gap,invalidate:9:20:new:older",
            "commit:thread,gap,invalidate,chat,read:6:20:new:older",
        ],
    );
    assert_eq!(actual, [
        "stale/store(7.0.0,6-20)[11, 8];unverified[11, 8];close(7.0.0,6-14);close(7.0.0,17-18);close(7.0.0,20-20);mark(7,14,6-14,17-18,20-20)",
        "stale/store(7.8.0,6-20)[11, 8];unverified[11, 8];close(7.8.0,6-14);close(7.8.0,17-18);close(7.8.0,20-20)",
        "stale/store(7.0.9,6-20)[11, 8];unverified[11, 8];close(7.0.9,6-20)",
        "raced", "raced", "raced",
    ]);
}

#[test]
fn confirmed_chat_deletes_before_close_and_reopens_only_rewritten_ids_inside_the_cut() {
    let actual = common::run(
        "WriteTransitions",
        &[
            "commit:short,thread,chat,read,stored,ask,confirmed,gone,rewrite:8:14:same:older",
            "commit:short,thread,chat,read,stored,partial,confirmed:8:14:same:older",
            "commit:short,thread,chat,read,stored,partial,confirmed:8:11:same:older",
            "commit:short,thread,chat,read,stored,ask:8:14:same:older",
            "commit:short,thread,chat,read,stored:13:14:same:older",
        ],
    );
    assert_eq!(actual, [
        "applied/store(7.0.0,8-14)[11, 8];delete[12, 9];close(7.0.0,8-14);hole(7.0.0,6-7);hole(7.0.0,15-20);hole(7.0.0,12-12);hole(7.0.0,9-9)",
        "guarded",
        "applied/store(7.0.0,8-11)[11, 8];delete[];close(7.0.0,8-11);hole(7.0.0,6-7);hole(7.0.0,12-20)",
        "guarded",
        "applied/store(7.0.0,13-14)[11, 8];delete[];close(7.0.0,13-14);hole(7.0.0,6-12);hole(7.0.0,15-20)",
    ]);
}

#[test]
fn foreign_and_invalid_ranges_are_guarded_before_any_close_expands() {
    let actual = common::run(
        "WriteTransitions",
        &[
            "commit:short:6:21:new:older",
            "commit:short:5:20:new:older",
            "commit:short:8:7:new:older",
            "commit:short:9:20:new:older",
            "commit:foreign:6:20:new:older",
            "commit:foreign,gap,invalidate:6:20:new:older",
            "legacy:foreign,gap,invalidate:6:20:new:older",
        ],
    );
    assert_eq!(actual, [
        "guarded", "guarded", "guarded", "guarded", "guarded", "raced",
        "applied/store(0.0.0,6-20)[11, 8];delete[];close(0.0.0,6-14);close(0.0.0,17-18);close(0.0.0,20-20);all(7-7);all(9-10);anchor(11)",
    ]);
}

#[test]
fn reset_orders_each_pass_and_preserves_a_newer_private_chat_anchor() {
    let actual = common::run(
        "WriteTransitions",
        &[
            "reset:past",
            "reset:chat",
            "reset:at",
            "reset:moved",
            "reset:fresh",
            "reset:unlisted",
            "reset:deleted",
        ],
    );
    assert_eq!(actual, [
        "all(1-2147483646);drop|random[19, 20]||anchor(24)|",
        "all(1-2147483646);drop|upper[19, 20]|received[22, 24];close(0.0.0,20-2147483646)|anchor(20)|",
        "all(1-2147483646)|upper[19, 20]|||close(0.0.0,20-2147483646);anchor(20)",
        "all(1-2147483646)|upper[19, 20]||anchor(20)|close(0.0.0,20-2147483646);invalidate",
        "all(1-2147483646)|upper[19, 20]||anchor(20)|close(0.0.0,20-2147483646)",
        "all(1-2147483646)||||",
        "all(1-2147483646);drop||||",
    ]);
}

#[test]
fn host_value_identity_keeps_all_observations_and_nested_step_payloads() {
    let groups: &[(&str, &[&str])] = &[
        (
            "read",
            &[
                "-",
                "gap",
                "invalidate",
                "foreign",
                "short",
                "chat",
                "read",
                "stored",
                "ask",
                "confirmed",
                "empty",
                "boundary",
                "thread",
                "deleted",
                "gone",
                "newer",
                "rewrite",
            ],
        ),
        (
            "outcome",
            &[
                "-",
                "foreign",
                "gap",
                "gap,invalidate",
                "gap,invalidate,thread",
                "thread",
                "empty",
                "gone",
                "rewrite",
                "newer",
                "deleted",
                "short",
            ],
        ),
        ("close", &["new", "same", "full"]),
        ("raise", &["older", "missing", "ahead"]),
        (
            "passes",
            &[
                "past", "chat", "at", "moved", "fresh", "unlisted", "deleted",
            ],
        ),
    ];
    let mut rows = Vec::new();
    for (kind, variants) in groups {
        for left in *variants {
            for right in *variants {
                rows.push((format!("{kind}:{left}:{right}"), left == right));
            }
        }
    }
    let args: Vec<_> = rows.iter().map(|(arg, _)| arg.as_str()).collect();
    let actual = common::run("WriteTransitions", &args);
    for (value, (arg, same)) in actual.iter().zip(&rows) {
        assert_eq!(value, if *same { "true" } else { "false" }, "{arg}");
    }
}
