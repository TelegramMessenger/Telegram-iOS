mod common;

#[test]
fn replacing_the_page_rechecks_its_own_work_and_hole() {
    let actual = common::run(
        "Priority",
        &[
            "main 5 begin page:3,4:3,6 end pending:4,6",
            "main 5 begin page:3,4:3,6 end page:6:3,4",
            "main 5 begin end hole:3:- pending:- page:3:- fire:0",
            "main 5 begin end page:-:- pending:7",
        ],
    );
    assert_eq!(
        actual,
        [
            "hold+timer0=5|-|-|-/catch/true/0/true/false",
            "hold+timer0=5|-|-|current+release/current/false/-/true/true",
            "hold+timer0=5|-|-|-|current+release|-/current/false/-/true/true",
            "hold+timer0=5|-|current+release|-/current/false/-/true/true",
        ]
    );
}

#[test]
fn restarted_chain_shares_the_first_deadline_and_rejects_old_tokens() {
    let actual = common::run(
        "Priority",
        &[
            "main 0 begin end begin fire:1",
            "main 0 begin end begin fire:0 fire:0",
            "main 17 begin fire:0 begin fire:0 fire:1",
            "main 17 begin end fire:0 page:7:7 pending:-",
        ],
    );
    assert_eq!(
        actual,
        [
            "hold+timer0=0|-|-|-/catch/true/0/false/false",
            "hold+timer0=0|-|-|cap|-/catch/false/-/false/false",
            "hold+timer0=17|cap|hold+timer1=17|-|cap/catch/false/-/false/false",
            "hold+timer0=17|-|cap|-|current/current/false/-/true/true",
        ]
    );
}

#[test]
fn idle_wins_over_holes_and_only_a_new_chain_rearms_the_hold() {
    let actual = common::run(
        "Priority",
        &[
            "main 10000 begin hole:8:- idle idle fire:0",
            "main 1 begin page:3:- end idle begin fire:0 end",
            "ext 1 begin page:3:- end idle fire:0",
        ],
    );
    assert_eq!(actual, [
        "hold+timer0=10000|-|idle+release|-|-/idle/false/-/true/false",
        "hold+timer0=1|-|current+release|idle|catch+hold+timer1=1|-|current+release/current/false/-/true/true",
        "-|-|-|-|-/catch/false/-/false/false",
    ]);
}

#[test]
fn reset_hold_requires_a_matching_read_outside_the_first_page() {
    let actual = common::run(
        "Priority",
        &[
            "channels held 8,6,5,4,3,2 7 9",
            "channels held 8,7,4 7 9",
            "channels held 8,6 7 10",
            "channels held 4,3 8 10",
            "channels free 5,6 7 9",
        ],
    );
    assert_eq!(
        actual,
        [
            "8,4,3/7/true",
            "8,7,4/7/false",
            "8/-/false",
            "4,3/-/false",
            "/7/false"
        ]
    );
}

#[test]
fn history_suppresses_only_preloads_and_allows_withdrawal() {
    let actual = common::run("Priority", &["history held", "history free"]);
    assert_eq!(
        actual,
        [
            "0:0:0,1:1:1,1:1:1,1:1:1,1:1:1,1:1:1",
            "1:1:1,1:1:1,1:1:1,1:1:1,1:1:1,1:1:1",
        ]
    );
}

#[test]
fn pulls_wait_while_edits_only_wait_for_whole_tags() {
    let actual = common::run(
        "Priority",
        &["outbox held pull", "outbox held edit", "outbox free pull"],
    );
    assert_eq!(
        actual,
        [
            "0:0:0,0:0:0,0:0:0,0:0:0,0:0:0,0:0:0,0:0:0",
            "1:1:0,1:1:0,0:0:0,0:0:0,0:0:0,0:0:0,0:0:0",
            "1:1:0,1:1:0,1:1:0,1:1:0,1:1:0,1:1:0,1:0:1",
        ]
    );
}

