mod common;

type Call<'a> = (&'a str, &'a str);

fn check(cases: &[&[Call<'_>]]) {
    let scripts: Vec<_> = cases
        .iter()
        .map(|steps| {
            steps
                .iter()
                .map(|step| step.0)
                .collect::<Vec<_>>()
                .join(";")
        })
        .collect();
    let inputs: Vec<_> = scripts.iter().map(String::as_str).collect();
    let results = common::run("CounterCalls", &inputs);
    for ((steps, script), result) in cases.iter().zip(scripts).zip(results) {
        let rows: Vec<_> = result.split(';').collect();
        assert_eq!(steps.len(), rows.len(), "{script}");
        for (index, ((call, want), actual)) in steps.iter().zip(rows).enumerate() {
            assert_eq!(actual, *want, "step {index} ({call}) in {script}");
        }
    }
}

const BUSY: &str = "true/true/false/false/0";
const IDLE: &str = "true/false/false/true/0";
const BACKOFF: &str = "true/false/true/false/1";
const RETRY: &str = "true/true/false/false/1";

#[test]
fn callback_guards_preserve_the_committing_slot_across_every_foreign_reply() {
    let guards = [
        "done/0/p.9/-",
        "more/0",
        "ok/1/late",
        "fail/1",
        "wait/1/75",
        "deny/1/500/LATE",
        "fire/1",
        "more/99",
        "ok/99/stale",
    ];
    let cases: Vec<_> = guards
        .iter()
        .map(|guard| {
            vec![
                ("read/p.9/33", "0/R[p.9,33]"),
                ("more/0", ""),
                ("done/0/-/-", ""),
                ("ok/0/payload", "1/read[p.9,33]=payload"),
                ("read/p.9/34", ""),
                (*guard, ""),
                ("probe/read/p.9/34", BUSY),
                ("more/1", "2/R[p.9,34]"),
                ("more/1", ""),
                ("ok/2/next", "3/read[p.9,34]=next"),
                ("done/3/p.9/p.9", ""),
                ("probe/read/p.9/34", IDLE),
                ("repair", "||||"),
            ]
        })
        .collect();
    check(&cases.iter().map(Vec::as_slice).collect::<Vec<_>>());
}

#[test]
fn failure_after_departure_keeps_the_timer_without_requeuing_a_hidden_confirmation() {
    let start = [
        ("show/m.7,r.7", "0/timer/300+1/timer/1000"),
        ("fire/0", "2/C[m.7,r.7]"),
        ("show/r.7", ""),
        ("wait/2/900", "3/timer/200"),
        ("probe/confirm/m.7", "false/false/true/false/1"),
        ("probe/confirm/r.7", BACKOFF),
    ];
    let hidden = [
        start.as_slice(),
        &[
            ("fire/3", "4/C[r.7]"),
            ("probe/confirm/m.7", "false/false/false/true/1"),
            ("show/r.7", ""),
            ("probe/confirm/m.7", "false/false/false/true/0"),
            ("probe/confirm/r.7", RETRY),
            ("fire/3", ""),
            ("fail/4", "5/timer/400"),
        ],
    ]
    .concat();
    let returned = [
        start.as_slice(),
        &[
            ("show/r.7,m.7", "4/timer/300+5/timer/1000"),
            ("fire/5", ""),
            ("probe/confirm/m.7", BACKOFF),
            ("fire/3", "6/C[r.7,m.7]"),
            ("probe/confirm/m.7", RETRY),
            ("ok/6/back", "7/confirmed[r.7,m.7]=back"),
            ("done/7/-/-", ""),
            ("probe/confirm/m.7", IDLE),
            ("probe/confirm/r.7", IDLE),
        ],
    ]
    .concat();
    check(&[&hidden, &returned]);
}

#[test]
fn independent_forums_keep_unsettled_reports_separate_across_partial_repair_and_rejection() {
    check(&[&[
        ("show/m.1.0,r.1.0,p.2.8,m.2.8", "0/timer/300+1/timer/1000"),
        ("fire/1", "2/C[m.1.0,r.1.0]+3/C[p.2.8,m.2.8]"),
        ("no/p.2.8", ""),
        ("no/r.1.0", ""),
        ("no/r.1.0", ""),
        ("no/m.1.0", ""),
        ("ok/2/forum", "4/confirmed[m.1.0,r.1.0]=forum"),
        ("no/m.2.8", ""),
        ("repair", "|p.2.8,r.1.0,m.1.0,m.2.8|||"),
        ("done/4/m.1.0,r.1.0,r.1.0/m.1.0", "5/timer/1000"),
        ("repair", "m.1.0|p.2.8,m.2.8|r.1.0=1|r.1.0=5|"),
        ("yes/p.2.8", ""),
        (
            "deny/3/403/FORUM_PRIVATE",
            "6/reject/C[p.2.8,m.2.8]/SyncCore.RequestError.definite 403 \"FORUM_PRIVATE\"",
        ),
        ("no/p.2.8", ""),
        ("repair", "m.1.0,p.2.8,m.2.8|m.2.8|r.1.0=1|r.1.0=5|"),
        ("done/6/p.2.8,m.2.8/-", ""),
        ("fire/5", "7/C[r.1.0]"),
        ("repair", "m.1.0,p.2.8,m.2.8||r.1.0=1||"),
    ]]);
}

#[test]
fn retry_repair_clears_failure_history_before_resending_the_raced_fill() {
    check(&[&[
        ("fill/r.4.0/8/13", "0/F[r.4.0,8,13]"),
        ("wait/0/0", "1/timer/200"),
        ("probe/fill/r.4.0/0/99", BACKOFF),
        ("fill/r.4.0/0/99", ""),
        ("fire/1", "2/F[r.4.0,8,13]"),
        ("fail/2", "3/timer/400"),
        ("fire/1", ""),
        ("fire/3", "4/F[r.4.0,8,13]"),
        ("ok/4/empty", "5/filled[r.4.0,8,13]=empty"),
        ("probe/fill/r.4.0/8/13", "true/true/false/false/2"),
        ("done/5/r.4,r.4.0,r.4.0/r.4.0", "6/F[r.4.0,8,13]"),
        ("probe/fill/r.4.0/8/13", BUSY),
        ("repair", "||||"),
        ("fail/6", "7/timer/200"),
        ("fire/7", "8/F[r.4.0,8,13]"),
        ("ok/8/rows", "9/filled[r.4.0,8,13]=rows"),
        ("done/9/r.4,p.4.0/-", ""),
        ("probe/fill/r.4.0/8/13", IDLE),
    ]]);
}

#[test]
fn a_ready_retry_blocked_by_capacity_loses_its_timer_but_retains_its_failure_count() {
    check(&[&[
        ("read/m.3/1", "0/R[m.3,1]"),
        ("wait/0/60", "1/timer/200"),
        ("fill/m.3/1/2", "2/F[m.3,1,2]"),
        ("fill/r.3/2/3", "3/F[r.3,2,3]"),
        ("read/p.3/4", "4/R[p.3,4]"),
        ("read/m.3/8", ""),
        ("fire/1", ""),
        ("probe/read/m.3/8", "true/false/false/true/1"),
        ("fire/1", ""),
        ("read/m.3/10", ""),
        ("read/m.3/10", ""),
        (
            "deny/3/400/INVALID",
            "5/reject/F[r.3,2,3]/SyncCore.RequestError.definite 400 \"INVALID\"",
        ),
        ("more/5", "6/R[m.3,10]"),
        ("probe/read/m.3/10", RETRY),
        ("wait/6/1234", "7/timer/400"),
        ("fire/7", "8/R[m.3,10]"),
        ("ok/8/read", "9/read[m.3,10]=read"),
        ("more/9", "10/R[m.3,10]"),
        ("probe/read/m.3/10", BUSY),
    ]]);
}

#[test]
fn a_new_repair_invalidates_only_its_own_settlement_and_ignores_duplicate_notifications() {
    check(&[&[
        ("show/m.6,r.6", "0/timer/300+1/timer/1000"),
        ("fire/0", "2/C[m.6,r.6]"),
        ("ok/2/batch", "3/confirmed[m.6,r.6]=batch"),
        ("done/3/m.6,r.6/-", "4/timer/1000+5/timer/1000"),
        ("yes/m.6", "6/timer/30000"),
        ("yes/r.6", "7/timer/30000"),
        ("yes/m.6", ""),
        ("fire/4", "8/C[m.6]"),
        ("no/m.6", ""),
        ("no/m.6", ""),
        ("ok/8/repair", "9/confirmed[m.6]=repair"),
        ("done/9/m.6/-", "10/timer/2000"),
        ("repair", "||m.6=2,r.6=1|r.6=5,m.6=10|r.6=7"),
        ("fire/6", ""),
        ("fire/7", ""),
        ("fire/7", ""),
        ("repair", "||m.6=2|r.6=5,m.6=10|"),
        ("fire/5", "11/C[r.6]"),
        ("ok/11/late", "12/confirmed[r.6]=late"),
        ("done/12/r.6/-", "13/timer/1000"),
        ("repair", "||r.6=1,m.6=2|m.6=10,r.6=13|"),
    ]]);
}

#[test]
fn a_commit_after_reentry_does_not_schedule_repair_over_an_arrival_or_a_queued_confirmation() {
    let start = [
        ("show/p.15", "0/timer/300+1/timer/1000"),
        ("fire/1", "2/C[p.15]"),
        ("ok/2/old", "3/confirmed[p.15]=old"),
        ("show/-", ""),
        ("show/p.15", "4/timer/300+5/timer/1000"),
        ("no/p.15", ""),
        ("repair", "|p.15|||"),
    ];
    let arriving = [
        start.as_slice(),
        &[
            ("done/3/p.15/-", ""),
            ("repair", "||||"),
            ("fire/0", ""),
            ("fire/4", "6/C[p.15]"),
            ("fire/5", ""),
            ("probe/confirm/p.15", BUSY),
        ],
    ]
    .concat();
    let queued = [
        start.as_slice(),
        &[
            ("fire/4", ""),
            ("fire/5", ""),
            ("done/3/p.15/-", "6/C[p.15]"),
            ("repair", "||||"),
            ("probe/confirm/p.15", BUSY),
            ("done/3/-/p.15", ""),
            ("ok/6/new", "7/confirmed[p.15]=new"),
            ("done/7/p.15/-", "8/timer/1000"),
        ],
    ]
    .concat();
    check(&[&arriving, &queued]);
}
