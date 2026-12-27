mod common;

fn assert_trace(scenario: &str, expected: &[&str]) {
    let actual = common::run("OneLaunch", &[scenario]);
    let steps: Vec<_> = actual[0].split(" | ").collect();
    assert_eq!(steps, expected, "{scenario}");
}

#[test]
fn names_deduplicate_and_replace_tops_only_when_the_page_changes() {
    assert_trace(
        "naming",
        &[
            "chain-start,poll/0 g1/true/false N[] T[] P[41.43.42]",
            "more g1/true/false N[41.42.44] T[41:4:false,42:9:false] P[42.41.43.44]",
            "more g1/true/false N[41.42.44] T[41:4:false,42:9:false] P[42.41.43.44]",
            "more g1/true/false N[41.42.44] T[41:4:false,42:9:true] P[41.43.44]",
            "more g1/true/false N[41.42.44] T[41:4:false,42:9:true,44:11:false] P[44.41.43]",
            "more g1/true/false N[41.42.44] T[42:9:true,44:11:false,41:6:false] P[44.41.43]",
            "more g1/true/false N[41.42.44] T[42:9:true,44:11:false,41:6:false] P[44.41.43]",
            "more g0/false/false N[] T[] P[]",
            "same:true/true",
            "reset:41.42.44/true/99/false/41.42.44/true",
        ],
    );
}

#[test]
fn queued_page_reports_read_the_latest_store_and_named_top_when_they_run() {
    assert_trace(
        "page-race",
        &[
            "more g1/true/true N[42] T[42:9:true] P[45] priority[41.43.42/false/]",
            "more g1/true/true N[42] T[42:9:true] P[45] priority[45/true/]",
            "more g1/true/true N[42] T[42:9:true] P[45] priority[45/true/]",
        ],
    );
}

#[test]
fn an_old_page_completion_cannot_release_a_restarted_catch_up_chain() {
    assert_trace(
        "restart",
        &[
            "account-end/3/0,chain-end/3/false,first-page/1 g1/false/false N[] T[] P[41.43.42]",
            concat!(
                "priority/SyncCore.Priority.Status.idle,release/false,released/false,",
                "account/SyncCore.SyncStatus.idle g1/false/false N[] T[] P[41.43.42]",
            ),
            concat!(
                "chain-start,priority/SyncCore.Priority.Status.catchingUp,hold,",
                "account/SyncCore.SyncStatus.catchingUp,poll/4 g2/true/false N[] T[] P[41.43.42]",
            ),
            "- g2/true/false N[] T[] P[41.43.42]",
            "more g2/true/false N[] T[] P[41.43.42]",
            "priority/SyncCore.Priority.Status.chatListCurrent,release/false,released/false g2/true/false N[] T[] P[41.43.42]",
        ],
    );
}

fn refresh_row(
    effects: &str,
    timers: &[&str],
    queued: &str,
    active: u32,
    in_flight: u32,
) -> String {
    format!(
        "{effects} T[{}] Q[{queued}] R{active}/{in_flight}",
        timers.join(","),
    )
}

