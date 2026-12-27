mod common;

const STORED: &str = "{ pts := 40, qts := 7, date := 1000, seq := 12 }";
const ADVANCED: &str = "{ pts := 42, qts := 8, date := 1010, seq := 13 }";
const SIGNED: &str = "{ pts := 42, qts := 2147483648, date := 1000, seq := 2147483648 }";
const TOKEN: &str = "{ n := 19 }";
const WEB_PAGE: &str =
    "{ span := some { last := 40, count := 1 }, kind := SyncCore.UpdateKind.webPage, content := 703 }";
const DELETION: &str = concat!(
    "{ span := some { last := 41, count := 1 }, ",
    "kind := SyncCore.UpdateKind.delete #[63, 11], content := 702 }",
);
const QTS_UPDATE: &str =
    "{ span := some { last := 8, count := 1 }, kind := SyncCore.UpdateKind.other, content := 704 }";
const REVISION: &str = concat!(
    "{ span := none, kind := SyncCore.UpdateKind.edit ",
    "{ key := { peer := SyncCore.PeerId.chat { id := 4 }, id := 63 }, date := 1001, ",
    "editDate := some 1009, content := 701 }, content := 705 }",
);

fn assert_distinct(cases: &[(&str, usize)]) {
    let inputs: Vec<_> = cases.iter().map(|(name, _)| format!("eq:{name}")).collect();
    let arguments: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("AccountIdentity", &arguments);
    for ((name, count), result) in cases.iter().zip(actual) {
        let expected = (0..*count)
            .map(|index| index.to_string())
            .collect::<Vec<_>>()
            .join("/");
        assert_eq!(result, expected, "{name}");
    }
}

fn account_state(reset_context: &str) -> String {
    format!(
        "{{ policy := {{ gapWaitMillis := 345, kind := SyncCore.Account.PolicyKind.notificationExtension }}, \
         stored := some {STORED}, queue := \
         [{{ op := SyncCore.Account.Op.fetchDifference #[3, 0, 3], \
         running := some (SyncCore.Account.Running.commit {TOKEN} \
         (SyncCore.Account.AfterCommit.difference true #[3, 0, 3] {ADVANCED})) }}, \
         {{ op := SyncCore.Account.Op.stateBarrier [5, 0, 5] #[8, 0], running := none }}], \
         status := SyncCore.SyncStatus.catchingUp, nextToken := 20, resets := 2, \
         channelResets := SyncCore.Account.ChannelResets.{reset_context} }}"
    )
}

fn date_update(content: u32) -> String {
    format!("{{ span := none, kind := SyncCore.UpdateKind.other, content := {content} }}")
}

fn sequence_diagnostics(signed: bool, reset: bool) -> String {
    let dated = format!(
        "{}, {}, {}",
        date_update(706),
        date_update(707),
        date_update(708)
    );
    let (updates, merges, state) = if signed {
        (
            format!("{WEB_PAGE}, {DELETION}, {dated}"),
            "70, 72, 76, 77, 75",
            SIGNED,
        )
    } else {
        (
            format!("{WEB_PAGE}, {DELETION}, {QTS_UPDATE}, {REVISION}, {dated}"),
            "70, 72, 73, 74, 76, 77, 75",
            ADVANCED,
        )
    };
    let follow_up = if reset { "poll" } else { "awaitGap" };
    format!(
        "{{ updates := #[{updates}], merges := #[{merges}], updatesDate := some 990, \
         state := {state}, advanced := true, missingUpdates := true, hadReset := {reset} }} \
         | SyncCore.Account.FollowUp.{follow_up}"
    )
}

#[test]
fn operations_keep_queue_phase_source_order_subscriber_order_and_nested_message_ids() {
    assert_distinct(&[("op", 22)]);
}

#[test]
fn running_operations_and_commit_continuations_keep_tokens_guards_and_payload_order() {
    assert_distinct(&[("running", 44), ("after", 11)]);
}

#[test]
fn state_entries_and_steps_compare_policy_order_and_nested_mutations() {
    assert_distinct(&[("state", 16), ("entry", 5), ("stepped", 4)]);
}

#[test]
fn sequencing_distinguishes_each_result_field_and_each_follow_up() {
    assert_distinct(&[("sequence", 11), ("follow-up", 3)]);
}

#[test]
fn state_and_stepped_diagnostics_preserve_head_commit_and_channel_reset_context() {
    let early = account_state("endedEarly (some 0)");
    let awaiting = account_state("awaiting");
    let stepped = format!(
        "{{ state := {early}, effects := #[SyncCore.Account.Effect.endChain {TOKEN} #[3, 0, 3], \
         SyncCore.Account.Effect.status (SyncCore.SyncStatus.catchingUp)] }}"
    );
    let actual = common::run(
        "AccountIdentity",
        &["state", "awaiting", "stepped", "empty"],
    );
    assert_eq!(
        actual,
        [
            early,
            awaiting,
            stepped,
            concat!(
                "{ policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, ",
                "stored := none, queue := [], status := SyncCore.SyncStatus.catchingUp, ",
                "nextToken := 0, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }",
            )
            .to_owned(),
        ]
    );
}

#[test]
fn sequencing_diagnostics_keep_stable_same_date_order_and_prioritize_a_real_reset() {
    let actual = common::run(
        "AccountIdentity",
        &[
            "sequence:gap",
            "sequence:reset",
            "sequence:covered",
            "sequence:empty",
        ],
    );
    let empty = format!(
        "{{ updates := #[], merges := #[], updatesDate := none, state := {STORED}, \
         advanced := false, missingUpdates := false, hadReset := false }} | SyncCore.Account.FollowUp.apply"
    );
    assert_eq!(
        actual,
        [
            sequence_diagnostics(false, false),
            sequence_diagnostics(false, true),
            sequence_diagnostics(false, false),
            empty,
        ]
    );
}

#[test]
fn signed_qts_and_seq_obstruct_their_spans_but_leave_pts_and_dated_updates_intact() {
    let actual = common::run("AccountIdentity", &["sequence:signed"]);
    assert_eq!(actual, [sequence_diagnostics(true, false)]);
}

#[test]
fn a_callback_matches_only_the_token_of_the_running_head() {
    let actual = common::run(
        "AccountIdentity",
        &["wait:19", "wait:20", "wait:0", "wait:7"],
    );
    assert_eq!(
        actual,
        [
            "true/false/false",
            "false/false/false",
            "false/false/false",
            "false/false/false"
        ],
    );
}
