mod common;

fn check_steps(scenario: &str, expected: &[&str]) {
    let actual = common::run("OneStepEdges", &[scenario]);
    let steps: Vec<_> = actual[0].split(" | ").collect();
    assert_eq!(steps, expected, "{scenario}");
}

#[test]
fn flush_uses_delay_order_and_leaves_retries_and_unselected_threads_on_their_timers() {
    check_steps(
        "flush",
        &[
            "- T[out/0/2000,out/1/2000,out/2/2000] D[draft/77/-/0,draft/77/0/1,draft/77/5/2] Q[]",
            "more,more T[out/0/2000] D[draft/77/-/0] Q[1,2]",
            "out/3/draft/77/0/20..20,more T[out/0/2000] D[draft/77/-/0] Q[2]",
            "out/4/draft/77/5/30..30 T[out/0/2000] D[draft/77/-/0] Q[]",
            "wake/200/- T[out/0/2000,out/5/200] D[draft/77/-/0] Q[]",
            "- T[out/0/2000,out/5/200] D[draft/77/-/0] Q[]",
            "more,wake/2000/- T[out/0/2000] D[draft/77/-/0] Q[5]",
            "out/6/draft/77/0/20..20 T[out/0/2000] D[draft/77/-/0] Q[]",
            "more,wake/-/- T[] D[] Q[0]",
            "out/7/draft/77/-/10..10 T[] D[] Q[]",
        ],
    );
}

#[test]
fn flush_removes_an_orphaned_slot_without_firing_a_matching_token_from_another_domain() {
    check_steps(
        "orphan",
        &[
            "more,wake/3000/- T[channel/9/3000] D[draft/77/0/9] Q[0]",
            "out/1/draft/77/-/10..10 T[channel/9/3000] D[draft/77/0/9] Q[]",
            "- T[channel/9/3000] D[] Q[]",
        ],
    );
}

#[test]
fn removing_an_outbox_slot_drops_it_from_both_holds_and_idle_reoffers_its_surviving_neighbor() {
    check_steps(
        "outbox-hold",
        &[
            "release/true,released/true B[] I[] Atrue",
            "- B[] I[stickers/10..10/false,masks/20..20/true] Atrue",
            "hold,wake/-/200 B[] I[stickers/10..10/false,masks/20..20/true] Atrue",
            concat!(
                "- B[stickers/11..11/true,emoji/30..30/false,draft/77/-/40..40/true,draft/77/0/50..50/true]",
                " I[stickers/10..10/false,masks/20..20/true] Atrue",
            ),
            "- B[emoji/30..30/false,draft/77/-/40..40/true,draft/77/0/50..50/true] I[masks/20..20/true] Atrue",
            "- B[emoji/30..30/false,draft/77/-/40..40/true] I[masks/20..20/true] Atrue",
            concat!(
                "release/true,again-out/emoji/30..30/false,again-out/draft/77/-/40..40/true,released/true",
                " B[] I[masks/20..20/true] Atrue",
            ),
            "account-send/1 B[] I[masks/20..20/true] Atrue",
            "account-commit/2 B[] I[masks/20..20/true] Atrue",
            "account-end/3,chain-ended/3/false,first-page/1 B[] I[masks/20..20/true] Atrue",
            "priority-idle,account-idle,again-out/masks/20..20/true B[] I[] Afalse",
        ],
    );
}

#[test]
fn history_withdrawal_matches_the_full_entry_while_visible_work_still_runs() {
    check_steps(
        "history-hold",
        &[
            "- H[17/0/2/range/11/10/4/false,17/0/2/range/11/10/4/true,17/0/2/around/10/4/false]",
            "- H[17/0/2/range/11/10/4/false,17/0/2/around/10/4/false]",
            "- H[17/0/2/range/11/10/4/false,17/0/2/around/10/4/false]",
            "history/0/17/0/2/range/11/10/4/false H[17/0/2/range/11/10/4/false,17/0/2/around/10/4/false]",
            "release/true,again-history/17/0/2/range/11/10/4/false,again-history/17/0/2/around/10/4/false,released/true H[]",
        ],
    );
}

#[test]
fn first_page_hands_back_only_matching_reset_reads_in_their_original_order() {
    check_steps(
        "channel-hold",
        &[
            "- C[0/13,1/21,2/34]",
            "read/3/55 C[0/13,1/21,2/34]",
            "more C[0/13,1/21,2/34]",
            "read/0/13,read/2/34 C[1/21]",
            "release/true,read/1/21,released/true C[]",
        ],
    );
}

#[test]
fn release_sorts_validations_and_references_and_skips_duplicate_or_withdrawn_keys() {
    check_steps(
        "sorted-release",
        &[concat!(
            "release/true,again-read/8/-,again-read/8/0,again-read/8/9,again-read/9/-,",
            "again-ref/reply/4,again-ref/reply/7,again-ref/topic/3,again-ref/emoji/0,released/true",
        )],
    );
}

#[test]
fn foreground_fires_expired_wall_timers_and_only_shortens_later_uptime_deadlines() {
    check_steps(
        "foreground",
        &[
            "wake/1060/75 T[8/1250/950,2/1100/1240,3/1060/1750,9/1300/-,11/75/-] Q[]",
            "more,wake/1050/75 T[2/1050/1240,3/1060/1750,9/1300/-,11/75/-] Q[8]",
            "- T[2/1050/1240,3/1060/1750,9/1300/-,11/75/-] Q[8]",
            "more,wake/1060/75 T[3/1060/1750,9/1300/-,11/75/-] Q[8,2]",
        ],
    );
}
