mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    for ((input, expected), actual) in cases
        .iter()
        .zip(common::run("OutboxBoundaryCalls", &inputs))
    {
        assert_eq!(actual, *expected, "{input}");
    }
}

fn trace(steps: &[(&str, &str)]) {
    let script = steps.iter().map(|s| s.0).collect::<Vec<_>>().join(";");
    let results = common::run("OutboxBoundaryCalls", &[&format!("trace|{script}")]);
    let rows: Vec<_> = results[0].split('|').collect();
    assert_eq!(rows.len(), steps.len(), "{script}");
    for ((command, expected), actual) in steps.iter().zip(rows) {
        assert_eq!(actual, *expected, "{command} in {script}");
    }
}

#[test]
fn superseding_values_merging_ranges_and_cancelling_requests_are_distinct_policies() {
    check(&[
        ("policy|pinnedChats", "true/true/true"),
        ("policy|pinnedSavedChats", "true/true/true"),
        ("policy|drafts", "true/true/true"),
        ("policy|viewedStories", "true/true/true"),
        ("policy|chatListFilters", "true/true/true"),
        ("policy|installedEmoji", "true/true/false"),
        ("policy|installedMasks", "true/true/false"),
        ("policy|installedStickers", "true/true/false"),
        ("policy|peerStories", "true/true/false"),
        ("policy|localization", "true/true/false"),
        ("policy|emojiKeywords", "true/true/false"),
        ("policy|featuredSeen", "true/false/true"),
        ("policy|consumeContents", "true/false/false"),
        ("policy|cloudRemove", "false/false/false"),
        ("policy|groupedPeers", "false/false/false"),
        ("policy|savedGifs", "false/false/false"),
        ("policy|recentStickers", "false/false/false"),
        ("policy|savedStickers", "false/false/false"),
        ("policy|appLog", "false/false/false"),
        ("rule|installedEmoji|chatListFilters", "false"),
        ("rule|pinnedSavedChats|chatListFilters", "false"),
        ("rule|groupedPeers|appLog", "false"),
        ("rule|installedMasks|installedStickers", "true"),
        ("rule|consumeContents|viewedStories", "false"),
    ]);
}

#[test]
fn keys_and_inputs_retain_their_variant_even_when_all_numeric_fields_coincide() {
    check(&[
        ("key|pinnedSavedChats.global|peerStories.peer.0", "false"),
        ("key|peerStories.peer.0|drafts.thread.0.-", "false"),
        ("key|drafts.thread.0.0|pinnedChats.folder.0", "false"),
        ("key|pinnedChats.folder.0|emojiKeywords.language.0", "false"),
        (
            "key|emojiKeywords.language.0|pinnedSavedChats.global",
            "false",
        ),
        (
            "input|add:savedGifs.global:0:0:edit|add:savedGifs.global:0:0:edit",
            "true",
        ),
        (
            "input|add:savedGifs.global:0:0:pull|add:savedGifs.global:0:0:edit",
            "false",
        ),
        (
            "input|add:savedGifs.global:0:0:edit|remove:savedGifs.global",
            "false",
        ),
        ("input|remove:savedGifs.global|timer:0", "false"),
        ("input|timer:0|committed:0", "false"),
        ("input|committed:0|ok:0:", "false"),
        ("input|ok:0:|timer:0", "false"),
        ("answer|transient:0|ok:0:transient", "false"),
        ("answer|ok:4:one:two|ok:3:one:two", "true"),
        ("input|ok:4:one:two|ok:3:one:two", "false"),
    ]);
}

#[test]
fn applied_and_rejected_answers_converge_on_the_same_state_but_keep_different_plans() {
    let add = "add:cloudRemove.peer.17:4:9:edit";
    let ok = format!("{add};ok:0:403:gone");
    let denied = format!("{add};reject:0:403:gone");
    let cancelled = format!("{add};remove:cloudRemove.peer.17");
    check(&[
        (&format!("state|{denied}|{ok}"), "true"),
        (&format!("result|{denied}|{ok}"), "false"),
        (&format!("plan|{denied}|{ok}"), "false"),
        (&format!("effect|{add}|{denied}"), "false"),
        (&format!("effect|{ok}|{cancelled}"), "false"),
        (&format!("effect|{cancelled}|{add}"), "false"),
        (
            &format!("result|{ok};committed:1|{denied};committed:1"),
            "true",
        ),
        (
            &format!("result|{add};transient:0|{add};flood:0:86400"),
            "true",
        ),
        (
            &format!("result|{add}|add:cloudRemove.peer.17:4:9:pull"),
            "true",
        ),
    ]);
}

