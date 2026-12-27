mod common;

#[derive(Clone, Copy)]
struct Policy {
    order: &'static str,
    retry: &'static str,
    cancel: &'static str,
    definite: &'static str,
    limit: u32,
    lease: &'static str,
    delay: u32,
    cooldown: &'static str,
    per_key: bool,
    keep: bool,
    persist: bool,
    merge: &'static str,
    slots: &'static str,
    waits: &'static str,
    batch: &'static str,
    idle: &'static str,
}

const BASE: Policy = Policy {
    order: "old",
    retry: "back",
    cancel: "0",
    definite: "reject",
    limit: 1,
    lease: "-",
    delay: 0,
    cooldown: "-",
    per_key: true,
    keep: false,
    persist: false,
    merge: "latest",
    slots: "-",
    waits: "-",
    batch: "-",
    idle: "-",
};

impl Policy {
    fn header(self) -> String {
        format!(
            "{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}",
            self.order,
            self.retry,
            self.cancel,
            self.definite,
            self.limit,
            self.lease,
            self.delay,
            self.cooldown,
            self.per_key as u8,
            self.keep as u8,
            self.persist as u8,
            self.merge,
            self.slots,
            self.waits,
            self.batch,
            self.idle
        )
    }
}

type Step<'a> = (&'a str, &'a str);
fn check(cases: &[(Policy, &[Step<'_>])]) {
    let scripts: Vec<_> = cases
        .iter()
        .map(|(policy, steps)| {
            let actions = steps.iter().map(|x| x.0).collect::<Vec<_>>().join(";");
            format!("{};{actions}", policy.header())
        })
        .collect();
    let inputs: Vec<_> = scripts.iter().map(String::as_str).collect();
    let results = common::run("SchedulerCalls", &inputs);
    for ((script, (_, steps)), result) in scripts.iter().zip(cases).zip(results) {
        let rows: Vec<_> = result.split(';').collect();
        assert_eq!(steps.len(), rows.len(), "{script}");
        for (i, ((cmd, want), row)) in steps.iter().zip(rows).enumerate() {
            assert_eq!(row, *want, "step {i} ({cmd}) in {script}");
        }
    }
}

#[test]
fn a_lease_expires_once_and_the_expired_job_keeps_its_key_and_foreground_until_commit() {
    check(&[(
        Policy {
            lease: "75",
            idle: "9",
            ..BASE
        },
        &[
            ("want:1:10", "send:0:1=10[]+timer:0:75"),
            ("want:9:90", ""),
            ("want:1:12", ""),
            ("want:2:20", ""),
            ("fire:0", "send:1:2=20[]+timer:1:75"),
            ("fire:0", ""),
            ("fire:1", ""),
            ("capacity/0", "0:true:2"),
            ("status/9/90", "true:false:false:0:false"),
            ("status/1/12", "true:true:false:0:false"),
            ("reply:0:0:commit", "advance:0:2:1"),
            ("reply:0:0:done", ""),
            ("fire:2", ""),
            ("jobs", "2:c:0:true[1=10],1:0:0:true[2=20]"),
            ("unwant:1", ""),
            ("reply:1:0:done", "done:2=20"),
            ("next", "-"),
            ("reply:2:c:done", "done:1=10+send:3:9=90[]+timer:3:75"),
            ("capacity/0", "1:false:4"),
        ],
    )]);
}

#[test]
fn partial_start_obeys_fuel_and_newest_replacement_moves_a_key_before_capacity_is_released() {
    check(&[(
        Policy {
            order: "new",
            limit: 2,
            ..BASE
        },
        &[
            ("apply/want:1:50", ""),
            ("apply/want:2:60", ""),
            ("apply/want:3:70", ""),
            ("apply/want:1:5", ""),
            ("queue", "2=60,3=70,1=5"),
            ("next", "1=5"),
            ("start/0", ""),
            ("capacity/0", "0:true:0"),
            ("start/1", "send:0:1=5[]"),
            ("next", "3=70"),
            ("apply/want:2:2", ""),
            ("start/8", "send:1:2=2[]"),
            ("capacity/0", "2:true:2"),
            ("next", "-"),
            ("apply/reply:0:0:done", "done:1=5"),
            ("next", "3=70"),
            ("atomic/withdraw:3,want:4:90,want:4:6", "send:2:4=6[]"),
            ("jobs", "1:0:0:false[2=2],2:0:0:false[4=6]"),
        ],
    )]);
}

#[test]
fn a_replacement_already_queued_wins_over_the_failed_batch_member_in_its_original_position() {
    let front = Policy {
        batch: "1,2,3",
        retry: "front",
        definite: "retry",
        ..BASE
    };
    let start = [
        (
            "atomic/want:1:10,want:2:20,want:3:30,want:4:40",
            "send:0:1=10[2=20,3=30]",
        ),
        ("hold:1", ""),
        ("want:2:5", ""),
        ("want:5:50", ""),
        ("reply:0:0:reject", "timer:1:200"),
        ("waits", "1:1:1:false,2:1:1:false,3:1:1:false"),
        ("fire:1", ""),
        ("fire:1", ""),
    ];
    let first = [
        start.as_slice(),
        &[
            ("queue", "3=30,1=10,4=40,2=5,5=50"),
            ("hold:0", "send:2:3=30[1=10,2=5]"),
            ("jobs", "2:0:1:false[3=30,1=10,2=5]"),
            ("reply:2:0:fail", "timer:3:400+send:4:4=40[]"),
            ("queue", "2=5,1=10,3=30,5=50"),
            ("waits", "3:3:2:false,1:3:2:false,2:3:2:false"),
        ],
    ]
    .concat();
    let last = [
        start.as_slice(),
        &[
            ("queue", "4=40,2=5,5=50,1=10,3=30"),
            ("hold:0", "send:2:4=40[]"),
            ("reply:2:0:done", "done:4=40+send:3:2=5[1=10,3=30]"),
            ("reply:3:0:fail", "timer:4:400+send:5:5=50[]"),
            ("queue", "2=5,1=10,3=30"),
        ],
    ]
    .concat();
    check(&[
        (front, &first),
        (
            Policy {
                retry: "back",
                ..front
            },
            &last,
        ),
        (
            Policy {
                retry: "shown",
                ..front
            },
            &last,
        ),
    ]);
}

#[test]
fn stage_rotation_invalidates_the_original_lease_and_supersession_cancels_only_the_current_request()
{
    check(&[(
        Policy {
            lease: "80",
            cancel: "replace",
            slots: "1,2",
            ..BASE
        },
        &[
            ("want:1:40", "send:0:1=40[]+timer:0:80"),
            ("reply:0:0:next:7", "advance:0:1:1"),
            ("want:3:30", ""),
            ("fire:0", ""),
            ("capacity/0", "1:true:2"),
            ("reply:1:0:fail", ""),
            ("reply:1:c:done", ""),
            ("reply:0:7:done", ""),
            ("want:2:9", "cancel:1+send:2:3=30[]+timer:2:80"),
            ("queue", "2=9"),
            ("fire:1", ""),
            ("reply:1:7:done", ""),
            ("fire:2", "send:3:2=9[]+timer:3:80"),
            ("reply:3:0:commit", "advance:3:4:2"),
            ("fire:3", ""),
            ("drop:1", ""),
            ("want:1:2", ""),
            ("jobs", "2:0:0:true[3=30],4:c:0:false[2=9]"),
            ("queue", "1=2"),
            ("reply:4:c:done", "done:2=9+send:5:1=2[]+timer:5:80"),
            ("reply:4:c:fail", ""),
            ("drop:2", "cancel:5"),
            ("capacity/0", "0:true:6"),
        ],
    )]);
}

#[test]
fn cancellation_protects_the_first_committing_job_even_when_another_request_shares_its_key() {
    check(&[(
        Policy {
            limit: 3,
            per_key: false,
            ..BASE
        },
        &[
            ("want:7:1", "send:0:7=1[]"),
            ("reply:0:0:commit", "advance:0:1:7"),
            ("want:7:2", "send:2:7=2[]"),
            ("want:7:3", "send:3:7=3[]"),
            ("want:7:4", ""),
            ("drop:7", ""),
            ("queue", "7=4"),
            ("unwant:7", ""),
            ("queue", ""),
            ("jobs", "1:c:0:false[7=1],2:0:0:false[7=2],3:0:0:false[7=3]"),
            ("reply:1:c:done", "done:7=1"),
            ("drop:7", "cancel:2"),
            ("unwant:7", "cancel:3"),
            ("reply:3:0:fail", ""),
            ("capacity/0", "0:false:4"),
        ],
    )]);
}

#[test]
fn aliased_cooldown_replaces_the_pre_send_delay_and_stale_timer_cannot_release_a_new_delay() {
    check(&[(
        Policy {
            delay: 15,
            cooldown: "55",
            waits: "1,2",
            slots: "1,2",
            ..BASE
        },
        &[
            ("want:1:5", "timer:0:15"),
            ("fire:0", "send:1:1=5[]"),
            ("want:2:8", "timer:2:15"),
            ("reply:1:0:reject", "reject:1=5+timer:3:55"),
            ("drop:2", ""),
            ("waits", "1:3:0:true"),
            ("withdraw:2", ""),
            ("clear:2", ""),
            ("want:2:7", "timer:4:15"),
            ("fire:2", ""),
            ("fire:3", ""),
            ("clear:1", ""),
            ("status/2/7", "true:false:true:0:false"),
            ("waits", "2:4:0:false"),
            ("fire:4", "send:5:2=7[]"),
            ("reply:5:0:done", "done:2=7+timer:6:55"),
            ("want:1:4", ""),
            ("fire:6", "send:7:1=4[]"),
            ("waits", ""),
        ],
    )]);
}

#[test]
fn again_can_reset_or_preserve_failure_history_without_overwriting_a_newer_queued_value() {
    let start = [
        ("want:8:30", "send:0:8=30[]"),
        ("reply:0:0:fail", "timer:1:200"),
        ("fire:1", "send:2:8=30[]"),
        ("reply:2:0:next:5", "advance:2:3:8"),
        ("want:8:4", ""),
        ("want:9:20", ""),
    ];
    let keep = [
        start.as_slice(),
        &[
            ("reply:3:5:again:72:1", "send:4:8=4[]"),
            ("jobs", "4:0:1:false[8=4]"),
            ("reply:4:0:fail", "timer:5:400+send:6:9=20[]"),
        ],
    ]
    .concat();
    let reset = [
        start.as_slice(),
        &[
            ("reply:3:5:again:72:0", "send:4:8=4[]"),
            ("jobs", "4:0:0:false[8=4]"),
            ("reply:4:0:fail", "timer:5:200+send:6:9=20[]"),
        ],
    ]
    .concat();
    check(&[(BASE, &keep), (BASE, &reset)]);
}

#[test]
fn retained_failure_is_reused_if_interest_returns_before_expiry_but_forgotten_after_expiry() {
    let policy = Policy {
        keep: true,
        retry: "keep",
        cancel: "never",
        definite: "retry",
        ..BASE
    };
    let start = [
        ("want:5:30", "send:0:5=30[]"),
        ("unwant:5", ""),
        ("jobs", "0:0:0:false[5=30]"),
        ("reply:0:0:reject", "timer:1:200"),
        ("queue", ""),
        ("waits", "5:1:1:false"),
    ];
    let before = [
        start.as_slice(),
        &[
            ("want:5:7", ""),
            ("fire:1", "send:2:5=7[]"),
            ("jobs", "2:0:1:false[5=7]"),
            ("reply:2:0:fail", "timer:3:400"),
            ("withdraw:5", ""),
            ("fire:3", ""),
            ("waits", ""),
        ],
    ]
    .concat();
    let after = [
        start.as_slice(),
        &[
            ("fire:1", ""),
            ("waits", ""),
            ("want:5:7", "send:2:5=7[]"),
            ("jobs", "2:0:0:false[5=7]"),
            ("reply:2:0:fail", "timer:3:200"),
        ],
    ]
    .concat();
    check(&[(policy, &before), (policy, &after)]);
}

#[test]
fn preemption_excludes_wait_aliases_and_reranks_existing_candidates_before_dispatch() {
    let policy = Policy {
        slots: "1,2,3,4",
        waits: "1,2",
        order: "rank",
        cancel: "preempt",
        merge: "max",
        ..BASE
    };
    check(&[(
        policy,
        &[
            ("want:1:90", "send:0:1=90[]"),
            ("want:2:10", ""),
            ("want:3:90", ""),
            ("queue", "2=10,3=90"),
            ("apply/want:4:20", "cancel:0"),
            ("next", "2=10"),
            ("apply/want:3:100", ""),
            ("queue", "2=10,3=100,4=20"),
            ("start/2", "send:1:2=10[]"),
            ("reply:0:0:commit", ""),
            ("reply:1:0:commit", "advance:1:2:2"),
            ("want:1:1", ""),
            ("drop:4", ""),
            ("unwant:2", ""),
            ("jobs", "2:c:0:false[2=10]"),
            ("reply:2:c:done", "done:2=10+send:3:1=1[]"),
            ("queue", "3=100,4=20"),
        ],
    )]);
}

#[test]
fn a_domain_timer_and_a_definite_pause_have_independent_lifetimes_under_persistent_interest() {
    let policy = Policy {
        retry: "keep",
        persist: true,
        definite: "65",
        cooldown: "30",
        ..BASE
    };
    check(&[(
        policy,
        &[
            ("want:8:5", "send:0:8=5[]"),
            ("timer:8:65", "timer:1:65"),
            ("reply:0:0:reject", "reject:8=5+timer:2:65"),
            ("waits", "8:2:0:false"),
            ("clear:8", ""),
            ("fire:1", "fired:1:8"),
            ("fire:1", ""),
            ("want:8:9", ""),
            ("drop:8", "send:3:8=9[]"),
            ("fire:2", ""),
            ("reply:3:0:done", "done:8=9+timer:4:30"),
            ("drop:8", ""),
            ("waits", "8:4:0:true"),
            ("fire:4", "send:5:8=9[]"),
            ("withdraw:8", ""),
            ("reply:5:0:done", "done:8=9+timer:6:30"),
            ("fire:6", ""),
            ("capacity/0", "0:false:7"),
        ],
    )]);
}
