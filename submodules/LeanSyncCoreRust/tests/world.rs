mod common;

fn numbers(csv: &str) -> Vec<u64> {
    csv.split(',').map(|v| v.parse().unwrap()).collect()
}

fn summaries(mode: &str, seeds: &[u64], steps: u64) -> Vec<String> {
    let scripts: Vec<_> = seeds
        .iter()
        .map(|seed| format!("{mode}:{seed}:{steps}:3"))
        .collect();
    common::run(
        "WorldModel",
        &scripts.iter().map(String::as_str).collect::<Vec<_>>(),
    )
}

fn session(mode: &str, seeds: &[u64], channels: bool) {
    for (seed, row) in seeds.iter().zip(summaries(mode, seeds, 150)) {
        let fields: Vec<_> = row.split(' ').collect();
        assert_eq!(fields.len(), 8, "{row}");
        assert_eq!(fields[0], seed.to_string());
        assert_eq!(&fields[1..4], &["true"; 3], "{row}");
        assert!(
            fields[4].parse::<u64>().unwrap() <= fields[5].parse().unwrap(),
            "{row}"
        );
        assert!(fields[6].parse::<u64>().unwrap() > 0);
        let counts = numbers(fields[7]);
        assert_eq!(counts.len(), 43);
        assert_eq!(counts.iter().sum::<u64>(), 150);
        assert_eq!(counts[26..39].iter().any(|&n| n > 0), channels);
    }
}

#[test]
fn account_world_reaches_sync_from_existing_and_fresh_stores() {
    session("account", &[11, 2], false);
}

#[test]
fn channels_world_exercises_channel_transitions_and_quiesces() {
    session("channels", &[1, 8], true);
}

#[test]
fn priority_world_checks_timer_ownership_while_holding_work() {
    for ((seed, kept), row) in
        [(4, true), (11, false)]
            .into_iter()
            .zip(summaries("priority", &[4, 11], 200))
    {
        let fields: Vec<_> = row.split(' ').collect();
        assert_eq!(fields.len(), 7);
        assert_eq!(fields[0], seed.to_string());
        assert_eq!(&fields[1..5], &["true"; 4], "{row}");
        assert!(fields[5].parse::<u64>().unwrap() > 0);
        assert_eq!(fields[6].parse::<u64>().unwrap() > 0, kept);
    }
}

fn one(mode: &str, seeds: &[u64], steps: u64) {
    for (seed, row) in seeds.iter().zip(summaries(mode, seeds, steps)) {
        let fields: Vec<_> = row.split(' ').collect();
        assert_eq!(fields.len(), 20, "{row}");
        assert_eq!(fields[0], seed.to_string());
        assert_eq!(&fields[1..14], &["true"; 13], "{row}");
        for (i, len) in [(14, 22), (16, 13), (17, 7), (18, 4), (19, 4)] {
            assert_eq!(numbers(fields[i]), vec![0; len], "{row}");
        }
        let writes = numbers(fields[15]);
        assert_eq!(writes.len(), 7);
        assert!(writes[..5].iter().any(|&n| n > 0));
        assert_eq!(writes[5] > 0, mode == "oneOvertake");
        assert_eq!(writes[6] > 0, mode == "oneFresh");
    }
}

#[test]
fn one_world_preserves_invariants_across_the_integrated_write_path() {
    one("one", &[46, 54], 300);
}

#[test]
fn one_world_fresh_login_reaches_the_first_launch_write() {
    one("oneFresh", &[1, 2], 300);
}

#[test]
fn one_world_extension_can_overtake_an_in_flight_account_reset() {
    one("oneOvertake", &[3, 83], 300);
}

#[test]
fn one_world_can_quiesce_live_history_and_the_attached_domains() {
    one("oneHistory", &[1], 600);
}

fn replay(mode: &str, steps: &[(&str, String)]) {
    let input = std::iter::once(mode)
        .chain(steps.iter().map(|(action, _)| *action))
        .collect::<Vec<_>>()
        .join(";");
    let output = common::run("World", &[&input]);
    let rows: Vec<_> = output[0].split(';').collect();
    assert_eq!(rows.len(), steps.len());
    for (i, ((action, expected), actual)) in steps.iter().zip(rows).enumerate() {
        assert_eq!(actual, expected, "{mode} step {i} {action}");
    }
}