#[test]
fn identical_effects_do_not_hide_different_queue_stage_failure_or_timer_state() {
    let add = "add:groupedPeers.global:6:6:edit";
    let cleared = "add:featuredSeen.global:2:2:edit;remove:featuredSeen.global";
    let delayed = "add:drafts.thread.1.-:1:5:edit";
    check(&[
        (
            &format!("result|{add};timer:99|{add};add:groupedPeers.global:7:7:edit"),
            "false",
        ),
        (&format!("state|{add};ok:0:v|{cleared};{add}"), "false"),
        (
            &format!("state|{add};transient:0;timer:1|{cleared};{cleared};{add}"),
            "false",
        ),
        (&format!("state|{delayed}|{cleared};{delayed}"), "false"),
        (
            &format!("result|{delayed};timer:99|{delayed};committed:0"),
            "true",
        ),
        (
            &format!("result|{add};ok:0:v;transient:1|{add};ok:0:v;committed:0"),
            "true",
        ),
    ]);
}

#[test]
fn app_log_failure_replaces_a_pending_delay_and_retries_ahead_of_later_entries() {
    trace(&[
        ("add:appLog.global:10:10:edit", "timer:0:30000"),
        ("timer:0", "send:1:appLog.global/10/10"),
        ("add:appLog.global:11:11:edit", "timer:2:30000"),
        ("add:appLog.global:12:12:edit", ""),
        ("flood:1:700", "timer:3:200"),
        ("waiting", "appLog.global/3/1"),
        ("timer:2", ""),
        (
            "queue",
            "appLog.global/10/10,appLog.global/11/11,appLog.global/12/12",
        ),
        ("timer:3", "send:4:appLog.global/10/10"),
        (
            "ok:4:batch:α",
            "commit:5:4:appLog.global/10/10:applied/batch:α",
        ),
        ("running", "appLog.global/10/10/5/4/1"),
        ("committed:5", "send:6:appLog.global/11/11"),
        ("waiting", ""),
        ("running", "appLog.global/11/11/6/6/0"),
        (
            "reject:6:400:LOG:INVALID",
            "commit:7:6:appLog.global/11/11:rejected/definite/400/LOG:INVALID",
        ),
        ("committed:7", "send:8:appLog.global/12/12"),
    ]);
}

#[test]
fn delayed_replacement_preserves_retry_history_until_its_predecessor_commits() {
    trace(&[
        ("add:drafts.thread.4.0:5:7:edit", "timer:0:2000"),
        ("timer:0", "send:1:drafts.thread.4.0/5/7"),
        ("transient:1", "timer:2:200"),
        ("timer:2", "send:3:drafts.thread.4.0/5/7"),
        ("add:drafts.thread.4.0:3:6:edit", "cancel:3,timer:4:2000"),
        ("waiting", "drafts.thread.4.0/4/1"),
        ("reject:3:403:late", ""),
        ("timer:4", "send:5:drafts.thread.4.0/3/7"),
        ("transient:5", "timer:6:400"),
        ("timer:6", "send:7:drafts.thread.4.0/3/7"),
        ("ok:7:", "commit:8:7:drafts.thread.4.0/3/7:applied/"),
        ("add:drafts.thread.4.0:8:9:edit", "timer:9:2000"),
        ("waiting", "drafts.thread.4.0/9/2"),
        ("timer:9", ""),
        ("waiting", "drafts.thread.4.0/-/2"),
        ("committed:8", "send:10:drafts.thread.4.0/8/9"),
        ("running", "drafts.thread.4.0/8/9/10/10/0"),
    ]);
}

#[test]
fn commit_before_replacement_timer_preserves_the_delay_and_blocks_background_work() {
    trace(&[
        ("add:pinnedChats.folder.2:3:4:edit", "timer:0:2000"),
        ("timer:0", "send:1:pinnedChats.folder.2/3/4"),
        ("transient:1", "timer:2:200"),
        ("timer:2", "send:3:pinnedChats.folder.2/3/4"),
        (
            "reject:3:400:INVALID",
            "commit:4:3:pinnedChats.folder.2/3/4:rejected/definite/400/INVALID",
        ),
        ("add:pinnedChats.folder.2:5:5:edit", "timer:5:2000"),
        ("add:localization.global:1:1:pull", ""),
        ("add:peerStories.peer.9:3:3:pull", ""),
        ("add:pinnedChats.folder.7:2:2:edit", "timer:6:2000"),
        ("committed:4", ""),
        (
            "waiting",
            "pinnedChats.folder.7/6/0,pinnedChats.folder.2/5/1",
        ),
        ("remove:pinnedChats.folder.7", ""),
        ("timer:6", ""),
        ("timer:5", "send:7:pinnedChats.folder.2/5/5"),
        ("running", "pinnedChats.folder.2/5/5/7/7/1"),
        (
            "remove:pinnedChats.folder.2",
            "cancel:7,send:8:localization.global/1/1,send:9:peerStories.peer.9/3/3",
        ),
        ("waiting", ""),
        ("ok:7:late", ""),
        (
            "running",
            "localization.global/1/1/8/8/0,peerStories.peer.9/3/3/9/9/0",
        ),
    ]);
}
