mod common;

#[derive(Clone, Copy)]
struct Policy {
    class: &'static str,
    group: u32,
    limit: u32,
    per_key: bool,
    order: &'static str,
    requeue: &'static str,
    cancel: &'static str,
    idle_only: bool,
    cooldown: &'static str,
}

const BASE: Policy = Policy {
    class: "refs",
    group: 0,
    limit: 1,
    per_key: true,
    order: "old",
    requeue: "back",
    cancel: "0",
    idle_only: false,
    cooldown: "-",
};

impl Policy {
    fn encode(self) -> String {
        format!(
            "{}/{}/{}/{}/{}/{}/{}/{}/{}",
            self.class,
            self.group,
            self.limit,
            u8::from(self.per_key),
            self.order,
            self.requeue,
            self.cancel,
            u8::from(self.idle_only),
            self.cooldown
        )
    }
}

struct Spec<'a> {
    keep: bool,
    persist: bool,
    merge: &'static str,
    base: Policy,
    overrides: &'a [(u32, Policy)],
    slots: &'static str,
    waits: &'static str,
    batch: &'static str,
}

const SPEC: Spec<'static> = Spec {
    keep: false,
    persist: false,
    merge: "latest",
    base: BASE,
    overrides: &[],
    slots: "-",
    waits: "-",
    batch: "-",
};

impl Spec<'_> {
    fn encode(&self) -> String {
        let overrides = if self.overrides.is_empty() {
            "-".to_owned()
        } else {
            self.overrides
                .iter()
                .map(|(key, policy)| format!("{key}={}", policy.encode()))
                .collect::<Vec<_>>()
                .join(",")
        };
        format!(
            "{}/{}/{};{};{};{};{};{}",
            u8::from(self.keep),
            u8::from(self.persist),
            self.merge,
            self.base.encode(),
            overrides,
            self.slots,
            self.waits,
            self.batch
        )
    }
}

type Observation<'a> = (&'a str, &'a str);

fn check(cases: &[(Spec<'_>, &[Observation<'_>])]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|(spec, steps)| {
            let commands = steps.iter().map(|(cmd, _)| *cmd).collect::<Vec<_>>();
            format!("{};{}", spec.encode(), commands.join(";"))
        })
        .collect();
    let arguments = inputs.iter().map(String::as_str).collect::<Vec<_>>();
    let actual = common::run("SchedBoundaryCalls", &arguments);
    for ((spec, expected), observed) in cases.iter().zip(actual) {
        let rows = observed.split(';').collect::<Vec<_>>();
        assert_eq!(rows.len(), expected.len(), "{}", spec.encode());
        for (i, ((cmd, expected), observed)) in expected.iter().zip(rows).enumerate() {
            assert_eq!(observed, *expected, "action {i} ({cmd}), {}", spec.encode());
        }
    }
}

#[test]
fn retained_and_persistent_wants_keep_the_key_busy_despite_open_capacity() {
    let policy = Policy {
        limit: 2,
        per_key: false,
        ..BASE
    };
    check(&[
        (
            Spec {
                base: policy,
                ..SPEC
            },
            &[
                ("want:1:10", "send:0:1=10[]"),
                ("status/1/20", "false:true:false:0:true"),
                ("want:1:20", "send:1:1=20[]"),
                ("capacity/0", "2:true:2"),
                ("jobs", "0:0:0:false[1=10],1:0:0:false[1=20]"),
                ("reply:0:0:done", "done:1=10"),
                ("status/1/20", "false:true:false:0:true"),
                ("reply:1:0:done", "done:1=20"),
                ("capacity/0", "0:false:2"),
            ],
        ),
        (
            Spec {
                base: policy,
                keep: true,
                ..SPEC
            },
            &[
                ("want:1:10", "send:0:1=10[]"),
                ("want:1:20", ""),
                ("status/1/20", "true:true:false:0:false"),
                ("queue", "1=20"),
                ("want:2:30", "send:1:2=30[]"),
                ("reply:0:0:done", "done:1=10"),
                ("queue", "2=30"),
                ("reply:1:0:done", "done:2=30"),
                ("queue", ""),
                ("capacity/0", "0:false:2"),
            ],
        ),
        (
            Spec {
                base: policy,
                persist: true,
                ..SPEC
            },
            &[
                ("want:1:10", "send:0:1=10[]"),
                ("want:1:20", ""),
                ("status/1/20", "true:true:false:0:false"),
                ("want:2:30", "send:1:2=30[]"),
                ("reply:0:0:done", "done:1=10+send:2:1=20[]"),
                ("queue", "1=20,2=30"),
                ("withdraw:1", ""),
                ("reply:2:0:done", "done:1=20"),
                ("status/2/30", "true:true:false:0:false"),
                ("withdraw:2", ""),
                ("reply:1:0:done", "done:2=30"),
                ("capacity/0", "0:false:3"),
            ],
        ),
    ]);
}

#[test]
fn supersession_skips_an_unrelated_job_and_protects_a_later_commit() {
    let policy = Policy { limit: 3, ..BASE };
    check(&[(
        Spec {
            base: policy,
            merge: "max",
            slots: "11:12",
            overrides: &[(
                12,
                Policy {
                    cancel: "replace",
                    ..policy
                },
            )],
            ..SPEC
        },
        &[
            ("want:1:20", "send:0:1=20[]"),
            ("want:11:70", "send:1:11=70[]"),
            ("want:12:25", "cancel:1+send:2:12=70[]"),
            ("reply:1:0:done", ""),
            ("jobs", "0:0:0:false[1=20],2:0:0:false[12=70]"),
            ("reply:2:0:commit", "advance:2:3:12"),
            ("want:12:40", ""),
            ("queue", "12=40"),
            ("jobs", "0:0:0:false[1=20],3:c:0:false[12=70]"),
            ("reply:3:c:done", "done:12=70+send:4:12=40[]"),
            ("reply:0:0:done", "done:1=20"),
            ("reply:4:0:done", "done:12=40"),
            ("capacity/0", "0:false:5"),
        ],
    )]);
}

