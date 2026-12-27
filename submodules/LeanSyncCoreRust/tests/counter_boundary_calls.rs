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
    let results = common::run("CounterBoundaryCalls", &inputs);
    for ((steps, script), result) in cases.iter().zip(scripts).zip(results) {
        let rows: Vec<_> = result.split(';').collect();
        assert_eq!(steps.len(), rows.len(), "{script}");
        for (index, ((call, want), actual)) in steps.iter().zip(rows).enumerate() {
            assert_eq!(actual, *want, "step {index} ({call}) in {script}");
        }
    }
}

const ARRIVAL: &str = "0/timer/300+1/timer/1000";

#[test]
fn saturated_queue_separates_chat_keys_from_topics_and_filters_departures() {
    check(&[&[
        ("fill/m.90/1/2", "0/F[m.90,1,2]"),
        ("fill/m.91/1/2", "1/F[m.91,1,2]"),
        ("fill/m.92/1/2", "2/F[m.92,1,2]"),
        (
            "show/m.5,p.5.0,r.5,m.6.1,r.5.2,p.7",
            "3/timer/300+4/timer/1000",
        ),
        ("fire/3", ""),
        ("batch/m.5", "m.5,r.5,p.7"),
        ("batch/p.5.0", "p.5.0,r.5.2"),
        ("batch/m.6.1", "m.6.1"),
        ("want/r.5", "m.5,p.5.0,r.5,m.6.1,r.5.2,p.7"),
        ("show/p.7,r.5.2,m.5,p.5.0", ""),
        ("queue", "m.5,p.5.0,r.5.2,p.7"),
        ("ok/0/x", "5/filled[m.90,1,2]=x"),
        ("done/5/-/-", "6/C[p.5.0,r.5.2]"),
        ("batch/m.5", "m.5,p.7"),
        ("ok/6/y", "7/confirmed[p.5.0,r.5.2]=y"),
        ("done/7/-/-", "8/C[m.5,p.7]"),
    ]]);
}

#[test]
fn leading_failed_slots_set_the_delay_for_a_batch_with_a_fresh_tail() {
    check(&[&[
        ("show/m.1,r.2", ARRIVAL),
        ("fire/0", "2/C[m.1,r.2]"),
        ("fail/2", "3/timer/200"),
        ("show/m.1,r.2,p.3", "4/timer/300+5/timer/1000"),
        ("fill/p.4/1/9", "6/F[p.4,1,9]"),
        ("fill/p.5/1/9", "7/F[p.5,1,9]"),
        ("fill/p.6/1/9", "8/F[p.6,1,9]"),
        ("fire/4", ""),
        ("batch/p.3", "p.3"),
        ("fire/3", ""),
        ("waiting", "m.1=-/1,r.2=-/1"),
        ("batch/p.3", "m.1,r.2,p.3"),
        ("ok/6/a", "9/filled[p.4,1,9]=a"),
        ("done/9/-/-", "10/C[m.1,r.2,p.3]"),
        ("fail/10", "11/timer/400"),
        ("waiting", "m.1=11/2,r.2=11/2,p.3=11/2"),
        ("show/m.1,p.3", ""),
        ("waiting", "m.1=11/2,p.3=11/2"),
        ("fire/11", "12/C[m.1,p.3]"),
    ]]);
}

#[test]
fn replacing_a_middle_read_moves_it_to_the_tail_and_more_respects_a_newer_version() {
    check(&[&[
        ("fill/m.3/1/2", "0/F[m.3,1,2]"),
        ("fill/r.3/1/2", "1/F[r.3,1,2]"),
        ("fill/p.3/1/2", "2/F[p.3,1,2]"),
        ("read/m.3/4", ""),
        ("read/r.3/5", ""),
        ("read/p.3/6", ""),
        ("read/r.3/7", ""),
        ("read/p.3/6", ""),
        ("queue", "R[m.3,4],R[p.3,6],R[r.3,7]"),
        ("ok/1/a", "3/filled[r.3,1,2]=a"),
        ("done/3/-/-", "4/R[m.3,4]"),
        ("read/m.3/10", ""),
        ("ok/4/b", "5/read[m.3,4]=b"),
        ("more/5", "6/R[p.3,6]"),
        ("queue", "R[r.3,7],R[m.3,10]"),
        ("fail/6", "7/timer/200+8/R[r.3,7]"),
        ("read/p.3/8", ""),
        ("queue", "R[m.3,10],R[p.3,8]"),
        ("fire/7", ""),
        ("more/5", ""),
        ("ok/8/c", "9/read[r.3,7]=c"),
        ("done/9/-/-", "10/R[m.3,10]"),
        ("queue", "R[p.3,8]"),
    ]]);
}

#[test]
fn definite_answer_and_commit_end_only_visible_keys_once() {
    check(&[&[
        ("show/m.1,r.2,p.3", ARRIVAL),
        ("fire/1", "2/C[m.1,r.2,p.3]"),
        ("no/m.1", ""),
        ("no/r.2", ""),
        ("show/r.2,p.3", ""),
        (
            "deny/2/403/DENIED",
            "3/reject/C[m.1,r.2,p.3]/SyncCore.RequestError.definite 403 \"DENIED\"",
        ),
        ("keys", "|r.2,p.3|r.2,p.3|r.2"),
        ("done/3/r.2,p.3/m.1,r.2,p.3", ""),
        ("keys", "|r.2,p.3|r.2,p.3|"),
        ("yes/m.1", ""),
        ("no/r.2", ""),
        ("timers", "||"),
        ("show/p.3", ""),
        ("keys", "|p.3|p.3|"),
        ("show/r.2,p.3", "4/timer/300+5/timer/1000"),
        ("fire/4", "6/C[r.2]"),
    ]]);
}