#[test]
fn failure_replays_the_same_poll_and_only_a_live_timer_can_retry() {
    for (mode, state, request, basis) in [
        ("fresh", "-/1/false", "page", "50/32"),
        ("existing", "1/1/true", "diff", "1"),
    ] {
        let mut steps = vec![
            ("launch", format!("true:{state}:read0:::0:0:0:0")),
            ("perform/0", format!("true:{state}::::1:0:0:0")),
            (
                "deliver/0",
                format!("true:{state}:{request}1@{basis}:::0:0:0:0"),
            ),
        ];
        for attempt in 1..=26 {
            let timer = attempt * 2;
            let send = timer - 1;
            let retry = timer + 1;
            let delay = (200 * attempt).min(5000);
            steps.extend([
                ("perform/0", format!("true:{state}::{send}::0:0:0:0")),
                ("fail/0", format!("true:{state}::::1:0:0:0")),
                ("answer/0", format!("false:{state}::::1:0:0:0")),
                (
                    "deliver/0",
                    format!("true:{state}:timer{timer}@{delay}:::0:0:0:0"),
                ),
                ("perform/0", format!("true:{state}:::{timer}:0:0:0:0")),
                ("fire/0", format!("true:{state}::::1:0:0:0")),
                ("fire/0", format!("false:{state}::::1:0:0:0")),
                (
                    "deliver/0",
                    format!("true:{state}:{request}{retry}@{basis}:::0:0:0:0"),
                ),
            ]);
        }
        steps.extend([
            (
                "kill",
                format!("true:{}::::0:0:0:0", state.replace("true", "false")),
            ),
            (
                "perform/0",
                format!("false:{}::::0:0:0:0", state.replace("true", "false")),
            ),
            ("launch", format!("true:{state}:read0:::0:0:0:0")),
        ]);
        replay(mode, &steps);
    }
}

#[test]
fn first_launch_installs_the_answer_snapshot_even_if_the_page_arrives_later() {
    for count in 1..=3 {
        let mut steps: Vec<_> = (2..=count + 1)
            .map(|pts| ("receive/201", format!("true:-/{pts}/false::::0:0:0:0")))
            .collect();
        let snapshot = count + 1;
        let later = snapshot + 1;
        steps.extend([
            ("launch", format!("true:-/{snapshot}/false:read0:::0:0:0:0")),
            ("perform/0", format!("true:-/{snapshot}/false::::1:0:0:0")),
            (
                "deliver/0",
                format!("true:-/{snapshot}/false:page1@50/32:::0:0:0:0"),
            ),
            ("perform/0", format!("true:-/{snapshot}/false::1::0:0:0:0")),
            ("answer/0", format!("true:-/{snapshot}/false::::0:1:0:0")),
            ("receive/202", format!("true:-/{later}/false::::0:1:0:0")),
            ("pages/0", format!("true:-/{later}/false::::1:0:1:0")),
            (
                "deliver/0",
                format!("true:-/{later}/false:install2@1/{snapshot}:::0:0:1:0"),
            ),
            ("perform/0", format!("true:-/{later}/false::::0:0:0:1")),
            (
                "install/0",
                format!("true:{snapshot}/{later}/true::::1:0:0:0"),
            ),
            (
                "install/0",
                format!("false:{snapshot}/{later}/true::::1:0:0:0"),
            ),
        ]);
        replay("fresh", &steps);
    }
}

#[test]
fn priority_cap_is_single_use_and_kill_discards_pending_poll_input() {
    replay(
        "priority",
        &[
            ("launch", "true:1/1/true:read0:::0:0:0:0:false:".into()),
            ("perform/0", "true:1/1/true::::1:0:0:0:true:0".into()),
            ("cap/1", "false:1/1/true::::1:0:0:0:true:0".into()),
            ("cap/0", "true:1/1/true::::1:0:0:0:false:".into()),
            ("cap/0", "false:1/1/true::::1:0:0:0:false:".into()),
            ("kill", "true:1/1/false::::0:0:0:0:false:".into()),
        ],
    );
}

#[test]
fn integrated_launch_cap_uses_connected_time_and_releases_only_on_run() {
    for (mode, store, started) in [("one", "1", true), ("oneFresh", "-", false)] {
        let pending = format!("true:{store}/1/{started}:read0:::0:0:0:0");
        let held = format!("{pending}:true:{started}:true:false:0");
        replay(
            mode,
            &[
                ("launch", held.clone()),
                ("tick/30000/30000/9999", held),
                (
                    "tick/30001/30001/10000",
                    format!("{pending}:true:{started}:true:true:"),
                ),
                ("run", format!("{pending}:false:{started}:false:false:")),
                (
                    "kill",
                    format!("true:{store}/1/false::::0:0:0:0:false:false:false:false:"),
                ),
            ],
        );
    }
}