#[test]
fn preemption_requires_a_strictly_better_rank_in_a_different_waiting_slot() {
    check(&[(
        Spec {
            base: Policy {
                order: "rank",
                cancel: "preempt",
                ..BASE
            },
            slots: "10:11,11:10,10:13",
            waits: "10:13",
            ..SPEC
        },
        &[
            ("want:10:50", "send:0:10=50[]"),
            ("want:10:10", ""),
            ("want:11:50", ""),
            ("want:13:2", ""),
            ("status/13/2", "true:true:false:0:false"),
            ("withdraw:13", ""),
            ("want:12:1", ""),
            ("jobs", "0:0:0:false[10=50]"),
            ("queue", "10=10,11=50,12=1"),
            ("want:11:9", "cancel:0+send:1:12=1[]"),
            ("queue", "10=10,11=9"),
            ("reply:0:0:done", ""),
            ("reply:1:0:done", "done:12=1+send:2:11=9[]"),
            ("reply:2:0:commit", "advance:2:3:11"),
            ("want:10:0", ""),
            ("drop:10", ""),
            ("jobs", "3:c:0:false[11=9]"),
            ("reply:3:c:done", "done:11=9+send:4:10=0[]"),
            ("queue", ""),
        ],
    )]);
}

#[test]
fn batch_members_gate_idle_visibility_in_their_own_group_without_using_its_capacity() {
    let idle = Policy {
        class: "background",
        idle_only: true,
        ..BASE
    };
    let group_one = Policy {
        class: "visible",
        group: 1,
        ..BASE
    };
    check(&[(
        Spec {
            overrides: &[
                (1, idle),
                (2, group_one),
                (3, Policy { group: 1, ..idle }),
                (4, Policy { group: 2, ..idle }),
                (5, group_one),
            ],
            batch: "1:2",
            ..SPEC
        },
        &[
            ("atomic/want:1:10,want:2:20", "send:0:1=10[2=20]"),
            ("capacity/0", "1:false:1"),
            ("capacity/1", "0:true:1"),
            ("status/2/20", "false:true:false:0:false"),
            ("want:3:30", ""),
            ("want:4:40", "send:1:4=40[]"),
            ("capacity/2", "1:false:2"),
            ("hold:visible:1", ""),
            ("want:5:50", ""),
            ("reply:0:0:done", "done:1=10"),
            ("capacity/1", "0:true:2"),
            ("status/3/30", "true:false:false:0:false"),
            ("queue", "3=30,5=50"),
            ("apply/withdraw:5", ""),
            ("capacity/1", "0:false:2"),
            ("status/3/30", "true:false:false:0:true"),
            ("hold:visible:0", "send:2:3=30[]"),
            ("capacity/1", "1:false:3"),
            ("jobs", "1:0:0:false[4=40],2:0:0:false[3=30]"),
        ],
    )]);
}

#[test]
fn firing_one_cooldown_preserves_the_other_timer_until_it_fires() {
    let policy = Policy {
        limit: 2,
        cooldown: "40",
        ..BASE
    };
    check(&[(
        Spec {
            base: policy,
            overrides: &[(
                2,
                Policy {
                    cooldown: "60",
                    ..policy
                },
            )],
            ..SPEC
        },
        &[
            ("want:1:10", "send:0:1=10[]"),
            ("want:2:20", "send:1:2=20[]"),
            ("reply:0:0:done", "done:1=10+timer:2:40"),
            ("reply:1:0:done", "done:2=20+timer:3:60"),
            ("want:1:11", ""),
            ("want:2:21", ""),
            ("waits", "2:3:0:true,1:2:0:true"),
            ("fire:2", "send:4:1=11[]"),
            ("waits", "2:3:0:true"),
            ("status/2/21", "true:false:true:0:false"),
            ("drop:2", ""),
            ("fire:2", ""),
            ("fire:3", "send:5:2=21[]"),
            ("waits", ""),
            ("capacity/0", "2:true:6"),
        ],
    )]);
}

#[test]
fn withdrawing_hidden_retry_work_leaves_its_timer_and_only_cancellable_jobs_end_on_unwant() {
    let policy = Policy {
        requeue: "shown",
        ..BASE
    };
    check(&[(
        Spec {
            base: policy,
            overrides: &[(
                2,
                Policy {
                    cancel: "never",
                    ..policy
                },
            )],
            ..SPEC
        },
        &[
            ("want:1:10", "send:0:1=10[]"),
            ("want:2:20", ""),
            ("withdraw:1", ""),
            ("reply:0:0:fail", "timer:1:200+send:2:2=20[]"),
            ("queue", "1=10"),
            ("withdraw:1", ""),
            ("waits", "1:1:1:false"),
            ("unwant:2", ""),
            ("drop:2", ""),
            ("jobs", "2:0:0:false[2=20]"),
            ("fire:1", ""),
            ("waits", "1:-:1:false"),
            ("reply:2:0:done", "done:2=20"),
            ("want:1:11", "send:3:1=11[]"),
            ("jobs", "3:0:1:false[1=11]"),
            ("unwant:1", "cancel:3"),
            ("waits", ""),
            ("reply:3:0:done", ""),
            ("capacity/0", "0:false:4"),
        ],
    )]);
}
