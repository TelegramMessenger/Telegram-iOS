mod common;

#[test]
fn operation_families_share_key_coalescing_and_merge_independently() {
    let keys: &[&[usize]] = &[
        &[1, 2, 3, 4, 5, 6, 7, 8, 9, 14, 15, 17],
        &[10, 12, 13, 16],
        &[11],
        &[0],
        &[18],
    ];
    let coalescing: &[&[usize]] = &[
        &[11],
        &[0, 1, 3, 4, 5, 14],
        &[13],
        &[6, 10],
        &[2, 12, 15],
        &[16, 17, 18],
        &[7, 8, 9],
    ];
    let merge: &[&[usize]] = &[
        &[0, 1, 3, 4, 5, 14],
        &[7, 8, 9, 16, 17, 18],
        &[2, 11],
        &[6, 10, 13, 15],
        &[12],
    ];
    let cases: Vec<_> = (0..19).map(|i| format!("peers/{i}")).collect();
    let args: Vec<_> = cases.iter().map(String::as_str).collect();
    let actual = common::run("OutboxEdges", &args);
    for (i, observed) in actual.iter().enumerate() {
        let expected = [keys, coalescing, merge].map(|groups| {
            groups
                .iter()
                .find(|group| group.contains(&i))
                .unwrap()
                .iter()
                .filter(|&&other| other != i)
                .map(usize::to_string)
                .collect::<Vec<_>>()
                .join(",")
        });
        assert_eq!(observed, &expected.join("|"), "outbox tag {i}");
    }
}

#[test]
fn concurrent_union_tags_cancel_featured_work_but_finish_peer_reads_before_the_next_batch() {
    let actual = common::run(
        "OutboxEdges",
        &["seen/4,read/8,seen/7,read/9,read/12,ok/0/99,ok/1/91,done/3,ok/2/92"],
    );
    assert_eq!(
        actual,
        [concat!(
            "add/6@global[4-4]/false>send/0/6@global[4-4];",
            "add/10@peer/7[8-8]/false>send/1/10@peer/7[8-8];",
            "add/6@global[7-7]/false>cancel/0+send/2/6@global[4-7];",
            "add/10@peer/7[9-9]/false>;add/10@peer/7[12-12]/false>;",
            "reply/0/ok/99>;reply/1/ok/91>commit/3/1/apply/10@peer/7[8-8]/91;",
            "done/3>send/4/10@peer/7[9-12];",
            "reply/2/ok/92>commit/5/2/apply/6@global[4-7]/92",
        )]
    );
}

#[test]
fn folder_chat_and_zero_thread_with_the_same_numeric_id_keep_independent_timers() {
    let actual = common::run(
        "OutboxEdges",
        &["pins/8,draft/8,chat/8,fire/2,drop/draft,fire/1,fire/0,drop/chat,deny/3,deny/4"],
    );
    assert_eq!(
        actual,
        [concat!(
            "add/0@folder/7[8-8]/false>timer/0/2000;",
            "add/11@thread/7/0[8-8]/false>timer/1/2000;",
            "add/11@thread/7/-[8-8]/false>timer/2/2000;",
            "fire/2>send/3/11@thread/7/-[8-8];drop/11@thread/7/0>;fire/1>;",
            "fire/0>send/4/0@folder/7[8-8];drop/11@thread/7/->cancel/3;",
            "reply/3/SyncCore.RequestError.definite 400 \"DENIED\">;",
            "reply/4/SyncCore.RequestError.definite 400 \"DENIED\">",
            "commit/5/4/reject/0@folder/7[8-8]/SyncCore.RequestError.definite 400 \"DENIED\"",
        )]
    );
}

#[test]
fn background_pull_waits_for_a_removed_but_committing_peer_and_keeps_the_whole_range() {
    let actual = common::run("OutboxEdges", &[
        "read/3,words/1,words/7,ok/0/10,drop/read,words/2,done/0,done/1,ok/2/18446744073709551616",
    ]);
    assert_eq!(
        actual,
        [concat!(
        "add/10@peer/7[3-3]/false>send/0/10@peer/7[3-3];",
        "add/18@language/7[1-1]/true>;add/18@language/7[7-7]/true>;",
        "reply/0/ok/10>commit/1/0/apply/10@peer/7[3-3]/10;",
        "drop/10@peer/7>;add/18@language/7[2-2]/true>;done/0>;",
        "done/1>send/2/18@language/7[1-7];",
        "reply/2/ok/18446744073709551616>commit/3/2/apply/18@language/7[1-7]/18446744073709551616",
    )]
    );
}
