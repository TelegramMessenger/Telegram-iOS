mod common;

type Step<'a> = (&'a str, &'a str);

fn check(limit: u32, cases: &[(&str, &[Step<'_>])]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|(_, steps)| {
            let actions: Vec<_> = steps.iter().map(|(action, _)| *action).collect();
            format!("main|{limit}|{}", actions.join(";"))
        })
        .collect();
    let arguments: Vec<_> = inputs.iter().map(String::as_str).collect();
    for ((case, steps), line) in cases.iter().zip(common::run("ChannelCalls", &arguments)) {
        let observations: Vec<_> = line.split(';').collect();
        assert_eq!(observations.len(), steps.len(), "{case}: {line}");
        for ((action, expected), observed) in steps.iter().zip(observations) {
            assert_eq!(observed, *expected, "{case}: {action}");
        }
    }
}

#[test]
fn a_view_timer_token_cannot_acknowledge_reads_replies_or_writes() {
    check(
        20,
        &[(
            "callback token collision with an active view timer",
            &[
                ("watch~7", "timer:0:1000"),
                ("await~0", "7"),
                ("read~0~99.9", "-"),
                ("answer~0~dialog/7~unavailable", "-"),
                ("done~0", "-"),
                ("peek~7~stored,running,timer,next", "-/-/0/1"),
                ("open~7", "read:1:7"),
                ("read~0~99.9", "-"),
                ("answer~1~dialog/7~unavailable", "-"),
                ("done~1", "-"),
                ("peek~7~stored,running,timer,next", "-/read/1/false/0/2"),
                ("read~1~40.7", "send:2:difference/7/40/20"),
                ("answer~0~difference/7/40/20~unavailable", "-"),
                ("read~2~99.9", "-"),
                ("answer~2~difference/7/40/19~unavailable", "-"),
                (
                    "peek~7~stored,running,timer,excluded",
                    "40.7/request/2/difference/7/40/20/40.7/0/0/false",
                ),
                (
                    "answer~2~difference/7/40/20~difference~42~true~5~7/100/1000/-/70~42/2/other/71~72",
                    "commit:3:difference:7:40.7>42.7:hole=-:src=72:msg=c7/100/1000/-/70:upd=42/2/other/71",
                ),
                ("done~0", "-"),
                ("timer~3", "-"),
                (
                    "peek~7~stored,running,timer,viewWant,next",
                    "40.7/commit/3/42.7/difference/false/0/false/4",
                ),
                ("timer~0", "-"),
                ("await~0", "-"),
                (
                    "peek~7~stored,running,timer,viewWant,next",
                    "40.7/commit/3/42.7/difference/false/-/true/4",
                ),
                ("done~3", "read:4:7"),
                ("peek~7~stored,running,viewOnly,timeout", "42.7/read/4/false/true/5"),
                ("read~4~44.8", "send:5:difference/7/44/20"),
            ],
        )],
    );
}

#[test]
fn a_retry_ignores_the_view_timer_and_keeps_its_original_write_guard() {
    check(
        12,
        &[(
            "a mismatched reply kind retries the active difference",
            &[
                ("watch~9", "timer:0:1000"),
                ("open~9", "read:1:9"),
                ("read~1~60.10", "send:2:difference/9/60/12"),
                ("answer~2~difference/9/60/12~dialog~68~-~-~700", "timer:3:200"),
                ("timer~0", "-"),
                ("await~0", "9"),
                ("read~3~99.1", "-"),
                ("answer~3~difference/9/60/12~unavailable", "-"),
                ("done~3", "-"),
                ("store~9~60.10", "-"),
                ("peek~9~stored,wantPoll", "60.10/false"),
                ("store~9~60.11", "-"),
                ("peek~9~stored,wantPoll,running", "60.11/true/retry/3/difference/9/60/12/60.10/1"),
                ("timer~3", "send:4:difference/9/60/12"),
                (
                    "answer~4~difference/9/60/12~tooLong~65~104~8~9/104/2000/2001/521~701",
                    "commit:5:tooLong:9:60.10>65.65:hole=104:src=701:msg=c9/104/2000/2001/521:upd=-",
                ),
                ("peek~9~stored,running,timeout", "60.11/commit/5/65.65/tooLong/8"),
                ("reject~5~63.13", "read:6:9"),
                ("peek~9~stored,running,viewOnly,timer", "63.13/read/6/false/false/0"),
                ("read~6~64.14", "send:7:difference/9/64/12"),
            ],
        )],
    );
}

#[test]
fn a_view_only_failure_retries_while_watched_and_yields_to_explicit_resync_when_unwatched() {
    check(
        16,
        &[
            (
                "the remaining watcher keeps the retry alive",
                &[
                    ("watch~11", "timer:0:1000"),
                    ("timer~0", "read:1:11"),
                    ("read~1~90.13", "send:2:difference/11/90/16"),
                    (
                        "answer~2~difference/11/90/16~definite~401~REFUSED",
                        "timer:3:200",
                    ),
                    (
                        "peek~11~watchers,viewOnly,running",
                        "1/true/retry/3/difference/11/90/16/90.13/1",
                    ),
                    ("timer~3", "send:4:difference/11/90/16"),
                    (
                        "peek~11~watchers,viewOnly,running",
                        "1/true/request/4/difference/11/90/16/90.13/1",
                    ),
                    ("unwatch~11", "-"),
                    ("answer~4~difference/11/90/16~transient", "-"),
                    (
                        "peek~11~stored,watchers,viewOnly,running,timer,next",
                        "90.13/0/false/-/-/5",
                    ),
                ],
            ),
            (
                "a store change survives the last watcher leaving before the reply",
                &[
                    ("watch~11", "timer:0:1000"),
                    ("timer~0", "read:1:11"),
                    ("read~1~90.13", "send:2:difference/11/90/16"),
                    ("unwatch~11", "-"),
                    ("store~11~94.14", "-"),
                    (
                        "peek~11~stored,wantPoll,viewOnly,running",
                        "94.14/true/true/request/2/difference/11/90/16/90.13/0",
                    ),
                    ("answer~2~difference/11/90/16~transient", "read:3:11"),
                    (
                        "peek~11~stored,wantPoll,viewOnly,running",
                        "94.14/false/false/read/3/false",
                    ),
                    ("read~3~95.15", "send:4:difference/11/95/16"),
                ],
            ),
        ],
    );
}

#[test]
fn a_rejected_push_rebases_held_updates_before_resyncing_from_a_fresh_read() {
    check(
        37,
        &[(
            "reject the old guard while two more pushes are held",
            &[
                (
                    "push~7~50.4~true~501~51/1/other/701",
                    "commit:0:push:7:50.4>51.4:hole=-:src=501:msg=-:upd=51/1/other/701",
                ),
                ("push~7~99.9~true~502~54/1/other/702+56/1/web/703", "-"),
                ("push~7~-~true~503~59/1/other/704+-/-/other/705", "-"),
                (
                    "peek~7~stored,running,held,sources",
                    "50.4/commit/0/51.4/push/false/54/1/other/702+56/1/web/703+59/1/other/704+-/-/other/705/502+503",
                ),
                (
                    "reject~0~55.6",
                    "commit:1:push:7:55.6>56.6:hole=-:src=502+503:msg=-:upd=-/-/other/705+56/1/web/703",
                ),
                ("done~0", "-"),
                ("peek~7~stored,running,held,sources,wantPoll", "55.6/commit/1/56.6/push/true/-/-/true"),
                ("done~1", "read:2:7"),
                ("peek~7~stored,running,wantPoll", "56.6/read/2/false/false"),
                ("read~2~60.8", "send:3:difference/7/60/37"),
                ("peek~7~stored,running", "60.8/request/3/difference/7/60/37/60.8/0"),
            ],
        )],
    );
}

#[test]
fn a_pending_hole_write_finishes_before_the_queued_reset_and_follow_up_poll() {
    check(
        18,
        &[(
            "reset settlement waits for both channels and then hands off the queued poll",
            &[
                ("open~17", "read:0:17"),
                ("read~0~30.2", "send:1:difference/17/30/18"),
                (
                    "answer~1~difference/17/30/18~tooLong~39~-~6~-~601",
                    "commit:2:tooLong:17:30.2>39.39:hole=*:src=601:msg=-:upd=-",
                ),
                ("reset~17+18+17~account", "read:3:18"),
                (
                    "peek~17~running,wantReset,asked,pending",
                    "commit/2/39.39/tooLong/true/17+18/true",
                ),
                ("store~17~39.39", "-"),
                ("read~3~-", "send:4:dialog/18"),
                ("answer~4~dialog/18~dialog~-~-~-~602", "-"),
                ("peek~18~running,excluded,asked,pending", "-/true/17/true"),
                ("done~2", "read:5:17"),
                (
                    "peek~17~stored,wantPoll,running,asked",
                    "39.39/true/read/5/true/17",
                ),
                ("read~5~39.39", "send:6:dialog/17"),
                (
                    "answer~6~dialog/17~dialog~40~205~17/205/2000/-/521~603",
                    "commit:7:reset:17:39.39>40.40:hole=205:src=603:msg=c17/205/2000/-/521:upd=-",
                ),
                (
                    "peek~17~stored,running,asked,pending",
                    "39.39/commit/7/40.40/reset/17/true",
                ),
                ("done~7", "settled:-|read:8:17"),
                (
                    "peek~17~stored,running,asked,pending",
                    "40.40/read/8/false/-/false",
                ),
                ("read~8~42.41", "send:9:difference/17/42/18"),
            ],
        )],
    );
}