#[test]
fn more_on_non_read_commits_releases_capacity_without_repair_or_replay() {
    check(&[&[
        ("show/r.4", ARRIVAL),
        ("fire/0", "2/C[r.4]"),
        ("no/r.4", ""),
        ("fill/m.2/2/4", "3/F[m.2,2,4]"),
        ("read/m.2/5", "4/R[m.2,5]"),
        ("fill/p.3/6/8", ""),
        ("read/p.3/9", ""),
        ("ok/2/v", "5/confirmed[r.4]=v"),
        ("more/5", "6/F[p.3,6,8]"),
        ("keys", "|r.4||r.4"),
        ("timers", "||"),
        ("ok/3/w", "7/filled[m.2,2,4]=w"),
        ("more/7", "8/R[p.3,9]"),
        ("yes/r.4", ""),
        ("keys", "|r.4||"),
        ("queue", ""),
    ]]);
}

#[test]
fn middle_settle_resets_only_its_retry_level_and_stale_callbacks_leave_neighbors_intact() {
    check(&[&[
        ("show/m.1,r.1,p.1", ARRIVAL),
        ("fire/0", "2/C[m.1,r.1,p.1]"),
        ("ok/2/k", "3/confirmed[m.1,r.1,p.1]=k"),
        (
            "done/3/m.1,r.1,p.1/-",
            "4/timer/1000+5/timer/1000+6/timer/1000",
        ),
        ("yes/m.1", "7/timer/30000"),
        ("yes/r.1", "8/timer/30000"),
        ("yes/p.1", "9/timer/30000"),
        ("fire/8", ""),
        ("fire/5", "10/C[r.1]"),
        ("fire/5", ""),
        ("timers", "p.1=1,m.1=1|m.1=4,p.1=6|m.1=7,p.1=9"),
        ("ok/10/retry", "11/confirmed[r.1]=retry"),
        ("done/11/r.1/-", "12/timer/1000"),
        ("fire/8", ""),
        ("fire/6", "13/C[p.1]"),
        ("ok/13/back", "14/confirmed[p.1]=back"),
        ("done/14/p.1/-", "15/timer/2000"),
        ("fire/9", ""),
        ("timers", "p.1=2,r.1=1,m.1=1|m.1=4,r.1=12,p.1=15|m.1=7"),
    ]]);
}

#[test]
fn visibility_before_arrival_respects_a_failed_hidden_slots_backoff() {
    check(&[&[
        ("show/m.1", ARRIVAL),
        ("fire/0", "2/C[m.1]"),
        ("show/-", ""),
        ("fail/2", "3/timer/200"),
        ("shown/m.1", "m.1"),
        ("waiting", "m.1=3/1"),
        ("queue", ""),
        ("no/m.1", ""),
        ("timers", "||"),
        ("fire/3", ""),
        ("no/m.1", "4/timer/1000"),
        ("fire/4", "5/C[m.1]"),
        ("fail/5", "6/timer/400"),
    ]]);
}

#[test]
fn independent_slots_on_the_same_key_keep_distinct_waits_across_commit_and_retry() {
    let prefix = [
        ("show/r.8.0", ARRIVAL),
        ("fire/0", "2/C[r.8.0]"),
        ("read/r.8.0/9", "3/R[r.8.0,9]"),
        ("fill/r.8.0/5/12", "4/F[r.8.0,5,12]"),
        ("fail/2", "5/timer/200"),
        ("wait/3/7", "6/timer/200"),
        ("fail/4", "7/timer/200"),
        ("waiting", "F:r.8.0=7/1,R:r.8.0=6/1,r.8.0=5/1"),
        ("fire/6", "8/R[r.8.0,9]"),
        ("waiting", "F:r.8.0=7/1,R:r.8.0=-/1,r.8.0=5/1"),
    ];
    check(&[
        &[
            &prefix[..],
            &[
                ("ok/8/next", "9/read[r.8.0,9]=next"),
                ("more/9", "10/R[r.8.0,9]"),
                ("waiting", "F:r.8.0=7/1,r.8.0=5/1"),
                ("fail/10", "11/timer/200"),
                ("fire/5", "12/C[r.8.0]"),
                ("waiting", "R:r.8.0=11/1,F:r.8.0=7/1,r.8.0=-/1"),
            ],
        ]
        .concat(),
        &[
            &prefix[..],
            &[
                ("fail/8", "9/timer/400"),
                ("show/-", ""),
                ("fire/5", ""),
                ("fire/6", ""),
                ("waiting", "R:r.8.0=9/2,F:r.8.0=7/1"),
                ("fire/7", "10/F[r.8.0,5,12]"),
                ("fire/9", "11/R[r.8.0,9]"),
            ],
        ]
        .concat(),
    ]);
}