#[test]
fn held_validations_leave_no_queue_but_running_reads_can_finish() {
    let actual = common::run(
        "Priority",
        &[
            "reads validate validate",
            "reads validate push drop",
            "reads open behind drop",
            "reads open equal commit",
            "reads open push equal commit",
        ],
    );
    assert_eq!(
        actual,
        [
            "-|-/0/0",
            "-|push0=31|cancel0/0/0",
            "check0|push1=25|cancel1/0/0",
            "check0|commit1|-/0/0",
            "check0|-|commit1|push2=31/1/0",
        ]
    );
}

#[test]
fn new_pending_work_does_not_regress_an_announced_page_until_another_chain() {
    let actual = common::run(
        "Priority",
        &[
            "main 8 begin page:2:- end pending:2",
            "main 8 begin page:2:- end pending:2 begin end",
            "main 8 begin page:2:- end pending:2 begin end pending:-",
        ],
    );
    assert_eq!(actual, [
        "hold+timer0=8|-|current+release|-/current/false/-/true/false",
        "hold+timer0=8|-|current+release|-|catch+hold+timer1=8|-/catch/true/1/true/false",
        "hold+timer0=8|-|current+release|-|catch+hold+timer1=8|-|current+release/current/false/-/true/true",
    ]);
}

#[test]
fn a_new_chain_invalidates_an_earlier_commit_before_the_last_pending_read_finishes() {
    let actual = common::run(
        "Priority",
        &[
            "main 22 begin page:2:2 end begin pending:-",
            "main 22 begin page:2:2 end begin pending:- end",
            "main 22 begin page:2:2 end begin pending:- fire:0 end",
        ],
    );
    assert_eq!(
        actual,
        [
            "hold+timer0=22|-|-|-|-/catch/true/0/false/false",
            "hold+timer0=22|-|-|-|-|current+release/current/false/-/true/true",
            "hold+timer0=22|-|-|-|-|cap|current/current/false/-/true/true",
        ]
    );
}

#[test]
fn held_reads_retry_existing_work_but_do_not_keep_a_withdrawn_slot() {
    let actual = common::run(
        "Priority",
        &[
            "reads open fail validate retry retry",
            "reads open fail push retry",
            "reads open fail drop retry",
        ],
    );
    assert_eq!(
        actual,
        [
            "check0|timer1=200|-|check2|-/1/0",
            "check0|timer1=200|-|push2=31/1/0",
            "check0|timer1=200|-|-/0/0",
        ]
    );
}

#[test]
fn a_held_push_can_finish_or_be_superseded_by_a_newer_mark() {
    let actual = common::run(
        "Priority",
        &[
            "reads push pushed validate commit",
            "reads push pushed newer supersede",
            "reads push pushed newer drop commit",
        ],
    );
    assert_eq!(
        actual,
        [
            "push0=31|commit1|-|-/0/0",
            "push0=31|commit1|-|push2=38/1/0",
            "push0=31|commit1|-|-|-/0/0",
        ]
    );
}

#[test]
fn visible_history_preempts_a_running_preload_and_ignores_its_late_answer() {
    let actual = common::run(
        "Priority",
        &[
            "fills released view answer withdraw close",
            "fills preload view answer close",
            "fills preload withdraw released",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0=20|cancel0+send1=70|-|-|cancel1/0/0/0",
            "-|send0=70|commit1|-/1/0/0",
            "-|-|send0=20/1/1/0",
        ]
    );
}

#[test]
fn a_started_preload_can_commit_during_the_hold_before_the_view_starts() {
    let actual = common::run(
        "Priority",
        &[
            "fills released answer view stored",
            "fills released answer withdraw stored",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0=20|commit1|-|timer2=20000+send3=70/1/2/1",
            "send0=20|commit1|-|timer2=20000/0/0/1",
        ]
    );
}
