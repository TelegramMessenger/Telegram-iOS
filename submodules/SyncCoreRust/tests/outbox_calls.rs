mod common;

fn check(cases: &[(&str, &[(&str, &str)])]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|(mode, calls)| {
            let mut commands = vec![*mode];
            commands.extend(calls.iter().map(|(command, _)| *command));
            commands.join(";")
        })
        .collect();
    let arguments: Vec<_> = inputs.iter().map(String::as_str).collect();
    for ((_, calls), trace) in cases.iter().zip(common::run("OutboxCalls", &arguments)) {
        let observations: Vec<_> = trace.split('|').collect();
        assert_eq!(observations.len(), calls.len(), "{trace}");
        for ((command, expected), observed) in calls.iter().zip(observations) {
            assert_eq!(observed, *expected, "{command}");
        }
    }
}

#[test]
fn pinned_saved_chat_commits_keep_their_request_range_and_payload() {
    check(&[(
        "step",
        &[
            ("status:pinnedSavedChats.global", "0:false:false:0:false"),
            ("add:pinnedSavedChats.global:6:8:edit", "[timer:0:2000]"),
            ("add:pinnedSavedChats.global:4:5:edit", "[]"),
            ("entry:pinnedSavedChats.global:7:7", "true:false"),
            ("timer:0", "[send:1:pinnedSavedChats.global/4/8]"),
            (
                "ok:1:rev:18446744073709551616/9.4.9",
                "[commit:2:1:pinnedSavedChats.global/4/8:applied/rev:18446744073709551616/9.4.9]",
            ),
            ("add:pinnedSavedChats.global:11:12:edit", "[timer:3:2000]"),
            ("ok:2:wrong callback kind", "[]"),
            ("committed:1", "[]"),
            ("timer:3", "[]"),
            ("status:pinnedSavedChats.global", "4:true:false:0:true"),
            ("committed:2", "[send:4:pinnedSavedChats.global/11/12]"),
            ("committed:4", "[]"),
            (
                "ok:4:rev:0/4.9.4",
                "[commit:5:4:pinnedSavedChats.global/11/12:applied/rev:0/4.9.4]",
            ),
            ("committed:5", "[]"),
            ("status:pinnedSavedChats.global", "6:false:false:0:false"),
        ],
    )]);
}

#[test]
fn committing_slots_hold_capacity_until_the_correct_commit_finishes() {
    check(&[(
        "step",
        &[
            ("add:cloudRemove.peer.1:10:10:edit", "[send:0:cloudRemove.peer.1/10/10]"),
            ("add:groupedPeers.global:20:20:edit", "[send:1:groupedPeers.global/20/20]"),
            ("add:consumeContents.peer.1:30:31:edit", "[send:2:consumeContents.peer.1/30/31]"),
            ("add:groupedPeers.global:22:23:edit", "[]"),
            ("add:cloudRemove.peer.2:40:40:edit", "[]"),
            ("want", "cloudRemove.peer.2/40/40"),
            ("ok:0:removals 10", "[commit:3:0:cloudRemove.peer.1/10/10:applied/removals 10]"),
            ("committed:0", "[]"),
            ("ok:1:groups 8.2", "[commit:4:1:groupedPeers.global/20/20:applied/groups 8.2]"),
            ("entry:groupedPeers.global:22:23", "true:false"),
            ("committed:3", "[send:5:cloudRemove.peer.2/40/40]"),
            ("committed:5", "[]"),
            (
                "reject:2:403:CONTENT_RESTRICTED:peer=1",
                "[commit:6:2:consumeContents.peer.1/30/31:rejected/definite/403/CONTENT_RESTRICTED:peer=1]",
            ),
            ("committed:4", "[send:7:groupedPeers.global/22/23]"),
            ("status:cloudRemove.peer.2", "8:true:false:0:true"),
            ("status:consumeContents.peer.1", "8:true:false:0:true"),
        ],
    )]);
}

#[test]
fn host_retry_carries_failures_while_new_work_has_a_pending_timer() {
    check(&[(
        "host",
        &[
            ("add:pinnedChats.folder.3:22:24:edit", "[timer:0:2000]"),
            ("timer:0", "[send:1:pinnedChats.folder.3/22/24]"),
            ("flood:1:18446744073709551616", "[timer:2:200]"),
            ("add:pinnedChats.folder.3:19:21:edit", "[]"),
            ("status:pinnedChats.folder.3", "3:false:true:1:true"),
            ("reject:1:500:old request", "[]"),
            ("timer:0", "[]"),
            ("timer:2", "[send:3:pinnedChats.folder.3/19/24]"),
            ("transient:3", "[timer:4:400]"),
            ("timer:4", "[send:5:pinnedChats.folder.3/19/24]"),
            (
                "reject:5:409:FOLDER_CHANGED:3",
                "[commit:6:5:pinnedChats.folder.3/19/24:rejected/definite/409/FOLDER_CHANGED:3]",
            ),
            ("add:pinnedChats.folder.3:25:26:edit", "[timer:7:2000]"),
            ("committed:6", "[]"),
            ("status:pinnedChats.folder.3", "8:false:true:2:true"),
            ("timer:7", "[send:8:pinnedChats.folder.3/25/26]"),
            ("flood:8:0", "[timer:9:600]"),
            ("timer:9", "[send:10:pinnedChats.folder.3/25/26]"),
            (
                "reject:10:400:FOLDER_DELETED",
                "[commit:11:10:pinnedChats.folder.3/25/26:rejected/definite/400/FOLDER_DELETED]",
            ),
            ("committed:11", "[]"),
            ("status:pinnedChats.folder.3", "12:false:false:0:false"),
        ],
    )]);
}

