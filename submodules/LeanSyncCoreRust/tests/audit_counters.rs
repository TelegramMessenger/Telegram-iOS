mod common;

type Step<'a> = (&'a str, &'a str);

fn check(scenarios: &[&[Step<'_>]]) {
    let scripts: Vec<_> = scenarios
        .iter()
        .map(|steps| {
            steps
                .iter()
                .map(|(command, _)| *command)
                .collect::<Vec<_>>()
                .join(";")
        })
        .collect();
    let inputs: Vec<_> = scripts.iter().map(String::as_str).collect();
    let observations = common::run("CounterBoundaryCalls", &inputs);
    for (scenario, (steps, observation)) in scenarios.iter().zip(observations).enumerate() {
        let rows: Vec<_> = observation.split(';').collect();
        assert_eq!(rows.len(), steps.len(), "scenario {}", scenario + 1);
        for (index, ((command, expected), actual)) in steps.iter().zip(rows).enumerate() {
            assert_eq!(
                actual,
                *expected,
                "scenario {}, step {} ({command})",
                scenario + 1,
                index + 1
            );
        }
    }
}

#[test]
fn arrival_order_survives_duplicate_visibility_reordering_and_reentry() {
    let arrivals = [
        ("show/m.18,r.4,m.18", "0/timer/300+1/timer/1000"),
        ("show/r.4,m.18,p.9,r.4", "2/timer/300"),
        ("show/p.9,r.4", ""),
        ("show/p.9,r.4,p.9", ""),
        ("keys", "r.4,p.9|||"),
        ("show/m.18,p.9,r.4,m.18", "3/timer/300"),
        ("no/m.18", ""),
        ("fire/0", ""),
        ("fire/2", ""),
    ];
    let after = [
        ("keys", "|r.4,p.9,m.18||"),
        ("show/p.9,m.18,r.4", ""),
        (
            "ok/4/peer-dialogs",
            "5/confirmed[r.4,p.9,m.18]=peer-dialogs",
        ),
        ("done/5/-/-", ""),
    ];
    let quiet_first = [
        arrivals.as_slice(),
        &[
            ("fire/3", "4/C[r.4,p.9,m.18]"),
            ("fire/1", ""),
            ("fire/3", ""),
        ],
        after.as_slice(),
    ]
    .concat();
    let cap_first = [
        arrivals.as_slice(),
        &[
            ("fire/1", "4/C[r.4,p.9,m.18]"),
            ("fire/3", ""),
            ("fire/1", ""),
        ],
        after.as_slice(),
    ]
    .concat();
    check(&[&quiet_first, &cap_first]);
}

#[test]
fn chat_batch_keeps_late_kinds_for_selected_peers_and_forum_batches_keep_every_topic() {
    let chat_keys: Vec<_> = (121..=220).rev().map(|peer| format!("m.{peer}")).collect();
    let forum_keys: Vec<_> = (1..=101).map(|thread| format!("p.220.{thread}")).collect();
    let show = format!(
        "show/{},{},{},m.120,r.120.5,{},r.220,p.120,p.121",
        chat_keys[0],
        forum_keys[0],
        chat_keys[1..].join(","),
        forum_keys[1..].join(","),
    );
    let sends = format!(
        "2/C[{}]+3/C[r.120.5]+4/C[{},r.220,p.121]",
        forum_keys.join(","),
        chat_keys.join(","),
    );
    check(&[&[
        (&show, "0/timer/300+1/timer/1000"),
        ("fire/0", &sends),
        ("queue", "m.120,p.120"),
        ("ok/3/forum-topics", "5/confirmed[r.120.5]=forum-topics"),
        ("queue", "m.120,p.120"),
        ("done/5/-/-", "6/C[m.120,p.120]"),
        ("queue", ""),
        ("fire/1", ""),
    ]]);
}

#[test]
fn confirmation_commit_orders_repair_timers_before_new_work_and_rebatches_ready_keys() {
    check(&[&[
        (
            "show/m.8.4,r.8.4,p.8.0,m.8.7,p.8.7",
            "0/timer/300+1/timer/1000",
        ),
        ("fire/0", "2/C[m.8.4,r.8.4,p.8.0,m.8.7,p.8.7]"),
        ("fill/m.10/16/42", "3/F[m.10,16,42]"),
        ("read/r.10/31", "4/R[r.10,31]"),
        ("fill/p.10/17/43", ""),
        ("no/p.8.7", ""),
        ("no/m.8.4", ""),
        ("no/m.8.7", ""),
        ("no/r.8.4", ""),
        (
            "ok/2/topics",
            "5/confirmed[m.8.4,r.8.4,p.8.0,m.8.7,p.8.7]=topics",
        ),
        ("yes/r.8.4", ""),
        (
            "done/5/p.8.0,m.8.4/m.8.7",
            "6/timer/1000+7/timer/1000+8/timer/1000+9/F[p.10,17,43]",
        ),
        ("keys", "|m.8.4,r.8.4,p.8.0,m.8.7,p.8.7|m.8.7|"),
        ("timers", "p.8.7=1,m.8.4=1,p.8.0=1|p.8.0=6,m.8.4=7,p.8.7=8|"),
        ("fire/7", ""),
        ("fire/8", ""),
        ("fire/6", ""),
        ("fire/7", ""),
        ("queue", "m.8.4,p.8.7,p.8.0"),
        ("ok/4/affected-history", "10/read[r.10,31]=affected-history"),
        ("done/10/-/-", "11/C[m.8.4,p.8.7,p.8.0]"),
        ("queue", ""),
        ("no/m.8.7", ""),
    ]]);
}

#[test]
fn repeated_failures_reach_the_retry_cap_and_a_rejected_commit_resets_the_slot() {
    let mut steps = vec![(
        "fill/p.77.1001/202/219".to_owned(),
        "0/F[p.77.1001,202,219]".to_owned(),
    )];
    let delays = (1..=24).map(|failures| failures * 200).chain([5000, 5000]);
    for (index, delay) in delays.enumerate() {
        let request = index * 2;
        let timer = request + 1;
        let error = if index == 24 {
            format!("wait/{request}/600")
        } else {
            format!("fail/{request}")
        };
        steps.push((error, format!("{timer}/timer/{delay}")));
        steps.push((
            format!("fire/{timer}"),
            format!("{}/F[p.77.1001,202,219]", request + 2),
        ));
    }
    let ending = [
        (
            "deny/52/400/MSG_ID_INVALID",
            r#"53/reject/F[p.77.1001,202,219]/SyncCore.RequestError.definite 400 "MSG_ID_INVALID""#,
        ),
        ("waiting", "F:p.77.1001=-/26"),
        ("ok/52/late-page", ""),
        ("fire/51", ""),
        ("done/53/-/-", ""),
        ("waiting", ""),
        ("fill/p.77.1001/203/219", "54/F[p.77.1001,203,219]"),
        ("fail/54", "55/timer/200"),
        ("waiting", "F:p.77.1001=55/1"),
    ];
    let mut scenario: Vec<_> = steps
        .iter()
        .map(|(command, expected)| (command.as_str(), expected.as_str()))
        .collect();
    scenario.extend(ending);
    check(&[&scenario]);
}

#[test]
fn running_read_duplicates_preserve_the_pending_version_across_retries_and_commits() {
    check(&[&[
        ("show/r.33.0", "0/timer/300+1/timer/1000"),
        ("fire/0", "2/C[r.33.0]"),
        ("read/r.33.0/41", "3/R[r.33.0,41]"),
        ("fill/r.33.0/77/94", "4/F[r.33.0,77,94]"),
        ("read/r.33.0/42", ""),
        ("fail/4", "5/timer/200"),
        ("wait/3/45", "6/timer/200"),
        ("fire/6", "7/R[r.33.0,42]"),
        ("read/r.33.0/44", ""),
        ("read/r.33.0/42", ""),
        (
            "ok/7/affected-history",
            "8/read[r.33.0,42]=affected-history",
        ),
        ("read/r.33.0/42", ""),
        ("read/r.33.0/44", ""),
        ("queue", "F[r.33.0,77,94],R[r.33.0,44]"),
        ("done/8/-/-", "9/R[r.33.0,44]"),
        (
            "deny/9/400/TOPIC_DELETED",
            r#"10/reject/R[r.33.0,44]/SyncCore.RequestError.definite 400 "TOPIC_DELETED""#,
        ),
        ("read/r.33.0/45", ""),
        ("done/10/-/-", "11/R[r.33.0,45]"),
        ("fail/11", "12/timer/200"),
        ("waiting", "R:r.33.0=12/1,F:r.33.0=5/1"),
        ("fire/5", "13/F[r.33.0,77,94]"),
        ("fire/12", "14/R[r.33.0,45]"),
        ("keys", "|r.33.0||"),
        ("queue", ""),
    ]]);
}

#[test]
fn raced_fills_and_partial_reads_rejoin_the_back_of_their_priority_queue() {
    let occupied = [
        ("fill/m.101/1/24", "0/F[m.101,1,24]"),
        ("read/p.102/12", "1/R[p.102,12]"),
        ("fill/r.103/2/36", "2/F[r.103,2,36]"),
    ];
    let raced_fill = [
        occupied.as_slice(),
        &[
            ("fill/r.104/5/19", ""),
            ("read/m.105/26", ""),
            ("ok/0/mention-page", "3/filled[m.101,1,24]=mention-page"),
            ("done/3/m.101/-", "4/F[r.104,5,19]"),
            ("queue", "R[m.105,26],F[m.101,1,24]"),
            ("ok/1/affected-history", "5/read[p.102,12]=affected-history"),
            ("done/5/-/-", "6/F[m.101,1,24]"),
            ("ok/2/reaction-page", "7/filled[r.103,2,36]=reaction-page"),
            ("done/7/-/-", "8/R[m.105,26]"),
            ("queue", ""),
        ],
    ]
    .concat();
    let partial_read = [
        occupied.as_slice(),
        &[
            ("read/m.105/26", ""),
            ("read/r.106/27", ""),
            ("ok/1/affected-history", "3/read[p.102,12]=affected-history"),
            ("more/3", "4/R[m.105,26]"),
            ("queue", "R[r.106,27],R[p.102,12]"),
            ("ok/0/mention-page", "5/filled[m.101,1,24]=mention-page"),
            ("done/5/-/-", "6/R[r.106,27]"),
            ("ok/2/reaction-page", "7/filled[r.103,2,36]=reaction-page"),
            ("done/7/-/-", "8/R[p.102,12]"),
            ("queue", ""),
        ],
    ]
    .concat();
    check(&[&raced_fill, &partial_read]);
}