#[test]
fn refresh_leases_use_connected_time_while_periods_and_retries_use_wall_and_uptime() {
    let initial = [
        "refresh/0/conn/10110/-/1",
        "refresh/1/conn/10110/-/2",
        "refresh/2/conn/10110/-/3",
        "refresh/3/conn/10110/-/4",
    ];
    let period = "refresh/4/up/102/1002/5";
    let fifth_lease = "refresh/5/conn/10110/-/6";
    let retry = "refresh/6/up/166/1066/7";
    let sixth_lease = "refresh/7/conn/10110/-/8";
    let answered = [&initial[..], &[period, fifth_lease]].concat();
    let failed = [&answered[..], &[retry, sixth_lease]].concat();
    let marked = [&initial[..], &[fifth_lease, retry, sixth_lease]].concat();
    let expected = [
        refresh_row(
            "release/true,refresh-held/false,released/true",
            &[],
            "",
            0,
            0,
        ),
        refresh_row(
            concat!(
                "send/0/appConfiguration/true,send/1/termsOfService/false,",
                "send/2/appUpdate/false,send/3/promoData/false,wake/-/10110",
            ),
            &initial,
            "",
            4,
            4,
        ),
        refresh_row(
            "send/5/contactBirthdays/false,wake/102/10110",
            &answered,
            "",
            4,
            4,
        ),
        refresh_row("send/7/globalNotificationSettings/false", &failed, "", 4, 4),
        refresh_row("-", &marked, "", 4, 4),
        refresh_row(
            "more,more,more,more,more,more,wake/166/-",
            &[retry],
            "refresh/0/-,refresh/1/-,refresh/2/-,refresh/3/-,refresh/5/-,refresh/7/-",
            4,
            4,
        ),
        refresh_row(
            "more",
            &[retry],
            "refresh/2/-,refresh/3/-,refresh/5/-,refresh/7/-",
            4,
            4,
        ),
        refresh_row(
            "send/8/appConfiguration/true,more,wake/166/20100",
            &[retry, "refresh/8/conn/20100/-/9"],
            "refresh/3/-,refresh/5/-,refresh/7/-",
            4,
            5,
        ),
    ];
    let borrowed = expected.each_ref().map(String::as_str);
    assert_trace("refresh", &borrowed);
}

#[test]
fn simultaneously_due_timers_follow_deadline_and_creation_order_behind_the_posted_input() {
    assert_trace(
        "timers",
        &[
            "before/S3",
            concat!(
                "more,more,more,more,more,more,more,more,wake/105/- T[history/9/up/105/-/7] ",
                "Q[account/-/0,priority/8/-,channels/9/-,account/9/-,outbox/9/-,refresh/9/-,topicList/9/-,refs/9/-] S0",
            ),
            concat!(
                "probe/0,more T[history/9/up/105/-/7] ",
                "Q[priority/8/-,channels/9/-,account/9/-,outbox/9/-,refresh/9/-,topicList/9/-,refs/9/-] S0",
            ),
        ],
    );
}

#[test]
fn page_positions_preserve_none_zero_and_large_sources_in_the_generated_channel_input() {
    let actual = common::run("OneLaunch", &["position:18446744073709551616"]);
    let fields: Vec<_> = actual[0].split(" ; ").collect();
    assert_eq!(
        &fields[..7],
        [
            "9|17/0|true|0|18446744073709551616",
            "10|17/0|true|0|18446744073709551616",
            "9|-|true|0|18446744073709551616",
            "9|17/-|true|0|18446744073709551616",
            "9|17/0|false|0|18446744073709551616",
            "9|17/0|true|-|18446744073709551616",
            "9|17/0|true|0|18446744073709551617",
        ],
    );
    let expected: Vec<Vec<_>> = (0..7)
        .map(|left| (0..7).map(|right| left == right).collect())
        .collect();
    assert_eq!(fields.len(), 8);
    assert_eq!(fields[7], format!("{expected:?}"));
}

#[test]
fn inbox_heads_keep_internal_launch_timer_and_zero_tag_distinct() {
    assert_trace(
        "heads",
        &[
            "made/SyncCore.One.Domain.priority",
            "launched",
            "-",
            "fired/SyncCore.One.Domain.priority/0",
            "fired/SyncCore.One.Domain.priority/0",
            "posted/0",
        ],
    );
}

#[test]
fn named_reset_envelope_carries_duplicate_ids_before_the_step_deduplicates_them() {
    let actual = common::run("OneLaunch", &["envelope"]);
    assert_eq!(
        actual,
        [concat!(
            "42.42/[{ channel := { id := 42 }, rank := [9], stored := true }]/true ; ",
            "more g0/false/false N[42] T[42:9:true] P[41.43]",
        )],
    );
}