#[test]
fn installed_pack_updates_keep_sent_ranges_and_other_pack_tags_separate() {
    check(&[(
        "step",
        &[
            (
                "add:installedMasks.global:8:8:edit",
                "[send:0:installedMasks.global/8/8]",
            ),
            (
                "add:installedEmoji.global:1:1:edit",
                "[send:1:installedEmoji.global/1/1]",
            ),
            ("add:installedMasks.global:7:7:edit", "[]"),
            ("add:installedMasks.global:9:10:edit", "[]"),
            ("entry:installedMasks.global:8:8", "true:false"),
            ("entry:installedMasks.global:7:10", "true:false"),
            (
                "ok:0:masks=8.2.8",
                "[commit:2:0:installedMasks.global/8/8:applied/masks=8.2.8]",
            ),
            (
                "ok:1:emoji=1.9",
                "[commit:3:1:installedEmoji.global/1/1:applied/emoji=1.9]",
            ),
            ("committed:2", "[send:4:installedMasks.global/7/10]"),
            ("reject:18446744073709551616:409:unknown request", "[]"),
            (
                "reject:4:409:STICKERSET_INVALID",
                "[commit:5:4:installedMasks.global/7/10:rejected/definite/409/STICKERSET_INVALID]",
            ),
            ("committed:3", "[]"),
            ("committed:5", "[]"),
            ("status:installedEmoji.global", "6:false:false:0:false"),
        ],
    )]);
}

#[test]
fn superseded_requests_are_cancelled_and_pending_commits_are_left_to_finish() {
    check(&[
        (
            "step",
            &[
                (
                    "add:featuredSeen.global:30:31:edit",
                    "[send:0:featuredSeen.global/30/31]",
                ),
                (
                    "add:featuredSeen.global:29:30:edit",
                    "[cancel:0,send:1:featuredSeen.global/29/31]",
                ),
                ("ok:0:stale viewed entries", "[]"),
                (
                    "ok:1:viewed=29.31.29",
                    "[commit:2:1:featuredSeen.global/29/31:applied/viewed=29.31.29]",
                ),
                ("add:featuredSeen.global:32:32:edit", "[]"),
                ("remove:featuredSeen.global", "[]"),
                ("entry:featuredSeen.global:32:32", "false:false"),
                ("add:featuredSeen.global:34:34:edit", "[]"),
                ("timer:2", "[]"),
                ("committed:2", "[send:3:featuredSeen.global/34/34]"),
            ],
        ),
        (
            "host",
            &[
                (
                    "add:featuredSeen.global:30:31:edit",
                    "[send:0:featuredSeen.global/30/31]",
                ),
                (
                    "add:featuredSeen.global:29:30:edit",
                    "[cancel:0,send:1:featuredSeen.global/29/31]",
                ),
                ("reject:0:403:stale request", "[]"),
                ("remove:featuredSeen.global", "[cancel:1]"),
                ("transient:1", "[]"),
                ("status:featuredSeen.global", "2:false:false:0:false"),
            ],
        ),
    ]);
}

#[test]
fn background_pulls_wait_for_foreground_commit_and_remove_only_their_own_timer() {
    check(&[(
        "step",
        &[
            ("add:groupedPeers.global:1:1:edit", "[send:0:groupedPeers.global/1/1]"),
            ("add:emojiKeywords.language.2:4:4:pull", "[]"),
            ("add:localization.global:5:5:pull", "[]"),
            ("add:emojiKeywords.language.3:6:6:pull", "[]"),
            ("add:emojiKeywords.language.2:8:8:pull", "[]"),
            ("entry:emojiKeywords.language.2:4:8", "true:false"),
            ("want", "-"),
            ("ok:0:groups", "[commit:1:0:groupedPeers.global/1/1:applied/groups]"),
            ("want", "-"),
            (
                "committed:1",
                "[send:2:emojiKeywords.language.2/4/8,send:3:localization.global/5/5,send:4:emojiKeywords.language.3/6/6]",
            ),
            ("flood:2:2", "[timer:5:200]"),
            ("status:emojiKeywords.language.2", "6:false:true:1:false"),
            ("remove:emojiKeywords.language.2", "[]"),
            ("timer:5", "[]"),
            ("status:emojiKeywords.language.2", "6:false:false:0:false"),
            ("add:emojiKeywords.language.2:10:10:pull", "[send:6:emojiKeywords.language.2/10/10]"),
            ("status:emojiKeywords.language.3", "7:true:false:0:false"),
            ("ok:3:locale rev 5", "[commit:7:3:localization.global/5/5:applied/locale rev 5]"),
        ],
    )]);
}
