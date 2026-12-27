mod common;

use std::sync::OnceLock;

struct Case {
    name: &'static str,
    config: &'static str,
    steps: &'static [(&'static str, &'static str)],
}

impl Case {
    fn runs(&self) -> Vec<(&'static str, &'static str, String)> {
        let variants: &[&str] = if self
            .steps
            .iter()
            .any(|(step, _)| step.starts_with("call:*:"))
        {
            &["v", "l"]
        } else {
            &["v"]
        };
        let mut runs = Vec::new();
        for mode in ["own", "share"] {
            for variant in variants {
                let mut input = format!("{mode};{}", self.config);
                for (step, _) in self.steps {
                    input.push(';');
                    input.push_str(&step.replacen("call:*:", &format!("call:{variant}:"), 1));
                }
                runs.push((mode, *variant, input));
            }
        }
        runs
    }
}

fn observed() -> &'static [String] {
    static OBSERVED: OnceLock<Vec<String>> = OnceLock::new();
    OBSERVED.get_or_init(|| {
        let inputs: Vec<String> = CASES.iter().flat_map(Case::runs).map(|run| run.2).collect();
        let inputs: Vec<&str> = inputs.iter().map(String::as_str).collect();
        common::run("Step2Machines", &inputs)
    })
}

fn check(name: &str) {
    let index = CASES.iter().position(|case| case.name == name).expect(name);
    let offset: usize = CASES[..index].iter().map(|case| case.runs().len()).sum();
    let case = &CASES[index];
    for ((mode, variant, _), actual) in case.runs().iter().zip(&observed()[offset..]) {
        let observed: Vec<_> = actual.split('|').collect();
        assert_eq!(observed.len(), case.steps.len(), "{actual}");
        for (index, ((step, expected), seen)) in case.steps.iter().zip(observed).enumerate() {
            assert_eq!(seen, *expected, "{mode} {variant} step {index}: {step}");
        }
    }
}

const CASES: &[Case] = &[
    Case {
        name: "step2_account_first_launch_retries_batch_until_record_commits_then_polls",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:launched", "[poll/0]"),
            ("see:account", "catchingUp - r0 - n1 [fetch()@read0]"),
            ("m:a:inputs:0:-:-", "[send/1/first/50/32]"),
            ("m:a:ans:1:fail:t", "[atimer/2/200]"),
            ("m:a:timer:2", "[send/3/first/50/32]"),
            ("m:a:ans:3:first:10.1.20.2", "[firstcommit/4/3/10.1.20.2]"),
            ("m:a:reset:4:-", "[atimer/5/400]"),
            ("m:a:timer:5", "[send/6/first/50/32]"),
            ("m:a:ans:6:first:11.1.21.3", "[firstcommit/7/6/11.1.21.3]"),
            ("m:a:reset:7:11.1.21.3", "[poll/8]"),
            ("see:account", "catchingUp 11.1.21.3 r0 - n9 [fetch()@read8]"),
            ("m:a:inputs:8:11.1.21.3:100", "[send/9/diff/11.1.21.3/100]"),
            ("m:a:ans:9:empty:30:4:5", "[commit/10/diff/11.1.21.3/s5/g/m0/u0/d-/11.1.30.4]"),
            ("see:account", "catchingUp 11.1.21.3 r0 - n11 [fetch()@commit10]"),
            ("m:a:commit:10:ok:9:0", "[endchain/11/9]"),
            ("m:a:ended:11:0", "[account/idle,dispatch/12/9]"),
            ("see:account", "idle 11.1.30.4 r0 - n13 [events(9)@dispatch12]"),
        ],
    },
    Case {
        name: "step2_account_batches_absorb_pushes_and_hold_gaps_until_the_wait_ends",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:store:10.1.20.2", "[]"),
            ("m:a:push:upts/11/1:61", "[atimer/0/0]"),
            ("m:a:push:upts/12/1:62", "[]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n1 [batch(2/61.62)@timer0]"),
            ("m:a:timer:0", "[commit/1/batch/10.1.20.2/s61.62/g5.5/m0/u0/d-/12.1.20.2]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n2 [process(2/61.62)@commit1]"),
            ("m:a:push:upts/14/1:63", "[]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n2 [process(2/61.62)@commit1,batch(1/63)]"),
            ("m:a:commit:1:ok:-:0", "[atimer/2/0]"),
            ("m:a:timer:2", "[commit/3/batch/any/s63/g/m0/u0/d-/-]"),
            ("m:a:commit:3:ok:-:0", "[atimer/4/70]"),
            ("see:account", "catchingUp 12.1.20.2 r0 - n5 [gap@timer4]"),
            ("m:a:push:upts/13/1:64", "[]"),
            ("see:account", "catchingUp 12.1.20.2 r0 - n5 [gap@timer4]"),
            ("m:a:timer:4", "[poll/5]"),
            ("m:a:inputs:5:12.1.20.2:-", "[send/6/diff/12.1.20.2/-]"),
            ("m:a:push:reset:65", "[]"),
            ("see:account", "catchingUp 12.1.20.2 r0 - n7 [fetch()@request6.0,batch(1/65)]"),
            ("m:a:ans:6:empty:21:0:4", "[commit/7/diff/12.1.20.2/s4/g/m0/u0/d-/12.1.21.0]"),
            ("m:a:push:reset:66", "[]"),
            ("m:a:commit:7:ok:-:0", "[endchain/8/]"),
            ("m:a:ended:8:0", "[account/idle,atimer/9/0]"),
            ("see:account", "idle 12.1.21.0 r0 - n10 [batch(2/65.66)@timer9]"),
        ],
    },
    Case {
        name: "step2_account_session_reset_commits_unguarded_then_polls",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:store:10.1.20.2", "[]"),
            ("m:a:push:reset:61", "[atimer/0/0]"),
            ("m:a:timer:0", "[commit/1/batch/any/s61/g/m0/u0/d-/-]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n2 [process(1/61)@commit1]"),
            ("m:a:commit:1:ok:-:0", "[poll/2]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n3 [fetch()@read2]"),
        ],
    },
    Case {
        name: "step2_account_push_without_stored_state_polls",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:push:pts/x.3:61", "[atimer/0/0]"),
            ("m:a:timer:0", "[poll/1]"),
            ("see:account", "catchingUp - r0 - n2 [fetch()@read1]"),
        ],
    },
    Case {
        name: "step2_account_events_dispatch_then_gap_wait_drops_later_push",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:store:10.1.20.2", "[]"),
            ("m:a:push:upts/14/1:61", "[atimer/0/0]"),
            ("m:a:timer:0", "[commit/1/batch/any/s61/g/m0/u0/d-/-]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n2 [process(1/61)@commit1]"),
            ("m:a:commit:1:ok:8:0", "[dispatch/2/8]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n3 [events(8)@dispatch2,gap]"),
            ("m:a:disp:2:-", "[atimer/3/70]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n4 [gap@timer3]"),
            ("m:a:push:upts/11/1:62", "[]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n4 [gap@timer3]"),
            ("m:a:timer:3", "[poll/4]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n5 [fetch()@read4]"),
        ],
    },
    Case {
        name: "step2_account_barriers_join_probe_and_follow_queued_customs",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:barrier:5", "[probe/0]"),
            ("m:a:barrier:6", "[]"),
            ("see:account", "catchingUp - r0 - n1 [barrier(5.6/)@probe0]"),
            ("m:a:probed:0", "[passed/5.6/]"),
            ("see:account", "catchingUp - r0 - n1 []"),
            ("m:a:custom:3", "[custom/1/3]"),
            ("m:a:barrier:7", "[]"),
            ("m:a:custom:4", "[]"),
            ("see:account", "catchingUp - r0 - n2 [custom(3)@custom1,barrier(7/),custom(4)]"),
            ("m:a:unbarrier:7", "[]"),
            ("m:a:customdone:1", "[custom/2/4]"),
            ("see:account", "catchingUp - r0 - n3 [custom(4)@custom2,barrier(/)]"),
            ("m:a:customdone:2", "[probe/3]"),
            ("see:account", "catchingUp - r0 - n4 [barrier(/)@probe3]"),
        ],
    },
    Case {
        name: "step2_account_barrier_waits_behind_two_customs_before_probing",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:custom:1", "[custom/0/1]"),
            ("m:a:barrier:8", "[]"),
            ("m:a:custom:2", "[]"),
            ("m:a:customdone:0", "[custom/1/2]"),
            ("m:a:customdone:1", "[probe/2]"),
            ("m:a:probed:2", "[passed/8/]"),
            ("see:account", "catchingUp - r0 - n3 []"),
        ],
    },
    Case {
        name: "step2_account_barrier_rotates_behind_batch_and_ignores_stale_probe",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:custom:1", "[custom/0/1]"),
            ("m:a:barrier:8", "[]"),
            ("m:a:barrier:9", "[]"),
            ("m:a:push:reset:61", "[]"),
            ("see:account", "catchingUp - r0 - n1 [custom(1)@custom0,barrier(8.9/),batch(1/61)]"),
            ("m:a:customdone:0", "[atimer/1/0]"),
            ("see:account", "catchingUp - r0 - n2 [batch(1/61)@timer1,barrier(8.9/)]"),
            ("m:a:probed:2", "[]"),
            ("see:account", "catchingUp - r0 - n2 [batch(1/61)@timer1,barrier(8.9/)]"),
            ("m:a:customdone:0", "[]"),
            ("m:a:timer:1", "[poll/2]"),
            ("see:account", "catchingUp - r0 - n3 [fetch()@read2,barrier(8.9/)]"),
        ],
    },
    Case {
        name: "step2_account_prebuilt_replay_dispatches_events_before_custom_work",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:prebuilt:44", "[replay/0/44]"),
            ("m:a:custom:2", "[]"),
            ("m:a:push:reset:61", "[]"),
            ("see:account", "catchingUp - r0 - n1 [prebuilt(44)@commit0,custom(2),batch(1/61)]"),
            ("m:a:commit:0:ok:5:0", "[dispatch/1/5]"),
            ("see:account", "catchingUp - r0 - n2 [events(5)@dispatch1,custom(2),batch(1/61)]"),
            ("m:a:disp:1:6", "[custom/2/2]"),
            ("see:account", "catchingUp - r0 - n3 [custom(2)@custom2,batch(1/61)]"),
        ],
    },
    Case {
        name: "step2_account_launch_replaces_queued_batch_and_rejected_difference_restarts",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:store:10.1.20.2", "[]"),
            ("m:a:custom:2", "[custom/0/2]"),
            ("m:a:prebuilt:44", "[]"),
            ("m:a:barrier:3", "[]"),
            ("m:a:push:upts/11/1:61", "[]"),
            ("m:a:launched", "[]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n1 [custom(2)@custom0,fetch(),barrier(3/),prebuilt(44)]"),
            ("m:a:customdone:0", "[poll/1]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n2 [fetch()@read1,barrier(3/),prebuilt(44)]"),
            ("m:a:inputs:1:10.1.20.2:-", "[send/2/diff/10.1.20.2/-]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n3 [fetch()@request2.0,barrier(3/),prebuilt(44)]"),
            ("m:a:ans:2:diff:11.1.21.3:5:3.11.5:x.4.1+m.11.1.5", "[commit/3/diff/10.1.20.2/s5/g/m1/u2/d-/11.1.21.3]"),
            ("m:a:commit:3:no:-", "[poll/4]"),
            ("see:account", "catchingUp - r0 - n5 [fetch()@read4,barrier(3/),prebuilt(44)]"),
            ("m:a:inputs:5:9.1.1.1:7", "[]"),
            ("m:a:ans:6:slice:10.1.22.3:5:-:-", "[]"),
            ("m:a:commit:7:gone", "[]"),
            ("see:account", "catchingUp - r0 - n5 [fetch()@read4,barrier(3/),prebuilt(44)]"),
            ("m:a:inputs:8:10.1.20.2:-", "[]"),
            ("m:a:ans:9:slice:11.1.22.3:5:-:-", "[]"),
            ("m:a:commit:10:ok:12:0", "[]"),
            ("see:account", "catchingUp - r0 - n5 [fetch()@read4,barrier(3/),prebuilt(44)]"),
        ],
    },
    Case {
        name: "step2_account_slices_resets_too_long_and_duplicate_auth_key",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:store:10.1.20.2", "[]"),
            ("m:a:launched", "[poll/0]"),
            ("m:a:inputs:0:10.1.20.2:7", "[send/1/diff/10.1.20.2/7]"),
            ("m:a:ans:1:slice:11.1.22.3:5:-:x.11.1", "[commit/2/diff/10.1.20.2/s5/g/m0/u1/d-/11.1.22.3]"),
            ("m:a:commit:2:ok:12:0", "[poll/3]"),
            ("see:account", "catchingUp 11.1.22.3 r0 - n4 [fetch(12)@read3]"),
            ("m:a:inputs:3:11.1.22.3:-", "[send/4/diff/11.1.22.3/-]"),
            ("m:a:ans:4:slice:12.1.23.3:6:-:-", "[commit/5/diff/11.1.22.3/s6/g/m0/u0/d-/12.1.23.3]"),
            ("m:a:commit:5:gone", "[poll/6]"),
            ("see:account", "catchingUp 11.1.22.3 r0 - n7 [fetch()@read6,events(12)]"),
            ("m:a:inputs:6:11.1.22.3:-", "[send/7/diff/11.1.22.3/-]"),
            ("m:a:ans:7:diff:13.1.24.3:6:-:-", "[commit/8/diff/11.1.22.3/s6/g/m0/u0/d-/13.1.24.3]"),
            ("m:a:commit:8:no:12.1.1.1", "[poll/9]"),
            ("see:account", "catchingUp 12.1.1.1 r0 - n10 [fetch()@read9,events(12)]"),
            ("m:a:inputs:9:12.1.1.1:-", "[send/10/diff/12.1.1.1/-]"),
            ("m:a:ans:10:long:99", "[waitreset/11/1]"),
            ("m:a:timer:11", "[resetacct/12/99]"),
            ("see:account", "catchingUp 12.1.1.1 r1 - n13 [fetch()@reset12.99,events(12)]"),
            ("m:a:reset:12:100.1.1.1", "[poll/13]"),
            ("see:account", "catchingUp 100.1.1.1 r1 - n14 [fetch()@read13,events(12)]"),
            ("m:a:inputs:13:100.1.1.1:-", "[send/14/diff/100.1.1.1/-]"),
            ("m:a:ans:14:fail:dup", "[endchain/15/]"),
            ("see:account", "catchingUp 100.1.1.1 r0 - n16 [fetch()@end15(),events(12)]"),
            ("m:a:ended:15:1", "[dispatch/16/12]"),
            ("see:account", "catchingUp 100.1.1.1 r0 awaiting n17 [events(12)@dispatch16]"),
            ("m:a:resets:-", "[account/idle]"),
            ("see:account", "idle 100.1.1.1 r0 - n17 [events(12)@dispatch16]"),
        ],
    },
    Case {
        name: "step2_account_channel_resets_ended_early_join_the_chain_events",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:store:10.1.20.2", "[]"),
            ("m:a:launched", "[poll/0]"),
            ("m:a:inputs:0:10.1.20.2:-", "[send/1/diff/10.1.20.2/-]"),
            ("m:a:ans:1:empty:21:3:5", "[commit/2/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.21.3]"),
            ("m:a:resets:7", "[]"),
            ("m:a:commit:2:ok:8:0", "[endchain/3/8]"),
            ("see:account", "catchingUp 10.1.21.3 r0 - n4 [fetch()@end3(8)]"),
            ("m:a:resets:7", "[]"),
            ("see:account", "catchingUp 10.1.21.3 r0 early7 n4 [fetch()@end3(8)]"),
            ("m:a:ended:3:1", "[account/idle,dispatch/4/8.7]"),
            ("see:account", "idle 10.1.21.3 r0 - n5 [events(8.7)@dispatch4]"),
        ],
    },
    Case {
        name: "step2_account_failures_back_off_and_stale_tokens_change_nothing",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:launched", "[poll/0]"),
            ("m:a:inputs:0:10.1.20.2:-", "[send/1/diff/10.1.20.2/-]"),
            ("m:a:ans:1:fail:def", "[atimer/2/200]"),
            ("m:a:timer:2", "[send/3/diff/10.1.20.2/-]"),
            ("m:a:ans:3:fail:5", "[atimer/4/400]"),
            ("m:a:timer:4", "[send/5/diff/10.1.20.2/-]"),
            ("m:a:ans:5:first:1.1.1.1", "[atimer/6/600]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n7 [fetch()@retry6.3]"),
            ("m:a:reset:0:-", "[]"),
            ("m:a:ans:5:empty:1:1:1", "[]"),
            ("m:a:commit:5:gone", "[]"),
            ("m:a:ended:5:0", "[]"),
            ("m:a:customdone:5", "[]"),
            ("m:a:probed:5", "[]"),
            ("m:a:disp:5:-", "[]"),
            ("m:a:inputs:5:-:-", "[]"),
        ],
    },
    Case {
        name: "step2_account_first_launch_commit_is_followed_by_a_difference",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:launched", "[poll/0]"),
            ("m:a:inputs:0:-:-", "[send/1/first/50/32]"),
            ("m:a:ans:1:first:5.5.5.5", "[firstcommit/2/1/5.5.5.5]"),
            ("m:a:reset:2:5.5.5.5", "[poll/3]"),
            ("m:a:inputs:3:5.5.5.5:-", "[send/4/diff/5.5.5.5/-]"),
            ("m:a:ans:4:first:1.1.1.1", "[atimer/5/200]"),
            ("see:account", "catchingUp 5.5.5.5 r0 - n6 [fetch()@retry5.1]"),
            ("m:a:timer:4", "[]"),
            ("m:a:commit:4:gone", "[]"),
            ("m:a:ended:4:1", "[]"),
            ("m:a:customdone:4", "[]"),
            ("m:a:probed:4", "[]"),
            ("m:a:disp:4:-", "[]"),
            ("m:a:reset:4:-", "[]"),
            ("see:account", "catchingUp 5.5.5.5 r0 - n6 [fetch()@retry5.1]"),
        ],
    },
    Case {
        name: "step2_account_extension_keeps_date_and_seq_and_delivers_no_events",
        config: "ext:70:37:100:1000",
        steps: &[
            ("m:a:store:10.1.20.2", "[]"),
            ("m:a:launched", "[poll/0]"),
            ("m:a:inputs:0:10.1.20.2:5", "[send/1/diff/10.1.20.2/5]"),
            ("m:a:ans:1:slice:11.1.22.3:5:-:-", "[commit/2/diff/10.1.20.2/s5/g/m0/u0/d-/11.1.20.2]"),
            ("m:a:commit:2:ok:12:0", "[poll/3]"),
            ("m:a:inputs:3:11.1.22.3:-", "[send/4/diff/11.1.22.3/-]"),
            ("m:a:ans:4:diff:12.1.23.4:5:-:-", "[commit/5/diff/11.1.22.3/s5/g/m0/u0/d-/12.1.22.3]"),
            ("m:a:commit:5:ok:-:1", "[account/idle]"),
            ("see:account", "idle 12.1.22.3 r0 - n6 []"),
        ],
    },
    Case {
        name: "step2_account_extension_without_stored_state_goes_idle",
        config: "ext:70:37:100:1000",
        steps: &[
            ("m:a:launched", "[poll/0]"),
            ("m:a:inputs:0:-:-", "[account/idle]"),
            ("see:account", "idle - r0 - n1 []"),
        ],
    },
    Case {
        name: "step2_account_extension_ends_on_too_long_or_duplicate_key_and_restarts_on_rejection",
        config: "ext:70:37:100:1000",
        steps: &[
            ("m:a:launched", "[poll/0]"),
            ("m:a:inputs:0:10.1.20.2:-", "[send/1/diff/10.1.20.2/-]"),
            ("m:a:ans:1:long:50", "[account/idle]"),
            ("see:account", "idle 10.1.20.2 r0 - n2 []"),
            ("m:a:launched", "[account/catchingUp,poll/2]"),
            ("m:a:inputs:2:10.1.20.2:-", "[send/3/diff/10.1.20.2/-]"),
            ("m:a:ans:3:fail:dup", "[account/idle]"),
            ("see:account", "idle 10.1.20.2 r0 - n4 []"),
            ("m:a:launched", "[account/catchingUp,poll/4]"),
            ("m:a:inputs:4:10.1.20.2:-", "[send/5/diff/10.1.20.2/-]"),
            ("m:a:ans:5:fail:t", "[atimer/6/200]"),
            ("see:account", "catchingUp 10.1.20.2 r0 - n7 [fetch()@retry6.1]"),
            ("m:a:timer:6", "[send/7/diff/10.1.20.2/-]"),
            ("m:a:ans:7:empty:9:9:1", "[commit/8/diff/10.1.20.2/s1/g/m0/u0/d-/10.1.20.2]"),
            ("m:a:commit:8:no:30.1.20.2", "[poll/9]"),
            ("see:account", "catchingUp 30.1.20.2 r0 - n10 [fetch()@read9]"),
            ("m:a:inputs:9:30.1.20.2:-", "[send/10/diff/30.1.20.2/-]"),
            ("m:a:ans:10:empty:9:9:1", "[commit/11/diff/30.1.20.2/s1/g/m0/u0/d-/30.1.20.2]"),
            ("m:a:commit:11:gone", "[poll/12]"),
            ("see:account", "catchingUp 30.1.20.2 r0 - n13 [fetch()@read12]"),
        ],
    },
    Case {
        name: "step2_account_extension_waits_behind_custom_and_retries_first_page_answer",
        config: "ext:70:37:100:1000",
        steps: &[
            ("m:a:custom:4", "[custom/0/4]"),
            ("m:a:launched", "[]"),
            ("m:a:inputs:0:1.1.1.1:-", "[]"),
            ("m:a:ans:1:first:2.2.2.2", "[]"),
            ("m:a:commit:0:ok:-:0", "[]"),
            ("m:a:customdone:0", "[poll/1]"),
            ("m:a:inputs:1:1.1.1.1:-", "[send/2/diff/1.1.1.1/-]"),
            ("m:a:ans:9:empty:1:1:1", "[]"),
            ("m:a:commit:9:ok:-:0", "[]"),
            ("m:a:ans:2:first:2.2.2.2", "[atimer/3/200]"),
            ("see:account", "catchingUp 1.1.1.1 r0 - n4 [fetch()@retry3.1]"),
            ("m:a:store:4.4.4.4", "[]"),
            ("m:a:push:upts/9/1:61", "[]"),
            ("m:a:timer:4", "[]"),
            ("see:account", "catchingUp 4.4.4.4 r0 - n4 [fetch()@retry3.1,batch(1/61)]"),
        ],
    },
    Case {
        name: "step2_channel_account_reset_settles_after_commit_and_private_exclusion",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:c:reset:4,4,5:1", "[cread/0/4,cread/1/5]"),
            ("see:channels", "n2 a[4.5] [5:-:read1.1:h0:001000:w0:30:-,4:-:read0.1:h0:001000:w0:30:-]"),
            ("m:c:read:0:8/3", "[csend/2/dialog.4]"),
            ("m:c:read:1:-", "[csend/3/dialog.5]"),
            ("m:c:ans:2:dialog.4:dialog:20:19:4.19.5", "[ccommit/4/reset/4/8/3/s8/m1/u0/h19/20/20]"),
            ("m:c:ans:3:dialog.5:dialog:-:-:-", "[]"),
            ("see:channels", "n5 a[4] [5:-:-:h0:001001:w0:30:-,4:8/3:commit4:h0:001000:w0:30:-]"),
            ("m:c:ok:4", "[csettled]"),
            ("see:channels", "n5 a[] [4:20/20:-:h0:001000:w0:30:-,5:-:-:h0:001001:w0:30:-]"),
            ("m:c:reset:5:1", "[csettled]"),
            ("m:c:reset:5:0", "[]"),
            ("m:c:reset:-:1", "[csettled]"),
            ("m:c:reset:-:0", "[]"),
            ("m:c:sight:5", "[cread/5/5]"),
            ("m:c:read:5:-", "[csend/6/diff.5.1.37]"),
            ("see:channels", "n7 a[] [5:-:request6.0:h0:001000:w0:30:-,4:20/20:-:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_rejected_reset_reads_again_and_private_answer_excludes",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:c:reset:4:1", "[cread/0/4]"),
            ("m:c:read:0:-", "[csend/1/dialog.4]"),
            ("m:c:ans:1:dialog.4:dialog:20:-:-", "[ccommit/2/reset/4/-/s8/m0/u0/h-/20/20]"),
            ("m:c:no:2:15/-", "[cread/3/4]"),
            ("m:c:read:3:15/-", "[csend/4/dialog.4]"),
            ("m:c:ans:4:dialog.4:fail:def", "[ctimer/5/200]"),
            ("m:c:timer:5", "[csend/6/dialog.4]"),
            ("m:c:ans:6:dialog.4:private", "[csettled]"),
            ("see:channels", "n7 a[] [4:15/-:-:h0:001001:w0:30:-]"),
            ("m:c:push:4:-:1:x.2.1:61", "[cread/7/4]"),
            ("see:channels", "n8 a[] [4:-:read7.0:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_view_polls_stop_retrying_without_watchers",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:c:watch:4", "[ctimer/0/1000]"),
            ("m:c:watch:4", "[]"),
            ("see:channels", "n1 a[] [4:-:-:h0:001000:w2:30:0]"),
            ("m:c:timer:0", "[cread/1/4]"),
            ("m:c:read:1:5/-", "[csend/2/diff.4.5.37]"),
            ("m:c:ans:2:diff.4.5.37:fail:t", "[ctimer/3/200]"),
            ("m:c:unwatch:4", "[]"),
            ("see:channels", "n4 a[] [4:5/-:retry3.1:h0:001010:w1:30:-]"),
            ("m:c:unwatch:4", "[]"),
            ("m:c:timer:3", "[]"),
            ("see:channels", "n4 a[] [4:5/-:-:h0:001000:w0:30:-]"),
            ("m:c:watch:4", "[ctimer/4/1000]"),
            ("m:c:timer:4", "[cread/5/4]"),
            ("m:c:unwatch:4", "[]"),
            ("m:c:read:5:5/-", "[csend/6/diff.4.5.37]"),
            ("m:c:ans:6:diff.4.5.37:fail:t", "[]"),
            ("see:channels", "n7 a[] [4:5/-:-:h0:001000:w0:30:-]"),
            ("m:c:open:4", "[cread/7/4]"),
            ("m:c:watch:4", "[]"),
            ("see:channels", "n8 a[] [4:5/-:read7.0:h0:001000:w1:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_too_long_hint_answer_and_store_changes",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:c:long:4:10/-:1:8:61", "[]"),
            ("m:c:long:4:10/-:1:30:61", "[cread/0/4]"),
            ("see:channels", "n1 a[] [4:10/-:read0.0:h0:001000:w0:30:-]"),
            ("m:c:long:4:10/-:1:-:61", "[]"),
            ("m:c:read:0:10/-", "[csend/1/diff.4.10.37]"),
            ("m:c:ans:1:diff.4.10.37:long:40:39:50:4.39.1", "[ccommit/2/long/4/10/-/s7/m1/u0/h39/40/40]"),
            ("m:c:ok:2", "[cread/3/4]"),
            ("see:channels", "n4 a[] [4:40/40:read3.0:h0:001000:w0:50:-]"),
            ("m:c:store:4:40/40", "[]"),
            ("m:c:store:4:41/-", "[]"),
            ("see:channels", "n4 a[] [4:41/-:read3.0:h0:101000:w0:50:-]"),
            ("m:c:store:4:42/-", "[]"),
            ("m:c:read:3:41/-", "[csend/4/diff.4.41.37]"),
            ("m:c:ans:4:diff.4.41.37:long:-:-:-:-", "[ctimer/5/200]"),
            ("see:channels", "n6 a[] [4:41/-:retry5.1:h0:101000:w0:50:-]"),
            ("m:c:timer:5", "[csend/6/diff.4.41.37]"),
            ("m:c:ans:6:diff.4.41.37:dialog:-:-:-", "[ctimer/7/400]"),
            ("see:channels", "n8 a[] [4:41/-:retry7.2:h0:101000:w0:50:-]"),
            ("m:c:store:4:-", "[]"),
            ("see:channels", "n8 a[] [4:-:retry7.2:h0:101000:w0:50:-]"),
        ],
    },
    Case {
        name: "step2_channel_view_timer_firing_during_retry_is_dropped_and_never_rearmed",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:c:watch:4", "[ctimer/0/1000]"),
            ("m:c:push:4:10/-:1:x.14.1:61", "[cread/1/4]"),
            ("m:c:read:1:10/-", "[csend/2/diff.4.10.37]"),
            ("m:c:ans:2:diff.4.10.37:fail:t", "[ctimer/3/200]"),
            ("m:c:timer:0", "[]"),
            ("m:c:timer:3", "[csend/4/diff.4.10.37]"),
            ("m:c:ans:4:diff.4.10.37:diff:12:1:-:-:-", "[ccommit/5/diff/4/10/-/s6/m0/u0/-/12/-]"),
            ("m:c:ok:5", "[]"),
            ("see:channels", "n6 a[] [4:12/-:-:h0:001000:w1:30:0]"),
            ("m:c:timer:0", "[cread/6/4]"),
            ("see:channels", "n7 a[] [4:12/-:read6.0:h0:001010:w1:30:-]"),
            ("m:c:unwatch:4", "[]"),
            ("m:c:watch:4", "[]"),
        ],
    },
    Case {
        name: "step2_channel_extension_ignores_views_and_opens",
        config: "ext:70:37:100:1000",
        steps: &[
            ("m:c:watch:4", "[]"),
            ("m:c:open:4", "[]"),
            ("m:c:unwatch:4", "[]"),
            ("see:channels", "n0 a[] []"),
            ("m:c:push:4:10/-:1:x.11.1:61", "[ccommit/0/push/4/10/-/s61/m0/u1/-/11/-]"),
            ("m:c:ok:0", "[]"),
            ("see:channels", "n1 a[] [4:11/-:-:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_partial_and_rejected_differences_continue_from_the_store",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:c:push:4:10/-:1:x.11.1:61", "[ccommit/0/push/4/10/-/s61/m0/u1/-/11/-]"),
            ("m:c:push:4:99/-:1:x.14.1+x.5:62", "[]"),
            ("m:c:ok:0", "[ccommit/1/push/4/11/-/s62/m0/u1/-/11/-]"),
            ("m:c:ok:1", "[cread/2/4]"),
            ("m:c:read:2:12/-", "[csend/3/diff.4.12.37]"),
            ("m:c:ans:3:diff.4.12.37:diff:12:0:-:-:-", "[]"),
            ("m:c:push:4:13/-:1:x.14.1:63", "[ccommit/4/push/4/13/-/s63/m0/u1/-/14/-]"),
            ("m:c:ok:4", "[]"),
            ("m:c:push:4:14/-:1:x.20.1:64", "[cread/5/4]"),
            ("m:c:read:5:14/-", "[csend/6/diff.4.14.37]"),
            ("m:c:ans:6:diff.4.14.37:diff:15:0:7:4.14.5:x.15.1", "[ccommit/7/diff/4/14/-/s6/m1/u1/-/15/-]"),
            ("m:c:ok:7", "[cread/8/4]"),
            ("m:c:read:8:15/-", "[csend/9/diff.4.15.37]"),
            ("m:c:ans:9:diff.4.15.37:diff:16:1:-:-:-", "[ccommit/10/diff/4/15/-/s6/m0/u0/-/16/-]"),
            ("m:c:no:10:20/2", "[cread/11/4]"),
            ("m:c:read:11:20/2", "[csend/12/diff.4.20.37]"),
            ("see:channels", "n13 a[] [4:20/2:request12.0:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_unreachable_channels_ask_nothing",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:c:push:4:10/-:0:x.14.1:61", "[]"),
            ("m:c:long:4:10/-:0:-:61", "[]"),
            ("m:c:push:5:-:0:x.2.1:61", "[]"),
            ("m:c:push:6:10/-:1:x.9.1+x.10.1:61", "[]"),
            ("m:c:sight:6", "[]"),
            ("m:c:open:5", "[]"),
            ("see:channels", "n0 a[] [5:-:-:h0:000000:w0:30:-,6:10/-:-:h0:001000:w0:30:-,4:10/-:-:h0:000000:w0:30:-]"),
            ("m:c:push:6:10/-:1:x.12.1:61", "[cread/0/6]"),
        ],
    },
    Case {
        name: "step2_channel_private_dialog_settles_the_remaining_account_reset",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:c:reset:4,5:1", "[cread/0/4,cread/1/5]"),
            ("m:c:push:4:-:1:x.2.1:61", "[]"),
            ("m:c:read:0:-", "[csend/2/dialog.4]"),
            ("m:c:ans:2:dialog.4:dialog:30:-:-", "[ccommit/3/reset/4/-/s8/m0/u0/h-/30/30]"),
            ("m:c:ok:3", "[]"),
            ("m:c:read:1:-", "[csend/4/dialog.5]"),
            ("m:c:ans:4:dialog.5:private", "[csettled]"),
            ("see:channels", "n5 a[] [5:-:-:h0:001001:w0:30:-,4:30/30:-:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_history_preload_has_three_slots_and_opener_preempts",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:h:want:preload:1.-.r.10.50.40.-", "[hsend/0/1.-.r10-50x40/9/-40/40/51/9/10-50]"),
            ("m:h:want:preload:2.-.r.10.50.40.-", "[hsend/1/2.-.r10-50x40/9/-40/40/51/9/10-50]"),
            ("m:h:want:preload:3.-.r.10.50.40.-", "[hsend/2/3.-.r10-50x40/9/-40/40/51/9/10-50]"),
            ("m:h:want:preload:4.-.r.10.50.40.-", "[]"),
            ("m:h:want:view:5.-.r.90.20.150.-", "[hsend/3/5.-.r90-20x150/91/0/100/91/20/20-90]"),
            ("m:h:want:view:5.-.r.90.20.150.-", "[]"),
            ("m:h:want:opener:6.7.a.100.20.-", "[hsend/4/6.7.a100x20/100/-10/20/2147483647/0/1-2147483646]"),
            ("see:history", "n5 W6 R[4:6.7.a100x20:request0,3:5.-.r90-20x150:request0,2:3.-.r10-50x40:request0,1:2.-.r10-50x40:request0,0:1.-.r10-50x40:request0] B[] P[]"),
            ("m:h:want:opener:1.-.r.1.5.3.-", "[hcancel/0,hsend/5/1.-.r1-5x3/1/-3/3/6/0/1-5,hsend/6/4.-.r10-50x40/9/-40/40/51/9/10-50]"),
            ("m:h:page:0:10,11:-:-:0", "[]"),
            ("see:history", "n7 W7 R[6:4.-.r10-50x40:request0,5:1.-.r1-5x3:request0,4:6.7.a100x20:request0,3:5.-.r90-20x150:request0,2:3.-.r10-50x40:request0,1:2.-.r10-50x40:request0] B[] P[]"),
        ],
    },
    Case {
        name: "step2_history_reconciling_opener_confirms_backs_off_and_pauses",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:h:want:preload:1.-.a.100.20.r", "[hsend/0/1.-.a100x20/100/-10/20/2147483647/0/1-2147483646]"),
            ("m:h:want:view:1.-.a.200.20.-", "[hcancel/0,hsend/1/1.-.a200x20/200/-10/20/2147483647/0/1-2147483646]"),
            ("m:h:page:1:-:-:-:0", "[hcommit/2/1.-.a200x20/10/1-2147483646/]"),
            ("m:h:ok:2", "[htimer/3/20000,hsend/4/1.-.a100x20/100/-10/20/2147483647/0/1-2147483646]"),
            ("m:h:timer:3", "[]"),
            ("m:h:want:opener:1.-.a.300.20.r", "[hcancel/4,hsend/5/1.-.a300x20/300/-10/20/2147483647/0/1-2147483646]"),
            ("m:h:same:5", "[hread/6/1.-.a300x20/1-2147483646//-]"),
            ("m:h:cand:6:295,300,310", "[hconfirm/7/1.-.a300x20/300.295.310/-]"),
            ("m:h:conf:7:310", "[hcommit/8/1.-.a300x20/-/1-2147483646/310]"),
            ("m:h:raced:8", "[htimer/9/200,hsend/10/1.-.a200x20/200/-10/20/2147483647/0/1-2147483646]"),
            ("see:history", "n11 W3 R[10:1.-.a200x20:request0] B[1.-.a300x20:9:1] P[]"),
            ("m:h:timer:9", "[]"),
            ("m:h:fail:10:t", "[htimer/11/200,hsend/12/1.-.a300x20/300/-10/20/2147483647/0/1-2147483646]"),
            ("m:h:fail:12:def", "[htimer/13/20000,hsend/14/1.-.a100x20/100/-10/20/2147483647/0/1-2147483646]"),
            ("see:history", "n15 W3 R[14:1.-.a100x20:request0] B[1.-.a200x20:11:1] P[1.-.a300x20:13]"),
        ],
    },
    Case {
        name: "step2_history_confirmation_failures_back_off_or_pause",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:h:want:thread:1.2.r.50.60.10.r", "[hsend/0/1.2.r50-60x10/49/-10/10/61/49/50-60]"),
            ("m:h:page:0:51:-:-:0", "[hread/1/1.2.r50-60x10/50-51/51/10]"),
            ("m:h:cand:1:-", "[hcommit/2/1.2.r50-60x10/10/50-51/]"),
            ("m:h:ok:2", "[htimer/3/20000]"),
            ("m:h:want:thread:1.2.r.50.60.10.r", "[]"),
            ("m:h:want:validation:3.-.r.5.9.10.r", "[hsend/4/3.-.r5-9x10/4/-10/10/10/4/5-9]"),
            ("m:h:same:4", "[hread/5/3.-.r5-9x10/5-9//-]"),
            ("m:h:cand:5:5,9", "[hconfirm/6/3.-.r5-9x10/5.9/-]"),
            ("m:h:conffail:6:t", "[htimer/7/200]"),
            ("m:h:timer:7", "[hsend/8/3.-.r5-9x10/4/-10/10/10/4/5-9]"),
            ("m:h:page:8:-:-:-:0", "[hread/9/3.-.r5-9x10/5-9//10]"),
            ("m:h:cand:9:5", "[hconfirm/10/3.-.r5-9x10/5/10]"),
            ("m:h:conffail:10:def", "[htimer/11/20000]"),
            ("see:history", "n12 W2 R[] B[] P[3.-.r5-9x10:11,1.2.r50-60x10:3]"),
        ],
    },
    Case {
        name: "step2_history_unwanted_keys_cancel_the_running_request",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:h:want:view:1.-.r.10.50.10.-", "[hsend/0/1.-.r10-50x10/9/-10/10/51/9/10-50]"),
            ("m:h:want:preload:1.-.r.60.90.10.-", "[]"),
            ("m:h:want:opener:1.-.r.200.300.10.-", "[hcancel/0,hsend/1/1.-.r200-300x10/199/-10/10/301/199/200-300]"),
            ("see:history", "n2 W3 R[1:1.-.r200-300x10:request0] B[] P[]"),
            ("m:h:unwant:opener:1.-.r.200.300.10.-", "[]"),
            ("m:h:unwant:view:1.-.r.10.50.10.-", "[]"),
            ("m:h:unwant:preload:1.-.r.60.90.10.-", "[hcancel/1]"),
            ("see:history", "n2 W0 R[] B[] P[]"),
        ],
    },
    Case {
        name: "step2_history_commit_outlives_unwant_and_reset_peer_lifts_pause",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:h:want:view:1.-.r.10.50.10.-", "[hsend/0/1.-.r10-50x10/9/-10/10/51/9/10-50]"),
            ("m:h:page:0:-:-:-:0", "[hcommit/1/1.-.r10-50x10/10/10-50/]"),
            ("m:h:unwant:view:1.-.r.10.50.10.-", "[]"),
            ("see:history", "n2 W0 R[1:1.-.r10-50x10:committing] B[] P[]"),
            ("m:h:want:view:2.-.r.10.50.10.-", "[hsend/2/2.-.r10-50x10/9/-10/10/51/9/10-50]"),
            ("m:h:fail:2:30", "[htimer/3/200]"),
            ("see:history", "n4 W1 R[1:1.-.r10-50x10:committing] B[2.-.r10-50x10:3:1] P[]"),
            ("m:h:want:view:2.-.r.1.5.10.-", "[hsend/4/2.-.r1-5x10/1/-10/10/6/0/1-5]"),
            ("m:h:unwant:view:2.-.r.1.5.10.-", "[]"),
            ("see:history", "n5 W1 R[4:2.-.r1-5x10:request0,1:1.-.r10-50x10:committing] B[2.-.r10-50x10:3:1] P[]"),
            ("m:h:unwant:view:2.-.r.10.50.10.-", "[hcancel/4]"),
            ("see:history", "n5 W0 R[1:1.-.r10-50x10:committing] B[] P[]"),
            ("m:h:want:view:3.-.r.1.5.10.-", "[hsend/5/3.-.r1-5x10/1/-10/10/6/0/1-5]"),
            ("m:h:private:5", "[htimer/6/20000]"),
            ("m:h:reset:3", "[hsend/7/3.-.r1-5x10/1/-10/10/6/0/1-5]"),
            ("m:h:page:7:-:-:-:0", "[hcommit/8/3.-.r1-5x10/10/1-5/]"),
            ("m:h:guarded:8", "[htimer/9/20000]"),
            ("see:history", "n10 W1 R[1:1.-.r10-50x10:committing] B[] P[3.-.r1-5x10:9]"),
            ("m:h:want:view:3.-.r.1.5.10.-", "[]"),
            ("m:h:page:8:-:-:-:0", "[]"),
            ("m:h:guarded:99", "[]"),
            ("m:h:timer:99", "[]"),
            ("m:h:stale:99", "[]"),
            ("m:h:page:99:-:-:-:0", "[]"),
            ("m:h:cand:99:-", "[]"),
            ("m:h:conf:99:-", "[]"),
            ("m:h:conffail:99:t", "[]"),
        ],
    },
    Case {
        name: "step2_counters_arrival_batches_topics_before_chats_and_reasks_unsettled",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:n:visible:m.1.-,r.1.5", "[ntimer/0/300,ntimer/1/1000]"),
            ("see:counters", "V[m1.-,r1.5] A[m1.-,r1.5] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q0.1 n2"),
            ("m:n:visible:m.1.-,r.1.5,v.2.-", "[ntimer/2/300]"),
            ("m:n:timer:0", "[]"),
            ("m:n:timer:2", "[nsend/3/confirm/r1.5,nsend/4/confirm/m1.-,v2.-]"),
            ("see:counters", "V[m1.-,r1.5,v2.-] A[] S[m1.-,r1.5,v2.-] E[] U[] W[] R[3.0.r,4.0.r] B[] K[] T[] S[] Q-.- n5"),
            ("m:n:ans:3", "[ncommit/5/confirm/r1.5/16]"),
            ("m:n:ans:4", "[ncommit/6/confirm/m1.-,v2.-/16]"),
            ("see:counters", "V[m1.-,r1.5,v2.-] A[] S[m1.-,r1.5,v2.-] E[] U[] W[] R[5.0.c,6.0.c] B[] K[] T[] S[] Q-.- n7"),
            ("m:n:stats:r.1.5:0", "[]"),
            ("m:n:stats:m.1.-:0", "[]"),
            ("see:counters", "V[m1.-,r1.5,v2.-] A[] S[m1.-,r1.5,v2.-] E[] U[r1.5,m1.-] W[] R[5.0.c,6.0.c] B[] K[] T[] S[] Q-.- n7"),
            ("m:n:done:5:r.1.5:-", "[ntimer/7/1000]"),
            ("see:counters", "V[m1.-,r1.5,v2.-] A[] S[m1.-,r1.5,v2.-] E[] U[m1.-] W[] R[6.0.c] B[] K[r1.5:1] T[r1.5:7] S[] Q-.- n8"),
        ],
    },
    Case {
        name: "step2_counters_limit_three_and_fill_read_all_order",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:n:jump:m.1.-:10:20", "[nsend/0/fill/m1.-/10-20]"),
            ("m:n:jump:m.1.-:30:40", "[]"),
            ("m:n:all:m.1.-:1", "[nsend/1/all/m1.-/1]"),
            ("m:n:all:m.1.-:1", "[]"),
            ("m:n:all:m.1.-:2", "[]"),
            ("m:n:jump:m.2.-:1:2", "[nsend/2/fill/m2.-/1-2]"),
            ("m:n:jump:m.3.-:1:2", "[]"),
            ("m:n:jump:m.4.-:1:2", "[]"),
            ("see:counters", "V[] A[] S[] E[] U[] W[am1.-.2,fm3.-,fm4.-] R[0.0.r,1.0.r,2.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("m:n:fail:0:t", "[ntimer/3/200,nsend/4/fill/m3.-/1-2]"),
            ("see:counters", "V[] A[] S[] E[] U[] W[am1.-.2,fm4.-,fm1.-] R[1.0.r,2.0.r,4.0.r] B[3.1] K[] T[] S[] Q-.- n5"),
            ("m:n:ans:1", "[ncommit/5/all/m1.-/1/16]"),
            ("m:n:more:4", "[]"),
            ("see:counters", "V[] A[] S[] E[] U[] W[am1.-.2,fm4.-,fm1.-] R[5.0.c,2.0.r,4.0.r] B[3.1] K[] T[] S[] Q-.- n6"),
            ("m:n:fail:2:def", "[ncommit/6/rejected/definite 400 \"BAD\"]"),
            ("m:n:done:6:m.2.-:-", "[nsend/7/fill/m4.-/1-2]"),
            ("see:counters", "V[] A[] S[] E[] U[] W[am1.-.2,fm1.-,fm2.-] R[5.0.c,4.0.r,7.0.r] B[3.1] K[] T[] S[] Q-.- n8"),
            ("m:n:timer:3", "[]"),
            ("see:counters", "V[] A[] S[] E[] U[] W[am1.-.2,fm1.-,fm2.-] R[5.0.c,4.0.r,7.0.r] B[-.1] K[] T[] S[] Q-.- n8"),
        ],
    },
    Case {
        name: "step2_counters_confirmation_failure_backs_off_and_definite_error_ends_keys",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:n:visible:m.1.-,m.2.-", "[ntimer/0/300,ntimer/1/1000]"),
            ("m:n:timer:1", "[nsend/2/confirm/m1.-,m2.-]"),
            ("see:counters", "V[m1.-,m2.-] A[] S[m1.-,m2.-] E[] U[] W[] R[2.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("m:n:fail:2:t", "[ntimer/3/200]"),
            ("see:counters", "V[m1.-,m2.-] A[] S[m1.-,m2.-] E[] U[] W[cm1.-,cm2.-] R[] B[3.1,3.1] K[] T[] S[] Q-.- n4"),
            ("m:n:timer:3", "[nsend/4/confirm/m1.-,m2.-]"),
            ("m:n:fail:4:def", "[ncommit/5/rejected/definite 400 \"BAD\"]"),
            ("see:counters", "V[m1.-,m2.-] A[] S[m1.-,m2.-] E[m1.-,m2.-] U[] W[] R[5.1.c] B[-.1,-.1] K[] T[] S[] Q-.- n6"),
            ("m:n:done:5:-:-", "[]"),
            ("see:counters", "V[m1.-,m2.-] A[] S[m1.-,m2.-] E[m1.-,m2.-] U[] W[] R[] B[] K[] T[] S[] Q-.- n6"),
            ("m:n:stats:m.1.-:0", "[]"),
            ("m:n:stats:m.2.-:0", "[]"),
            ("see:counters", "V[m1.-,m2.-] A[] S[m1.-,m2.-] E[m1.-,m2.-] U[] W[] R[] B[] K[] T[] S[] Q-.- n6"),
            ("m:n:visible:-", "[]"),
            ("see:counters", "V[] A[] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q-.- n6"),
            ("m:n:visible:m.1.-", "[ntimer/6/300,ntimer/7/1000]"),
            ("see:counters", "V[m1.-] A[m1.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q6.7 n8"),
        ],
    },
    Case {
        name: "step2_counters_reask_delay_and_settle_timers",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:n:visible:m.1.-", "[ntimer/0/300,ntimer/1/1000]"),
            ("m:n:timer:0", "[nsend/2/confirm/m1.-]"),
            ("m:n:ans:2", "[ncommit/3/confirm/m1.-/16]"),
            ("m:n:done:3:-:-", "[]"),
            ("see:counters", "V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[] T[] S[] Q-.- n4"),
            ("m:n:stats:m.1.-:0", "[ntimer/4/1000]"),
            ("m:n:stats:m.1.-:0", "[]"),
            ("m:n:timer:4", "[nsend/5/confirm/m1.-]"),
            ("m:n:ans:5", "[ncommit/6/confirm/m1.-/16]"),
            ("m:n:done:6:-:-", "[]"),
            ("m:n:stats:m.1.-:1", "[ntimer/7/30000]"),
            ("see:counters", "V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[m1.-:1] T[] S[m1.-:7] Q-.- n8"),
            ("m:n:stats:m.1.-:1", "[]"),
            ("m:n:timer:7", "[]"),
            ("see:counters", "V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[] T[] S[] Q-.- n8"),
            ("m:n:stats:m.1.-:0", "[ntimer/8/1000]"),
            ("m:n:stats:m.1.-:1", "[ntimer/9/30000]"),
            ("m:n:timer:99", "[]"),
            ("see:counters", "V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[m1.-:1] T[m1.-:8] S[m1.-:9] Q-.- n10"),
        ],
    },
    Case {
        name: "step2_outbox_limit_merges_wants_and_backs_off_a_failed_slot",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:o:add:locale@g:8:9:0", "[osend/0/localization@g.8.9]"),
            ("m:o:add:keywords@l.5:1:1:0", "[osend/1/emojiKeywords@l5.1.1]"),
            ("m:o:add:consume@p.3:1:2:0", "[osend/2/consumeContents@p3.1.2]"),
            ("m:o:add:consume@p.3:3:4:0", "[]"),
            ("m:o:add:consume@p.3:2:2:0", "[]"),
            ("see:outbox", "n3 W[consumeContents@p3.3.4] R[0:localization@g.8.9:0:r:0,1:emojiKeywords@l5.1.1:0:r:1,2:consumeContents@p3.1.2:0:r:2] B[]"),
            ("m:o:add:consume@p.3:6:7:0", "[]"),
            ("m:o:add:grouped@g:1:1:0", "[]"),
            ("m:o:add:grouped@g:2:2:0", "[]"),
            ("m:o:add:stickers@g:1:1:0", "[]"),
            ("see:outbox", "n3 W[consumeContents@p3.3.7,groupedPeers@g.1.1,groupedPeers@g.2.2,installedStickers@g.1.1] R[0:localization@g.8.9:0:r:0,1:emojiKeywords@l5.1.1:0:r:1,2:consumeContents@p3.1.2:0:r:2] B[]"),
            ("m:o:ans:2", "[ocommit/3/2/applied/consumeContents@p3.1.2/14]"),
            ("m:o:ok:3", "[osend/4/consumeContents@p3.3.7]"),
            ("see:outbox", "n5 W[groupedPeers@g.1.1,groupedPeers@g.2.2,installedStickers@g.1.1] R[0:localization@g.8.9:0:r:0,1:emojiKeywords@l5.1.1:0:r:1,4:consumeContents@p3.3.7:0:r:4] B[]"),
            ("m:o:fail:0:t", "[otimer/5/200,osend/6/groupedPeers@g.1.1]"),
            ("m:o:fail:6:def", "[ocommit/7/6/rejected/groupedPeers@g.1.1/definite 400 \"BAD\"]"),
            ("m:o:ok:7", "[osend/8/groupedPeers@g.2.2]"),
            ("see:outbox", "n9 W[localization@g.8.9,installedStickers@g.1.1] R[1:emojiKeywords@l5.1.1:0:r:1,4:consumeContents@p3.3.7:0:r:4,8:groupedPeers@g.2.2:0:r:8] B[localization@g:5:1]"),
            ("m:o:timer:5", "[]"),
            ("see:outbox", "n9 W[localization@g.8.9,installedStickers@g.1.1] R[1:emojiKeywords@l5.1.1:0:r:1,4:consumeContents@p3.3.7:0:r:4,8:groupedPeers@g.2.2:0:r:8] B[localization@g:-:1]"),
        ],
    },
    Case {
        name: "step2_outbox_delays_cancel_superseded_requests_and_hold_background",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:o:add:pinned@f.0:1:1:0", "[otimer/0/2000]"),
            ("m:o:add:pinned@f.0:2:2:0", "[]"),
            ("m:o:add:drafts@t.5.-:3:3:0", "[otimer/1/2000]"),
            ("m:o:add:log@g:1:1:0", "[otimer/2/30000]"),
            ("see:outbox", "n3 W[pinnedChats@f0.1.2,drafts@t5.-.3.3,appLog@g.1.1] R[] B[appLog@g:2:0,drafts@t5.-:1:0,pinnedChats@f0:0:0]"),
            ("m:o:timer:0", "[osend/3/pinnedChats@f0.1.2]"),
            ("see:outbox", "n4 W[drafts@t5.-.3.3,appLog@g.1.1] R[3:pinnedChats@f0.1.2:0:r:3] B[appLog@g:2:0,drafts@t5.-:1:0,pinnedChats@f0:-:0]"),
            ("m:o:add:pinned@f.0:4:4:0", "[ocancel/3,otimer/4/2000]"),
            ("see:outbox", "n5 W[drafts@t5.-.3.3,appLog@g.1.1,pinnedChats@f0.1.4] R[] B[pinnedChats@f0:4:0,appLog@g:2:0,drafts@t5.-:1:0]"),
            ("m:o:rm:drafts@t.5.-", "[]"),
            ("m:o:timer:1", "[]"),
            ("m:o:timer:2", "[]"),
            ("see:outbox", "n5 W[appLog@g.1.1,pinnedChats@f0.1.4] R[] B[pinnedChats@f0:4:0,appLog@g:-:0]"),
            ("m:o:timer:4", "[osend/5/pinnedChats@f0.1.4]"),
            ("m:o:ans:5", "[ocommit/6/5/applied/pinnedChats@f0.1.4/14]"),
            ("m:o:ok:6", "[osend/7/appLog@g.1.1]"),
            ("see:outbox", "n8 W[] R[7:appLog@g.1.1:0:r:7] B[appLog@g:-:0]"),
        ],
    },
    Case {
        name: "step2_outbox_cancelling_tags_fold_the_running_range",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:o:add:stories@p.1:5:5:0", "[osend/0/viewedStories@p1.5.5]"),
            ("m:o:add:stories@p.1:7:7:0", "[ocancel/0,osend/1/viewedStories@p1.5.7]"),
            ("see:outbox", "n2 W[] R[1:viewedStories@p1.5.7:0:r:1] B[]"),
            ("m:o:add:stories@p.1:6:6:0", "[]"),
            ("m:o:add:filters@g:1:1:0", "[osend/2/chatListFilters@g.1.1]"),
            ("m:o:add:featured@g:1:1:0", "[osend/3/featuredSeen@g.1.1]"),
            ("m:o:add:featured@g:2:2:0", "[ocancel/3,osend/4/featuredSeen@g.1.2]"),
            ("see:outbox", "n5 W[] R[1:viewedStories@p1.5.7:0:r:1,2:chatListFilters@g.1.1:0:r:2,4:featuredSeen@g.1.2:0:r:4] B[]"),
            ("m:o:fail:2:def", "[ocommit/5/2/rejected/chatListFilters@g.1.1/definite 400 \"BAD\"]"),
            ("m:o:ok:5", "[]"),
            ("m:o:fail:4:dup", "[ocommit/6/4/rejected/featuredSeen@g.1.2/definite 406 \"AUTH_KEY_DUPLICATED\"]"),
            ("see:outbox", "n7 W[] R[1:viewedStories@p1.5.7:0:r:1,6:featuredSeen@g.1.2:0:c:4] B[]"),
        ],
    },
    Case {
        name: "step2_outbox_one_pending_sync_queues_and_removal_cancels",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:o:add:gifs@g:1:1:0", "[osend/0/savedGifs@g.1.1]"),
            ("m:o:add:gifs@g:2:2:0", "[]"),
            ("m:o:add:gifs@g:3:3:0", "[]"),
            ("m:o:add:cloud@p.2:1:1:0", "[osend/1/cloudRemove@p2.1.1]"),
            ("m:o:add:saved@g:1:1:0", "[otimer/2/2000]"),
            ("see:outbox", "n3 W[savedGifs@g.2.2,savedGifs@g.3.3,pinnedSavedChats@g.1.1] R[0:savedGifs@g.1.1:0:r:0,1:cloudRemove@p2.1.1:0:r:1] B[pinnedSavedChats@g:2:0]"),
            ("m:o:fail:0:t", "[otimer/3/200]"),
            ("see:outbox", "n4 W[savedGifs@g.1.1,savedGifs@g.2.2,savedGifs@g.3.3,pinnedSavedChats@g.1.1] R[1:cloudRemove@p2.1.1:0:r:1] B[savedGifs@g:3:1,pinnedSavedChats@g:2:0]"),
            ("m:o:rm:gifs@g", "[]"),
            ("see:outbox", "n4 W[pinnedSavedChats@g.1.1] R[1:cloudRemove@p2.1.1:0:r:1] B[pinnedSavedChats@g:2:0]"),
            ("m:o:rm:cloud@p.2", "[ocancel/1]"),
            ("m:o:ok:99", "[]"),
            ("m:o:ans:99", "[]"),
            ("m:o:timer:99", "[]"),
            ("m:o:rm:saved@g", "[]"),
            ("see:outbox", "n4 W[] R[] B[]"),
        ],
    },
    Case {
        name: "step2_outbox_three_slots_bound_distinct_queues",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:o:add:peerstories@p.9:1:1:0", "[osend/0/peerStories@p9.1.1]"),
            ("m:o:add:emoji@g:2:2:0", "[osend/1/installedEmoji@g.2.2]"),
            ("m:o:add:recent@g:3:3:0", "[osend/2/recentStickers@g.3.3]"),
            ("m:o:add:favs@g:4:4:0", "[]"),
            ("m:o:add:masks@g:5:5:0", "[]"),
            ("m:o:add:locale@g:6:6:0", "[]"),
            ("see:outbox", "n3 W[savedStickers@g.4.4,installedMasks@g.5.5,localization@g.6.6] R[0:peerStories@p9.1.1:0:r:0,1:installedEmoji@g.2.2:0:r:1,2:recentStickers@g.3.3:0:r:2] B[]"),
            ("m:o:ans:0", "[ocommit/3/0/applied/peerStories@p9.1.1/14]"),
            ("m:o:ans:0", "[]"),
            ("m:o:ok:3", "[osend/4/savedStickers@g.4.4]"),
            ("m:o:ok:0", "[]"),
            ("see:outbox", "n5 W[installedMasks@g.5.5,localization@g.6.6] R[1:installedEmoji@g.2.2:0:r:1,2:recentStickers@g.3.3:0:r:2,4:savedStickers@g.4.4:0:r:4] B[]"),
        ],
    },
    Case {
        name: "step2_one_keeps_inputs_until_stored_state_and_filters_chat_list_holes",
        config: "main:70:37:100:1000",
        steps: &[
            ("post:1:l:want:0.5.6.7", "[store]"),
            ("post:2:l:want:0.8.9.10", "[]"),
            ("post:3:c:push:4:-:1:-:9", "[]"),
            ("post:4:a:custom:5", "[+]"),
            ("head", "posted.4"),
            ("state", "H01100 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("host:stored:0", "[]"),
            ("state", "H01100 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("host:stored:1:0.8.9.10", "[+]"),
            ("state", "H01101 Q1.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("drain", "[custom/0/5,lsend/0/0.8.9.10]"),
            ("host:stored:1", "[]"),
            ("state", "H01101 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_paces_page_positions_around_the_start",
        config: "main:70:37:100:1000",
        steps: &[
            ("host:commit:5:4=10/-=1=11,6=-=0=-:c:sight:4", "[store]"),
            ("state", "H01100 Q0.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("post:6:a:barrier:1", "[+]"),
            ("host:commit:7:-:a:barrier:2", "[+]"),
            ("host:commit:8:-:r:changed:1.-:3", "[+]"),
            ("state", "H01100 Q1.2.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("head", "posted.6"),
            ("host:stored:1", "[+]"),
            ("drain", "[probe/0,rpush/0/1.-/3]"),
            ("state", "H01101 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_page_commit_observes_positions_before_its_commit",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:commit:5:4=10/-=1=11,6=-=1=-:c:sight:4", "[cread/0/4,cread/1/6]"),
            ("state", "H01101 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("see:channels", "n0 a[] []"),
        ],
    },
    Case {
        name: "step2_one_launch_runs_hold_before_account_and_starts_refresh_once",
        config: "main:70:37:100:1000",
        steps: &[
            ("host:launch", "[+,+]"),
            ("head", "made.priority"),
            ("run", "[hold/background,+,wake/-/100]"),
            ("head", "launched"),
            ("run", "[chain,page/-,poll/0]"),
            ("head", "-"),
            ("host:enable", "[launch/true]"),
            ("host:enable", "[]"),
            ("state", "H11110 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T1.0.1 R0.- O"),
            ("host:launch", "[+]"),
            ("drain", "[]"),
            ("state", "H11110 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T1.0.1 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_extension_ignores_pages_and_has_no_hold",
        config: "ext:70:37:100:1000",
        steps: &[
            ("do:host:launch", "[poll/0]"),
            ("do:host:enable", "[]"),
            ("do:host:page:4=9:0", "[]"),
            ("do:host:chainend:0", "[]"),
            ("do:host:named:4:4=9:1", "[cread/0/4]"),
            ("do:host:owed:5", "[cread/1/5]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O5"),
            ("do:host:foreground", "[]"),
            ("do:host:wake", "[]"),
            ("do:host:conn:1", "[]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O5"),
        ],
    },
    Case {
        name: "step2_one_hold_cap_releases_on_connected_time",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:enable", "[launch/true]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T1.0.1 R0.- O"),
            ("at:1000:10:5:do:host:wake", "[]"),
            ("at:2000:20:40:do:host:wake", "[]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T1.0.1 R0.- O"),
            ("at:3000:30:100:do:host:wake", "[wake/-/-,release/background/true,refresh/false,done/true]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G01.1.[].[] T0.0.1 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_release_offers_every_kept_want_in_order",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:enable", "[launch/true]"),
            ("do:post:1:h:want:preload:1.-.r.10.50.40.-", "[]"),
            ("do:post:2:h:want:view:2.-.r.10.50.40.-", "[hsend/0/2.-.r10-50x40/9/-40/40/51/9/10-50]"),
            ("do:post:3:h:want:preload:1.-.r.10.50.40.-", "[]"),
            ("do:post:4:h:want:preload:3.-.r.10.50.40.-", "[]"),
            ("do:post:5:h:unwant:preload:3.-.r.10.50.40.-", "[]"),
            ("do:post:6:h:unwant:preload:9.-.r.10.50.40.-", "[]"),
            ("do:post:7:r:validate:9.3:4", "[]"),
            ("do:post:8:r:validate:9.3:5", "[]"),
            ("do:post:9:r:validate:9.-:4", "[]"),
            ("do:post:10:r:validate:2.7:4", "[]"),
            ("do:post:11:r:validate:9.1:4", "[]"),
            ("do:post:12:r:validate:9.3:6", "[]"),
            ("do:post:13:f:want:story.8:1:0", "[]"),
            ("do:post:14:f:want:reply.8:1:0", "[]"),
            ("do:post:15:f:want:reply.3:1:0", "[]"),
            ("do:post:16:f:want:message.3:1:0", "[]"),
            ("do:post:17:f:want:topic.1:1:0", "[]"),
            ("do:post:18:f:want:emoji.1:1:0", "[]"),
            ("do:post:19:f:want:reply.3:2:0", "[]"),
            ("do:post:20:f:drop:message.3", "[]"),
            ("do:post:21:o:add:locale@g:1:1:1", "[]"),
            ("do:post:22:o:add:emoji@g:2:2:0", "[]"),
            ("do:post:23:o:add:emoji@g:3:3:1", "[]"),
            ("do:post:24:o:add:log@g:4:4:0", "[]"),
            ("do:post:25:o:add:drafts@t.1.-:5:5:0", "[wake/2000/100]"),
            ("do:post:26:o:add:masks@g:6:6:1", "[]"),
            ("do:post:27:o:rm:masks@g", "[]"),
            ("state", "H11111 Q0.0.0 K1.4.5.4.0.0 PcatchingUp.1.0. G01.1.[].[] T2.1.2 R0.- O"),
            ("do:post:28:p:timer:0", "[release/background/true,H/preload/1.-.r10-50x40,R/2.7,R/9.-,R/9.1,R/9.3,F/reply.3,F/reply.8,F/story.8,F/topic.1,F/emoji.1,O/localization@g.1.1/true,O/installedEmoji@g.2.2/false,O/installedEmoji@g.3.3/true,O/appLog@g.4.4/false,refresh/false,done/true]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G01.1.[].[] T2.1.2 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_account_idle_releases_before_the_cap",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:post:2:h:want:preload:1.-.r.10.50.40.-", "[]"),
            ("do:post:3:r:validate:9.3:4", "[]"),
            ("do:post:4:o:add:stickers@g:7:7:0", "[]"),
            ("do:post:5:o:add:drafts@t.1.-:5:5:0", "[wake/2000/100]"),
            ("state", "H11111 Q0.0.0 K1.1.0.1.0.0 PcatchingUp.1.0. G01.1.[].[] T2.1.2 R0.- O"),
            ("do:post:6:p:idle", "[idle,release/background/false,H/preload/1.-.r10-50x40,R/9.3,O/installedStickers@g.7.7/false,done/false]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 Pidle.0.0. G01.1.[].[] T2.1.2 R0.- O"),
            ("do:post:7:a:timer:9", "[]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 Pidle.0.0. G01.1.[].[] T2.1.2 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_keeps_off_page_channel_resets_until_the_page_or_release",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:page:4=9,6=7:0", "[]"),
            ("do:post:1:c:reset:4,6,20,21:1", "[cread/0/4,cread/1/6]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.2 PcatchingUp.1.1.4.6 G11.1.[4.6].[] T1.0.1 R0.- O"),
            ("do:post:2:a:ans:7:empty:1:1:1", "[]"),
            ("do:host:page:4=9,6=7,21=20:0", "[cread/3/21]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.1 PcatchingUp.1.1.21.4.6 G11.1.[21.4.6].[] T1.0.1 R0.- O"),
            ("do:post:3:p:timer:0", "[release/background/true,cread/2/20,done/true]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.1.21.4.6 G11.1.[21.4.6].[] T1.0.1 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_outbox_flush_fires_only_named_delays",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:post:1:o:add:drafts@t.1.-:1:1:0", "[wake/2000/-]"),
            ("do:post:2:o:add:pinned@f.0:2:2:0", "[]"),
            ("do:post:3:o:add:log@g:3:3:0", "[]"),
            ("do:post:4:o:add:drafts@t.2.-:4:4:0", "[]"),
            ("state", "H01101 Q0.0.0 K0.0.0.1.0.0 PcatchingUp.0.0. G00.0.[].[] T3.3.3 R0.- O"),
            ("do:post:5:o:rm:drafts@t.1.-", "[]"),
            ("do:post:6:o:add:drafts@t.3.-:5:5:0", "[]"),
            ("do:host:flush:drafts@t.2.-,pinned@f.0", "[osend/4/pinnedChats@f0.2.2,osend/5/drafts@t2.-.4.4]"),
            ("state", "H01101 Q0.0.0 K0.0.0.1.0.0 PcatchingUp.0.0. G00.0.[].[] T2.2.4 R0.- O"),
            ("do:host:flush:drafts@t.1.-,drafts@t.3.-", "[wake/-/-,osend/6/drafts@t3.-.5.5]"),
            ("state", "H01101 Q0.0.0 K0.0.0.1.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.4 R0.- O"),
            ("do:host:flush:-", "[]"),
        ],
    },
    Case {
        name: "step2_one_foreground_before_start_keeps_refresh_hold_and_resume_deadline",
        config: "main:70:37:100:1000",
        steps: &[
            ("host:launch", "[+,+]"),
            ("drain", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("at:5:5:5:do:host:enable", "[launch/true]"),
            ("at:1000:50:60:do:host:foreground", "[store]"),
            ("state", "H11110 Q0.1.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T1.0.1 R1.160 O"),
            ("at:1010:60:70:do:host:wake", "[]"),
            ("at:1020:70:170:do:host:wake", "[wake/-/-,release/background/true,refresh/false,done/true]"),
            ("state", "H00110 Q0.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G01.1.[].[] T0.0.1 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_names_reset_channels_on_the_page_and_asks_owed_once",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:page:4=9.1,-=8,6=7,8=3:0", "[]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G11.1.[4.6.8].[] T1.0.1 R0.- O"),
            ("do:host:named:5,5,6,7:5=8.5=0,7=1,9=99=1:1", "[cread/0/5,cread/1/6,cread/2/7]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1.5.6.7 G11.1.[4.5.6.8.7].[5.6.7] T1.0.1 R0.- O"),
            ("do:host:named:7:7=1:1", "[]"),
            ("do:host:named:-:-:1", "[]"),
            ("do:host:named:6,6:-:0", "[]"),
            ("do:host:owed:4,4,11", "[cread/3/4]"),
            ("do:host:owed:11,4", "[]"),
            ("do:host:owed:-", "[]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.1 PcatchingUp.1.1.4.5.6.7 G11.1.[4.5.6.8.7].[5.6.7] T1.0.1 R0.- O4.11"),
        ],
    },
    Case {
        name: "step2_one_foreground_rearms_refresh_timers_by_wall_clock",
        config: "main:70:37:100:2000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:enable", "[launch/true]"),
            ("at:100:0:0:do:post:1:x:launched:0", "[xsend/0/appConfiguration/true,xsend/1/termsOfService/false,xsend/2/appUpdate/false,xsend/3/promoData/false]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T5.0.5 R0.- O"),
            ("at:200:10:10:do:post:2:x:ans:0:5000", "[xsend/5/contactBirthdays/false,wake/10010/100]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T7.0.7 R0.- O"),
            ("at:300:20:20:do:host:foreground", "[wake/9920/100]"),
            ("at:400:30:30:do:host:foreground", "[wake/9830/100]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T7.0.7 R1.130 O"),
            ("at:20000:40:40:do:host:foreground", "[wake/-/100]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T6.0.7 R1.140 O"),
            ("at:19000:41:41:do:host:foreground", "[]"),
            ("at:19001:20000:100041:do:host:wake", "[wake/-/-,release/background/true,refresh/false,done/true]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G01.1.[].[] T0.0.7 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_foreground_after_cap_releases_and_reports_the_next_wake",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:enable", "[launch/true]"),
            ("at:100:0:0:do:post:1:x:launched:0", "[xsend/0/appConfiguration/true,xsend/1/termsOfService/false,xsend/2/appUpdate/false,xsend/3/promoData/false]"),
            ("at:5000:10:200:do:host:foreground", "[wake/-/300,release/background/true,refresh/false,done/true,wake/-/30000]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G01.1.[].[] T4.0.5 R0.- O"),
            ("head", "-"),
            ("at:5001:20:300:do:host:wake", "[]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G01.1.[].[] T4.0.5 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_head_names_posted_and_fired_inputs",
        config: "main:70:37:100:1000",
        steps: &[
            ("host:stored:1", "[]"),
            ("post:5:a:custom:1", "[+]"),
            ("head", "posted.5"),
            ("run", "[custom/0/1]"),
            ("head", "-"),
            ("at:0:2000:0:post:6:o:add:drafts@t.1.-:1:1:0", "[+]"),
            ("run", "[wake/4000/-]"),
            ("head", "-"),
            ("at:0:9000:0:host:wake", "[+,wake/-/-]"),
            ("head", "fired.outbox.0"),
            ("run", "[osend/1/drafts@t1.-.1.1]"),
            ("at:0:9000:0:host:wake", "[]"),
            ("head", "-"),
        ],
    },
    Case {
        name: "step2_one_chain_end_waits_for_the_current_generation",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:enable", "[]"),
            ("do:host:launch", "[launch/true,hold/background,refresh/true,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:page:4=9,6=7:0", "[]"),
            ("do:post:1:a:inputs:0:10.1.20.2:-", "[send/1/diff/10.1.20.2/-]"),
            ("do:post:2:a:ans:1:empty:21:3:5", "[commit/2/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.21.3]"),
            ("do:post:3:a:commit:2:ok:-:0", "[endchain/3/,end/3/false,page/1]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G10.1.[4.6].[] T1.0.1 R0.- O"),
            ("do:host:chainend:0", "[]"),
            ("do:host:chainend:9", "[]"),
            ("do:host:chainend:1", "[chatListCurrent,release/background/false,refresh/false,done/false]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.0.0 PchatListCurrent.0.1. G10.1.[4.6].[] T1.0.1 R0.- O"),
            ("do:post:4:a:ended:3:0", "[idle,account/idle]"),
            ("state", "H00011 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G10.1.[4.6].[] T1.0.1 R0.- O"),
            ("do:post:5:a:push:upts/99/1:61", "[atimer/4/0,wake/0/100]"),
            ("at:0:100:0:do:host:wake", "[wake/-/100,commit/5/batch/any/s61/g/m0/u0/d-/-]"),
            ("at:0:200:0:do:host:wake", "[]"),
            ("state", "H00011 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G10.1.[4.6].[] T1.0.2 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_page_commit_after_start_and_reset_settling",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:page:4=9,6=7:0", "[]"),
            ("do:post:1:c:reset:4:1", "[cread/0/4]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1.4 G11.1.[4.6].[] T1.0.1 R0.- O"),
            ("do:post:2:c:read:0:10/-", "[csend/1/dialog.4]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1.4 G11.1.[4.6].[] T1.0.1 R0.- O"),
            ("do:post:3:c:ans:1:dialog.4:dialog:20:-:-", "[ccommit/2/reset/4/10/-/s8/m0/u0/h-/20/20]"),
            ("do:post:4:c:ok:2", "[resetsended]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G11.1.[4.6].[] T1.0.1 R0.- O"),
            ("do:host:commit:9:4=10/-=1=30,6=-=1=-:c:sight:6", "[cread/3/4,cread/4/6]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1.4.6 G11.1.[4.6].[] T1.0.1 R0.- O"),
            ("do:post:5:c:read:3:20/20", "[csend/5/diff.4.20.37]"),
            ("do:post:6:c:ans:5:diff.4.20.37:fail:t", "[wake/200/100]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1.4.6 G11.1.[4.6].[] T2.0.2 R0.- O"),
            ("at:0:5000:0:do:host:wake", "[wake/-/100,csend/7/diff.4.20.37]"),
        ],
    },
    Case {
        name: "step2_one_holes_keep_chat_list_stale_until_channel_resets_end",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:conn:1", "[]"),
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:post:1:a:inputs:0:-:-", "[send/1/first/50/32]"),
            ("do:post:2:a:ans:1:first:5.5.5.5", "[firstcommit/2/1/5.5.5.5]"),
            ("do:post:3:a:reset:2:5.5.5.5", "[poll/3]"),
            ("do:post:4:a:inputs:3:5.5.5.5:-", "[send/4/diff/5.5.5.5/-]"),
            ("do:post:5:a:ans:4:empty:6:6:1", "[commit/5/diff/5.5.5.5/s1/g/m0/u0/d-/5.5.6.6]"),
            ("do:post:6:a:commit:5:ok:-:0", "[endchain/6/,end/6/false,page/1]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G00.1.[].[] T1.0.1 R0.- O"),
            ("do:host:page:4=9:1", "[]"),
            ("do:post:7:a:ended:6:1", "[]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G10.1.[4].[] T1.0.1 R0.- O"),
            ("do:post:8:a:resets:-", "[idle,release/background/false,done/false,account/idle]"),
            ("state", "H00011 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G10.1.[4].[] T1.0.1 R0.- O"),
            ("do:post:9:a:launched", "[chain,catchingUp,hold/background,account/catchingUp,poll/7]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G11.2.[4].[] T2.0.2 R0.- O"),
            ("do:post:10:a:custom:5", "[]"),
            ("do:post:11:o:add:emoji@g:1:1:0", "[]"),
            ("do:post:12:o:add:masks@g:1:1:0", "[]"),
            ("do:post:13:o:rm:emoji@g", "[]"),
            ("state", "H11111 Q0.0.0 K0.0.0.1.0.0 PcatchingUp.1.1. G11.2.[4].[] T2.0.2 R0.- O"),
            ("at:0:0:500:do:host:wake", "[wake/-/-,release/background/true,O/installedMasks@g.1.1/false,done/true]"),
            ("do:post:14:o:add:stickers@g:1:1:0", "[]"),
            ("do:post:15:o:add:emoji@g:2:2:0", "[]"),
            ("do:post:16:o:rm:emoji@g", "[]"),
            ("state", "H00111 Q0.0.0 K0.0.0.0.1.0 PcatchingUp.0.1. G11.2.[4].[] T0.0.2 R0.- O"),
            ("do:post:17:a:inputs:7:5.5.6.6:-", "[send/8/diff/5.5.6.6/-]"),
            ("do:post:18:a:ans:8:empty:7:7:1", "[commit/9/diff/5.5.6.6/s1/g/m0/u0/d-/5.5.7.7]"),
            ("do:post:19:a:commit:9:ok:-:0", "[endchain/10/,end/10/false,page/2]"),
            ("do:post:20:a:ended:10:0", "[idle,account/idle,O/installedStickers@g.1.1/false,custom/11/5]"),
            ("state", "H00011 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G10.2.[4].[] T0.0.2 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_private_reset_off_page_settles_while_held",
        config: "main:70:37:100:1000",
        steps: &[
            ("do:host:stored:1", "[]"),
            ("do:host:launch", "[hold/background,wake/-/100,chain,page/-,poll/0]"),
            ("do:host:page:-:0", "[]"),
            ("do:post:1:a:inputs:0:10.1.20.2:-", "[send/1/diff/10.1.20.2/-]"),
            ("do:post:2:a:ans:1:empty:21:3:5", "[commit/2/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.21.3]"),
            ("do:post:3:a:commit:2:ok:-:0", "[endchain/3/,end/3/false,page/1]"),
            ("do:post:4:c:reset:4:1", "[]"),
            ("do:post:5:a:ended:3:1", "[]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.1 PcatchingUp.1.1. G10.1.[].[] T1.0.1 R0.- O"),
            ("do:post:6:c:read:0:-", "[csend/1/dialog.4]"),
            ("do:post:7:c:ans:1:dialog.4:private", "[resetsended]"),
            ("state", "H11111 Q0.0.0 K0.0.0.0.0.1 PcatchingUp.1.1. G10.1.[].[] T1.0.1 R0.- O"),
        ],
    },
    Case {
        name: "step2_account_sequencing_helpers_classify_spans_by_value_and_hole",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:applySpan:5.1:e.1", "5/2/01/[edit1@-#1]/[3]"),
            ("call:*:account:start:4:9", "4/9/00/[]/[]"),
            ("call:*:account:ptsStep:10:2:0:m.11.1.4", "11/2/01/[new4@11-1#11]/[4]"),
            ("call:*:account:ptsStep:10:2:0:w.9.1", "10/2/00/[web@9-1#9]/[]"),
            ("call:*:account:ptsStep:10:2:0:d.9.1.3", "10/2/00/[]/[]"),
            ("call:*:account:ptsStep:10:2:0:m.14.1.5", "10/2/10/[]/[]"),
            ("call:*:account:ptsStep:10:2:1:m.11.1.4", "10/2/10/[]/[]"),
            ("call:*:account:qtsStep:10:2:0:m.11.1.4", "11/2/01/[new4@11-1#11]/[4]"),
            ("call:*:account:qtsStep:10:2:0:w.9.1", "10/2/00/[]/[]"),
            ("call:*:account:qtsStep:10:2:0:m.14.1.5", "10/2/10/[]/[]"),
            ("call:*:account:seqStep:10:2:0:m.11.1.4", "11/77/01/[new4@11-1#11]/[4]"),
            ("call:*:account:seqStep:10:2:0:w.9.1", "10/2/00/[]/[]"),
            ("call:*:account:seqStep:10:2:0:m.14.1.5", "10/2/10/[]/[]"),
            ("call:*:account:startSigned:2147483648:5:1", "2147483648/5/10/[]/[]"),
            ("call:*:account:startSigned:2147483647:5:1", "2147483647/5/00/[]/[]"),
            ("call:*:account:startSigned:2147483648:5:0", "2147483648/5/00/[]/[]"),
            ("call:*:account:spannedOf:9:m.11.1.4", "11-1:new4@11-1#11:9"),
            ("call:*:account:spannedOf:9:e.1", ""),
            ("call:*:account:kept:-", ""),
            ("call:*:account:kept:w.9.1", "web@9-1#9"),
            ("call:*:account:kept:d.9.1.3", ""),
            ("call:*:account:bySpanEnd:3:4", "true"),
            ("call:*:account:bySpanEnd:4:4", "true"),
            ("call:*:account:bySpanEnd:5:4", "false"),
        ],
    },
    Case {
        name: "step2_account_group_projections_keep_each_kind_and_sort_by_end_or_date",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:groups:pts/m.12.1.4+e.1,qts/d.5.1.2,seq/3/1/50/e.2,date/40/e.3,upts/11/1,date/30/e.4,reset", "P[12-1:new4@12-1#12:1] Q[] C[] D[] P[] Q[5-1:delete2@5-1#5:2] C[] D[] P[] Q[] C[3-1:50:edit2@-#2:3] D[] P[] Q[] C[] D[40:edit3@-#3:4] P[11-1:-:5] Q[] C[] D[] P[] Q[] C[] D[30:edit4@-#4:4] P[] Q[] C[] D[] p[11-1:-:5,12-1:new4@12-1#12:1] q[5-1:delete2@5-1#5:2] c[3-1:50:edit2@-#2:3] d[30:edit4@-#4:4,40:edit3@-#3:4] u[edit4@-#4,edit3@-#3] m[4.4] f30"),
            ("call:*:account:groups:-", " p[] q[] c[] d[] u[] m[] f-"),
            ("call:*:account:sequence:10.4.20.2:pts/m.12.1.4,upts/11/1,qts/d.5.1.2,seq/3/1/50/e.2,date/40/e.3", "[new4@12-1#12,delete2@5-1#5,edit2@-#2,edit3@-#3] m[5.1.2.3.4] d40 12.5.50.3 100 apply"),
            ("call:*:account:sequence:10.4.20.2:upts/14/1", "[] m[] d- 10.4.20.2 010 awaitGap"),
            ("call:*:account:sequence:10.4.20.2:upts/11/1,reset", "[] m[5] d- 11.4.20.2 101 poll"),
            ("call:*:account:batchPlan:10.4.20.2:upts/11/1,date/40/e.3:7,8", "commit/0/batch/10.4.20.2/s7.8/g5.4/m0/u1/d40/11.4.20.2"),
            ("call:*:account:batchPlan:10.4.20.2:upts/14/1:7", "commit/0/batch/any/s7/g/m0/u0/d-/-"),
        ],
    },
    Case {
        name: "step2_account_difference_plans_and_answer_predicates",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:differencePlan:10.1.20.2:empty:30:4:5", "commit/0/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.30.4"),
            ("call:*:account:differencePlan:10.1.20.2:diff:11.1.21.3:6:1.2.3:e.1", "commit/0/diff/10.1.20.2/s6/g/m1/u1/d-/11.1.21.3"),
            ("call:*:account:differencePlan:10.1.20.2:slice:12.1.22.4:7:-:-", "commit/0/diff/10.1.20.2/s7/g/m0/u0/d-/12.1.22.4"),
            ("call:*:account:differencePlan:10.1.20.2:long:9", "-"),
            ("call:*:account:differencePlan:10.1.20.2:first:11.1.21.3", "-"),
            ("call:*:account:differencePlan:10.1.20.2:fail:t", "-"),
            ("call:*:account:extensionPlan:10.1.20.2:empty:30:4:5", "commit/0/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.20.2"),
            ("call:*:account:extensionPlan:10.1.20.2:diff:11.1.21.3:6:1.2.3:e.1", "commit/0/diff/10.1.20.2/s6/g/m1/u1/d-/11.1.20.2"),
            ("call:*:account:extensionPlan:10.1.20.2:long:9", "-"),
            ("call:*:account:isSlice:slice:12.1.22.4:7:-:-", "true"),
            ("call:*:account:isSlice:diff:11.1.21.3:6:-:-", "false"),
            ("call:*:account:isDuplicate:fail:dup", "true"),
            ("call:*:account:isDuplicate:fail:def", "false"),
            ("call:*:account:isDuplicate:fail:t", "false"),
            ("call:*:account:isDuplicate:long:9", "false"),
            ("call:*:account:retryDelay:0", "0"),
            ("call:*:account:retryDelay:3", "600"),
            ("call:*:account:retryDelay:25", "5000"),
            ("call:*:account:retryDelay:100", "5000"),
            ("call:*:account:initial:70", "catchingUp - r0 - n0 []"),
        ],
    },
    Case {
        name: "step2_account_entry_classes_and_running_tokens",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:entry:process_pts/e.1_7", "10000 s[] i[] e[] d0 t-"),
            ("call:*:account:entry:prebuilt_4", "01000 s[] i[] e[] d0 t-"),
            ("call:*:account:entry:events_5", "00101 s[] i[] e[] d1 t-"),
            ("call:*:account:entry:custom_3", "00010 s[] i[] e[] d0 t-"),
            ("call:*:account:entry:barrier_1,2_9", "00000 s[1.2] i[9] e[] d0 t-"),
            ("call:*:account:entry:fetch_5,6", "00000 s[] i[] e[5.6] d0 t-"),
            ("call:*:account:entry:batch_pts/e.1_7", "00000 s[] i[] e[] d0 t-"),
            ("call:*:account:entry:gapwait", "00000 s[] i[] e[] d0 t-"),
            ("call:*:account:entry:process_pts/e.1_7~commit.3", "00001 s[] i[] e[] d0 t3"),
            ("call:*:account:entry:prebuilt_4~commit.3", "00001 s[] i[] e[] d0 t3"),
            ("call:*:account:entry:events_5~dispatch.2", "00001 s[] i[] e[] d1 t2"),
            ("call:*:account:entry:custom_3~custom.8", "00001 s[] i[] e[] d0 t8"),
            ("call:*:account:entry:barrier_1_9~probe.4", "00001 s[] i[] e[] d0 t4"),
            ("call:*:account:entry:gapwait~read.11", "00001 s[] i[] e[] d0 t11"),
            ("call:*:account:entry:gapwait~timer.12", "00001 s[] i[] e[] d0 t12"),
            ("call:*:account:entry:gapwait~request.13", "00001 s[] i[] e[] d0 t13"),
            ("call:*:account:entry:gapwait~retry.14", "00001 s[] i[] e[] d0 t14"),
            ("call:*:account:entry:gapwait~resetwait.15", "00001 s[] i[] e[] d0 t15"),
            ("call:*:account:entry:gapwait~reset.16", "00001 s[] i[] e[] d0 t16"),
            ("call:*:account:entry:gapwait~first.17", "00001 s[] i[] e[] d0 t17"),
            ("call:*:account:entry:gapwait~end.18", "00001 s[] i[] e[] d0 t18"),
        ],
    },
    Case {
        name: "step2_account_queue_placement_helpers",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:withIncoming:7,8:barrier_1_9", "barrier(1/9.7.8)"),
            ("call:*:account:withIncoming:7:gapwait", "gap"),
            ("call:*:account:withoutSubscriber:1:barrier_1,2,1_9", "barrier(2.1/9)"),
            ("call:*:account:withoutSubscriber:3:barrier_1,2_9", "barrier(1.2/9)"),
            ("call:*:account:withoutSubscriber:1:events_1", "events(1)"),
            ("call:*:account:mergedBarrier:barrier_1_9,gapwait,barrier_2_-", "barrier(1.2/9)"),
            ("call:*:account:mergedBarrier:barrier_1_9~probe.1,gapwait", ""),
            ("call:*:account:mergedBarrier:barrier_-_6", "barrier(/6)"),
            ("call:*:account:mergedBarrier:-", ""),
            ("call:*:account:insertBefore:events_5:gapwait~timer.1,events_1,gapwait", "gap@timer1,events(1),events(5),gap"),
            ("call:*:account:insertBefore:events_5:gapwait", "events(5),gap"),
            ("call:*:account:insertBefore:events_5:-", "events(5)"),
            ("call:*:account:joinBarrier:7:gapwait,barrier_1_9,barrier_2_-", "gap,barrier(1.7/9),barrier(2/)"),
            ("call:*:account:joinBarrier:7:gapwait", "-"),
            ("call:*:account:absorb:-:pts/e.1:4", "batch(1/4)"),
            ("call:*:account:absorb:batch_pts/e.1_7:pts/e.2:4", "batch(2/7.4)"),
            ("call:*:account:absorb:gapwait:pts/e.2:4", "gap"),
            ("call:*:account:absorb:fetch_-:pts/e.2:4", "fetch(),batch(1/4)"),
            ("call:*:account:absorb:custom_1,batch_pts/e.1_7:pts/e.2:4", "custom(1),batch(2/7.4)"),
        ],
    },
    Case {
        name: "step2_account_head_building_blocks_move_one_token_each",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:none", "[] catchingUp - r0 - n0 []"),
            ("call:*:account:runHead:probe.4", "[] catchingUp - r0 - n0 []"),
            ("call:*:account:startPlain", "[] catchingUp - r0 - n0 []"),
            ("call:*:account:bump", "[] catchingUp - r0 - n1 []"),
            ("call:*:account:append:custom:3", "[] catchingUp - r0 - n1 [custom(3)]"),
            ("call:*:account:pushFront:events:5", "[] catchingUp - r0 - n1 [events(5),custom(3)]"),
            ("call:*:account:runHead:probe.4", "[] catchingUp - r0 - n1 [events(5)@probe4,custom(3)]"),
            ("call:*:account:insertEvents:7", "[] catchingUp - r0 - n1 [events(5)@probe4,events(7),custom(3)]"),
            ("call:*:account:insertEvents:-", "[] catchingUp - r0 - n1 [events(5)@probe4,events(7),custom(3)]"),
            ("call:*:account:queries:4", "1 rest[events(7),custom(3)] op[events(5)] ev[] t1"),
            ("call:*:account:queries:5", "0 rest[events(7),custom(3)] op[events(5)] ev[] t1"),
            ("call:*:account:pop", "[] catchingUp - r0 - n1 [events(7),custom(3)]"),
            ("call:*:account:startPlain", "[dispatch/1/7] catchingUp - r0 - n2 [events(7)@dispatch1,custom(3)]"),
            ("call:*:account:startPlain", "[] catchingUp - r0 - n2 [events(7)@dispatch1,custom(3)]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n2 [custom(3)]"),
            ("call:*:account:startPlain", "[custom/2/3] catchingUp - r0 - n3 [custom(3)@custom2]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n3 []"),
            ("call:*:account:append:gapwait", "[] catchingUp - r0 - n3 [gap]"),
            ("call:*:account:startPlain", "[atimer/3/70] catchingUp - r0 - n4 [gap@timer3]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n4 []"),
            ("call:*:account:append:batch:pts/e.1:9", "[] catchingUp - r0 - n4 [batch(1/9)]"),
            ("call:*:account:startPlain", "[atimer/4/0] catchingUp - r0 - n5 [batch(1/9)@timer4]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n5 []"),
            ("call:*:account:append:process:pts/m.11.1.4:9", "[] catchingUp - r0 - n5 [process(1/9)]"),
            ("call:*:account:startPlain", "[poll/5] catchingUp - r0 - n6 [fetch()@read5]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n6 []"),
            ("call:*:account:append:prebuilt:8", "[] catchingUp - r0 - n6 [prebuilt(8)]"),
            ("call:*:account:startPlain", "[replay/6/8] catchingUp - r0 - n7 [prebuilt(8)@commit6]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n7 []"),
            ("call:*:account:append:barrier:1:-", "[] catchingUp - r0 - n7 [barrier(1/)]"),
            ("call:*:account:startPlain", "[] catchingUp - r0 - n7 [barrier(1/)]"),
            ("call:*:account:headStart", "[probe/7] catchingUp - r0 - n8 [barrier(1/)@probe7]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n8 []"),
            ("call:*:account:append:barrier:2:-", "[] catchingUp - r0 - n8 [barrier(2/)]"),
            ("call:*:account:append:custom:4", "[] catchingUp - r0 - n8 [barrier(2/),custom(4)]"),
            ("call:*:account:headStart", "[custom/8/4] catchingUp - r0 - n9 [custom(4)@custom8,barrier(2/)]"),
            ("call:*:account:andThen", "[probe/40] catchingUp - r0 - n9 [custom(4)@custom8,barrier(2/)]"),
        ],
    },
    Case {
        name: "step2_account_effects_for_the_head_and_cycle_ends",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:append:fetch:6", "[] catchingUp - r0 - n0 [fetch(6)]"),
            ("call:*:account:queries:0", "0 rest[] op[fetch(6)] ev[6] t0"),
            ("call:*:account:timerForHead:33", "[atimer/0/33] catchingUp - r0 - n1 [fetch(6)@timer0]"),
            ("call:*:account:sendForHead:2", "[send/1/first/50/32] catchingUp - r0 - n2 [fetch(6)@request1.2]"),
            ("call:*:account:retryForHead:3", "[atimer/2/600] catchingUp - r0 - n3 [fetch(6)@retry2.3]"),
            ("call:*:account:effectForHead:custom.9", "[probe/41] catchingUp - r0 - n4 [fetch(6)@custom9]"),
            ("call:*:account:commitForHead", "[commit/4/batch/any/s6/g/m0/u0/d-/-] catchingUp - r0 - n5 [fetch(6)@commit4]"),
            ("call:*:account:endChain:5", "[endchain/5/5] catchingUp - r0 - n6 [fetch(6)@end5(5)]"),
            ("call:*:account:finish:5", "[account/idle] idle - r0 - n6 [fetch(6)@end5(5),events(5)]"),
            ("call:*:account:runPoll", "[account/catchingUp,poll/6] catchingUp - r0 - n7 [fetch(6)@read6,events(5)]"),
            ("call:*:account:runPoll", "[poll/7] catchingUp - r0 - n8 [fetch(6)@read7,events(5)]"),
            ("call:*:account:restart:6", "[] catchingUp - r0 - n8 [fetch(6)@read7,fetch(),events(5),events(6)]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n8 [fetch(),events(5),events(6)]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n8 [events(5),events(6)]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n8 [events(6)]"),
            ("call:*:account:pop", "[] catchingUp - r0 - n8 []"),
            ("call:*:account:append:fetch:6", "[] catchingUp - r0 - n8 [fetch(6)]"),
            ("call:*:account:endChain:5", "[endchain/8/5] catchingUp - r0 - n9 [fetch(6)@end8(5)]"),
            ("call:*:account:onChainEnded:1", "[dispatch/9/5] catchingUp - r0 awaiting n10 [events(5)@dispatch9]"),
            ("call:*:account:onChannelResetsEnded:8", "[account/idle] idle - r0 - n10 [events(5)@dispatch9,events(8)]"),
            ("call:*:account:append:fetch:6", "[] idle - r0 - n10 [events(5)@dispatch9,events(8),fetch(6)]"),
            ("call:*:account:endChain:2", "[endchain/10/2] idle - r0 - n11 [events(5)@end10(2),events(8),fetch(6)]"),
            ("call:*:account:onChainEnded:0", "[account/idle,dispatch/11/8] idle - r0 - n12 [events(8)@dispatch11,events(2),fetch(6)]"),
        ],
    },
    Case {
        name: "step2_account_difference_chain_through_direct_handlers",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:launched", "[poll/0]"),
            ("call:*:account:onTimer", "[] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:onAnswered:empty:30:4:5", "[] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:onResetDone:-", "[] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:onCommitted:ok:9:0", "[] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:onDispatched:9", "[] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:onCustomDone", "[] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:onProbed", "[] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:onChainEnded:1", "[] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:onPollInputs:10.1.20.2:-", "[send/1/diff/10.1.20.2/-] catchingUp 10.1.20.2 r0 - n2 [fetch()@request1.0]"),
            ("call:*:account:onPollInputs:10.1.20.2:-", "[] catchingUp 10.1.20.2 r0 - n2 [fetch()@request1.0]"),
            ("call:*:account:onDifferenceAnswer:10.1.20.2:100:2:fail:t", "[atimer/2/600] catchingUp 10.1.20.2 r0 - n3 [fetch()@retry2.3]"),
            ("call:*:account:onTimer", "[send/3/diff/10.1.20.2/100] catchingUp 10.1.20.2 r0 - n4 [fetch()@request3.3]"),
            ("call:*:account:onAnswered:empty:30:4:5", "[commit/4/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.30.4] catchingUp 10.1.20.2 r0 - n5 [fetch()@commit4]"),
            ("call:*:account:onCommitted:ok:9:0", "[endchain/5/9] catchingUp 10.1.30.4 r0 - n6 [fetch()@end5(9)]"),
            ("call:*:account:onChannelResetsEnded:-", "[] catchingUp 10.1.30.4 r0 early- n6 [fetch()@end5(9)]"),
            ("call:*:account:onChainEnded:1", "[account/idle,dispatch/6/9] idle 10.1.30.4 r0 - n7 [events(9)@dispatch6]"),
            ("call:*:account:onDispatched:7", "[] idle 10.1.30.4 r0 - n7 []"),
            ("call:*:account:onChannelResetsEnded:8", "[] idle 10.1.30.4 r0 - n7 []"),
            ("call:*:account:onChannelResetsEnded:8", "[] idle 10.1.30.4 r0 - n7 []"),
        ],
    },
    Case {
        name: "step2_account_reset_and_first_launch_handlers",
        config: "main:70:37:100:1000",
        steps: &[
            ("m:a:launched", "[poll/0]"),
            ("call:*:account:onPollInputs:-:-", "[send/1/first/50/32] catchingUp - r0 - n2 [fetch()@request1.0]"),
            ("call:*:account:onFirstPageAnswer:1:0:fail:t", "[atimer/2/200] catchingUp - r0 - n3 [fetch()@retry2.1]"),
            ("call:*:account:onFirstPageAnswer:1:1:first:10.1.20.2", "[firstcommit/3/1/10.1.20.2] catchingUp - r0 - n4 [fetch()@first3.1.1]"),
            ("call:*:account:onResetDone:-", "[atimer/4/400] catchingUp - r0 - n5 [fetch()@retry4.2]"),
            ("call:*:account:onFirstLaunchCommitDone:-:3", "[atimer/5/800] catchingUp - r0 - n6 [fetch()@retry5.4]"),
            ("call:*:account:onFirstLaunchCommitDone:10.1.20.2:0", "[poll/6] catchingUp 10.1.20.2 r0 - n7 [fetch()@read6]"),
            ("call:*:account:onTooLong:12", "[waitreset/7/1] catchingUp 10.1.20.2 r1 - n8 [fetch()@resetwait7.12]"),
            ("call:*:account:onTimer", "[resetacct/8/12] catchingUp 10.1.20.2 r1 - n9 [fetch()@reset8.12]"),
            ("call:*:account:onResetDone:11.1.21.3", "[poll/9] catchingUp 11.1.21.3 r1 - n10 [fetch()@read9]"),
            ("call:*:account:onTooLong:13", "[waitreset/10/2] catchingUp 11.1.21.3 r2 - n11 [fetch()@resetwait10.13]"),
            ("call:*:account:onDifferenceAnswer:10.1.20.2:-:0:long:14", "[waitreset/11/3] catchingUp 11.1.21.3 r3 - n12 [fetch()@resetwait11.14]"),
            ("call:*:account:onDifferenceAnswer:10.1.20.2:-:0:fail:dup", "[endchain/12/] catchingUp 11.1.21.3 r0 - n13 [fetch()@end12()]"),
            ("call:*:account:onDifferenceAnswer:10.1.20.2:-:0:first:1.1.1.1", "[atimer/13/200] catchingUp 11.1.21.3 r0 - n14 [fetch()@retry13.1]"),
        ],
    },
    Case {
        name: "step2_account_commit_outcomes_by_direct_handlers",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:append:fetch:6", "[] catchingUp - r0 - n0 [fetch(6)]"),
            ("call:*:account:onNotWritten:batch:1.2.3.4", "[poll/0] catchingUp 1.2.3.4 r0 - n1 [fetch()@read0]"),
            ("call:*:account:onNotWritten:diff:-", "[poll/1] catchingUp - r0 - n2 [fetch()@read1,events(8)]"),
            ("call:*:account:onNotWritten:prebuilt:2.2.2.2", "[dispatch/2/8] catchingUp 2.2.2.2 r0 - n3 [events(8)@dispatch2]"),
            ("call:*:account:onApplied:batch:-:0", "[] catchingUp 5.6.7.8 r0 - n3 []"),
            ("call:*:account:onApplied:batch:4:1", "[poll/3] catchingUp 5.6.7.8 r0 - n4 [fetch()@read3,events(4)]"),
            ("call:*:account:onApplied:gap:-:0", "[dispatch/4/4] catchingUp 5.6.7.8 r0 - n5 [events(4)@dispatch4,gap]"),
            ("call:*:account:onApplied:diff:4:0", "[endchain/5/8.4] catchingUp 1.2.3.4 r0 - n6 [events(4)@end5(8.4),gap]"),
            ("call:*:account:onApplied:slice:4:0", "[poll/6] catchingUp 1.2.3.4 r0 - n7 [fetch(8.4)@read6,gap]"),
            ("call:*:account:onApplied:prebuilt:3:0", "[dispatch/7/3] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,gap]"),
            ("call:*:account:afterBatch:apply", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,gap]"),
            ("call:*:account:afterBatch:awaitGap", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,gap,gap]"),
            ("call:*:account:afterBatch:poll", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,fetch()]"),
            ("call:*:account:onCommitted:no:-", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,fetch()]"),
            ("call:*:account:onCommitted:gone", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,fetch()]"),
            ("call:*:account:onPushed:pts/e.1:4", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,fetch(),batch(1/4)]"),
            ("call:*:account:onBarrierAdded:1", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,fetch(),batch(1/4),barrier(1/)]"),
            ("call:*:account:onBarrierAdded:2", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,fetch(),batch(1/4),barrier(1.2/)]"),
            ("call:*:account:onChainEnded:0", "[] catchingUp 1.2.3.4 r0 - n8 [events(3)@dispatch7,fetch(),batch(1/4),barrier(1.2/)]"),
        ],
    },
    Case {
        name: "step2_account_custom_barrier_and_probe_handlers",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:account:onBarrierAdded:1", "[probe/0] catchingUp - r0 - n1 [barrier(1/)@probe0]"),
            ("call:*:account:onBarrierAdded:2", "[] catchingUp - r0 - n1 [barrier(1.2/)@probe0]"),
            ("call:*:account:onProbed", "[passed/1.2/] catchingUp - r0 - n1 []"),
            ("call:*:account:append:custom:5", "[] catchingUp - r0 - n1 [custom(5)]"),
            ("call:*:account:startPlain", "[custom/1/5] catchingUp - r0 - n2 [custom(5)@custom1]"),
            ("call:*:account:onBarrierAdded:3", "[] catchingUp - r0 - n2 [custom(5)@custom1,barrier(3/)]"),
            ("call:*:account:onCustomDone", "[probe/2] catchingUp - r0 - n3 [barrier(3/)@probe2]"),
            ("call:*:account:append:custom:6", "[] catchingUp - r0 - n3 [barrier(3/)@probe2,custom(6)]"),
            ("call:*:account:onProbed", "[custom/3/6] catchingUp - r0 - n4 [custom(6)@custom3,barrier(3/)]"),
            ("call:*:account:onCustomDone", "[probe/4] catchingUp - r0 - n5 [barrier(3/)@probe4]"),
            ("call:*:account:onProbed", "[passed/3/] catchingUp - r0 - n5 []"),
        ],
    },
    Case {
        name: "step2_account_extension_handlers_end_the_poll_without_events",
        config: "ext:70:37:100:1000",
        steps: &[
            ("call:*:account:extensionOnPollInputs:10.1.20.2:-", "[] catchingUp - r0 - n0 []"),
            ("call:*:account:extensionOnDifferenceAnswer:10.1.20.2:-:0:long:5", "[account/idle] idle - r0 - n0 []"),
            ("call:*:account:extensionOnAnswered:empty:30:4:5", "[] idle - r0 - n0 []"),
            ("call:*:account:extensionOnCommitted:gone", "[] idle - r0 - n0 []"),
            ("m:a:launched", "[account/catchingUp,poll/0]"),
            ("call:*:account:extensionOnPollInputs:-:-", "[account/idle] idle - r0 - n1 []"),
            ("call:*:account:extensionEnd", "[account/idle] idle - r0 - n1 []"),
            ("m:a:launched", "[account/catchingUp,poll/1]"),
            ("call:*:account:extensionOnPollInputs:10.1.20.2:-", "[send/2/diff/10.1.20.2/-] catchingUp 10.1.20.2 r0 - n3 [fetch()@request2.0]"),
            ("call:*:account:extensionOnDifferenceAnswer:10.1.20.2:100:0:fail:t", "[atimer/3/200] catchingUp 10.1.20.2 r0 - n4 [fetch()@retry3.1]"),
            ("call:*:account:onTimer", "[send/4/diff/10.1.20.2/100] catchingUp 10.1.20.2 r0 - n5 [fetch()@request4.1]"),
            ("call:*:account:extensionOnDifferenceAnswer:10.1.20.2:-:0:empty:30:4:5", "[commit/5/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.20.2] catchingUp 10.1.20.2 r0 - n6 [fetch()@commit5]"),
            ("call:*:account:extensionOnCommitted:ok:9:0", "[account/idle] idle 10.1.20.2 r0 - n6 []"),
            ("m:a:launched", "[account/catchingUp,poll/6]"),
            ("call:*:account:onPollInputs:-:-", "[send/7/first/50/32] catchingUp - r0 - n8 [fetch()@request7.0]"),
            ("call:*:account:extensionOnAnswered:first:1.1.1.1", "[account/idle] idle - r0 - n8 []"),
            ("m:a:launched", "[account/catchingUp,poll/8]"),
            ("call:*:account:onPollInputs:10.1.20.2:-", "[send/9/diff/10.1.20.2/-] catchingUp 10.1.20.2 r0 - n10 [fetch()@request9.0]"),
            ("call:*:account:extensionOnDifferenceAnswer:10.1.20.2:-:0:slice:12.1.22.4:7:-:-", "[commit/10/diff/10.1.20.2/s7/g/m0/u0/d-/12.1.20.2] catchingUp 10.1.20.2 r0 - n11 [fetch()@commit10]"),
            ("call:*:account:extensionOnCommitted:ok:-:0", "[poll/11] catchingUp 12.1.20.2 r0 - n12 [fetch()@read11]"),
            ("call:*:account:onPollInputs:12.1.22.4:-", "[send/12/diff/12.1.22.4/-] catchingUp 12.1.22.4 r0 - n13 [fetch()@request12.0]"),
            ("call:*:account:extensionOnAnswered:fail:dup", "[account/idle] idle 12.1.22.4 r0 - n13 []"),
            ("m:a:launched", "[account/catchingUp,poll/13]"),
            ("call:*:account:onPollInputs:10.1.20.2:-", "[send/14/diff/10.1.20.2/-] catchingUp 10.1.20.2 r0 - n15 [fetch()@request14.0]"),
            ("call:*:account:extensionOnAnswered:empty:30:4:5", "[commit/15/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.20.2] catchingUp 10.1.20.2 r0 - n16 [fetch()@commit15]"),
            ("call:*:account:extensionOnCommitted:no:3.3.3.3", "[poll/16] catchingUp 3.3.3.3 r0 - n17 [fetch()@read16]"),
            ("call:*:account:onPollInputs:10.1.20.2:-", "[send/17/diff/10.1.20.2/-] catchingUp 10.1.20.2 r0 - n18 [fetch()@request17.0]"),
            ("call:*:account:extensionOnAnswered:empty:30:4:5", "[commit/18/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.20.2] catchingUp 10.1.20.2 r0 - n19 [fetch()@commit18]"),
            ("call:*:account:extensionOnCommitted:gone", "[poll/19] catchingUp 10.1.20.2 r0 - n20 [fetch()@read19]"),
            ("call:*:account:append:prebuilt:4", "[] catchingUp 10.1.20.2 r0 - n20 [fetch()@read19,prebuilt(4)]"),
            ("call:*:account:pop", "[] catchingUp 10.1.20.2 r0 - n20 [prebuilt(4)]"),
            ("call:*:account:startPlain", "[replay/20/4] catchingUp 10.1.20.2 r0 - n21 [prebuilt(4)@commit20]"),
            ("call:*:account:extensionOnCommitted:ok:3:0", "[dispatch/21/3] catchingUp 10.1.20.2 r0 - n22 [events(3)@dispatch21]"),
        ],
    },
    Case {
        name: "step2_account_policy_entry_points_dispatch_by_kind",
        config: "ext:70:37:100:1000",
        steps: &[
            ("call:*:account:stepByPolicy:launched", "[poll/0] catchingUp - r0 - n1 [fetch()@read0]"),
            ("call:*:account:stepByPolicy:inputs:0:-:-", "[account/idle] idle - r0 - n1 []"),
            ("call:*:account:stepByPolicy:store:5.5.5.5", "[] idle 5.5.5.5 r0 - n1 []"),
            ("call:*:account:stepExtension:launched", "[account/catchingUp,poll/1] catchingUp 5.5.5.5 r0 - n2 [fetch()@read1]"),
            ("call:*:account:stepExtension:inputs:1:10.1.20.2:-", "[send/2/diff/10.1.20.2/-] catchingUp 10.1.20.2 r0 - n3 [fetch()@request2.0]"),
            ("call:*:account:stepExtension:ans:2:empty:30:4:5", "[commit/3/diff/10.1.20.2/s5/g/m0/u0/d-/10.1.20.2] catchingUp 10.1.20.2 r0 - n4 [fetch()@commit3]"),
            ("call:*:account:stepExtension:commit:3:ok:-:0", "[account/idle] idle 10.1.20.2 r0 - n4 []"),
            ("call:*:account:stepExtension:ans:99:empty:30:4:5", "[] idle 10.1.20.2 r0 - n4 []"),
            ("call:*:account:stepExtension:inputs:99:-:-", "[] idle 10.1.20.2 r0 - n4 []"),
            ("call:*:account:stepExtension:commit:99:gone", "[] idle 10.1.20.2 r0 - n4 []"),
        ],
    },
    Case {
        name: "step2_channel_sequencing_and_plan_helpers",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:channels:add:10:0:m.11.1.4", "11/0/[new4@11-1#11]"),
            ("call:*:channels:add:10:0:m.14.1.5", "10/1/[]"),
            ("call:*:channels:add:10:0:m.9.1.3", "10/0/[]"),
            ("call:*:channels:add:10:1:m.11.1.4", "10/1/[]"),
            ("call:*:channels:add:10:0:e.2", "10/0/[]"),
            ("call:*:channels:sequenceRecords:10:m.12.1.6+e.1+m.11.1.5+m.20.1.7", "12/1/[edit1@-#1,new5@11-1#11,new6@12-1#12]"),
            ("call:*:channels:sequenceRecords:10:-", "10/0/[]"),
            ("call:*:channels:spanEnd:m.11.1.4", "11"),
            ("call:*:channels:spanEnd:e.1", "0"),
            ("call:*:channels:retryDelay:0", "0"),
            ("call:*:channels:retryDelay:4", "800"),
            ("call:*:channels:retryDelay:26", "5000"),
            ("call:*:channels:differencePlan:3:10/4:15", "ccommit/0/diff/3/10/4/s5/m0/u0/-/15/4"),
            ("call:*:channels:differencePlan:3:-:15", "ccommit/0/diff/3/-/s5/m0/u0/-/15/-"),
            ("call:*:channels:tooLongPlan:3:10/-:40:90", "ccommit/0/long/3/10/-/s5/m0/u0/h90/40/40"),
            ("call:*:channels:resetPlan:3:-:40:-", "ccommit/0/reset/3/-/s5/m0/u0/h-/40/40"),
            ("call:*:channels:initial:25", "n0 a[] []"),
            ("call:*:channels:host:25:3", "1 1"),
        ],
    },
    Case {
        name: "step2_channel_building_blocks_run_one_request_at_a_time",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:channels:none", "[] n0 a[] []"),
            ("call:*:channels:queries:3:0", "010 t0 r- n0 a[] [3:-:-:h0:001000:w0:30:-] / -"),
            ("call:*:channels:poll:3", "[cread/0/3] n1 a[] [3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:queries:3:0", "100 t1 r0 n0 a[] [3:-:read0.0:h0:001010:w0:30:-] / n0 a[] [3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:queries:3:1", "000 t1 r0 n0 a[] [3:-:read0.0:h0:001010:w0:30:-] / -"),
            ("call:*:channels:next:3", "[] n1 a[] [3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:run:4:0", "[ctimer/1/17] n2 a[] [4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:send:5:2", "[csend/2/dialog.5] n3 a[] [5:-:request2.2:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:retry:6:3", "[ctimer/3/600] n4 a[] [6:-:retry3.3:h0:001000:w0:30:-,5:-:request2.2:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:commit:7:15:push", "[ccommit/4/diff/7/-/s5/m0/u0/-/15/-] n5 a[] [7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,5:-:request2.2:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:reset:8", "[cread/5/8] n6 a[] [8:-:read5.1:h0:001000:w0:30:-,7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,5:-:request2.2:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:set:3:9", "[] n6 a[] [9:-:read0.0:h0:001010:w0:30:-,8:-:read5.1:h0:001000:w0:30:-,7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,5:-:request2.2:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:pollOrWait:10", "[] n6 a[] [10:-:-:h0:001000:w0:30:-,9:-:read0.0:h0:001010:w0:30:-,8:-:read5.1:h0:001000:w0:30:-,7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,5:-:request2.2:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:sequenceHeld:11", "[cread/6/11] n7 a[] [11:-:read6.0:h0:001000:w0:30:-,10:-:-:h0:001000:w0:30:-,9:-:read0.0:h0:001010:w0:30:-,8:-:read5.1:h0:001000:w0:30:-,7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,5:-:request2.2:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:viewTimer:12:40", "[] n7 a[] [12:-:-:h0:001000:w0:30:-,11:-:read6.0:h0:001000:w0:30:-,10:-:-:h0:001000:w0:30:-,9:-:read0.0:h0:001010:w0:30:-,8:-:read5.1:h0:001000:w0:30:-,7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,5:-:request2.2:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:exclude:5", "[] n7 a[] [5:-:-:h0:001001:w0:30:-,12:-:-:h0:001000:w0:30:-,11:-:read6.0:h0:001000:w0:30:-,10:-:-:h0:001000:w0:30:-,9:-:read0.0:h0:001010:w0:30:-,8:-:read5.1:h0:001000:w0:30:-,7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:settle:5", "[] n7 a[] [5:-:-:h0:001001:w0:30:-,12:-:-:h0:001000:w0:30:-,11:-:read6.0:h0:001000:w0:30:-,10:-:-:h0:001000:w0:30:-,9:-:read0.0:h0:001010:w0:30:-,8:-:read5.1:h0:001000:w0:30:-,7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
            ("call:*:channels:andThen", "[csettled] n7 a[] [5:-:-:h0:001001:w0:30:-,12:-:-:h0:001000:w0:30:-,11:-:read6.0:h0:001000:w0:30:-,10:-:-:h0:001000:w0:30:-,9:-:read0.0:h0:001010:w0:30:-,8:-:read5.1:h0:001000:w0:30:-,7:-:commit4:h0:001000:w0:30:-,6:-:retry3.3:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.0:h0:001010:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_reset_asks_and_context_settle",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:channels:onResetAsked:3,4,3:1", "[cread/0/3,cread/1/4] n2 a[3.4] [4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:queries:3:0", "101 t2 r0 n0 a[] [3:-:read0.1:h0:001000:w0:30:-] / n0 a[] [3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:settle:9", "[] n2 a[3.4] [4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:settle:3", "[] n2 a[4] [4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:settle:4", "[csettled] n2 a[] [4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:askReset:5", "[cread/2/5] n3 a[] [5:-:read2.1:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:exclude:6", "[] n3 a[] [6:-:-:h0:001001:w0:30:-,5:-:read2.1:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:askReset:6", "[] n3 a[] [6:-:-:h0:001001:w0:30:-,5:-:read2.1:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:onResetAsked:6:1", "[csettled] n3 a[] [6:-:-:h0:001001:w0:30:-,5:-:read2.1:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:onResetAsked:-:1", "[csettled] n3 a[] [6:-:-:h0:001001:w0:30:-,5:-:read2.1:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
            ("call:*:channels:onResetAsked:7:0", "[cread/3/7] n4 a[] [7:-:read3.1:h0:001000:w0:30:-,6:-:-:h0:001001:w0:30:-,5:-:read2.1:h0:001000:w0:30:-,4:-:read1.1:h0:001000:w0:30:-,3:-:read0.1:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_direct_answer_and_commit_rows",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:channels:onStateRead:3:0:10/-", "[csend/0/diff.3.10.37] n1 a[] [3:10/-:request0.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onStateRead:4:0:-", "[csend/1/diff.4.1.37] n2 a[] [4:-:request1.0:h0:001000:w0:30:-,3:10/-:request0.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onStateRead:5:1:7/-", "[csend/2/dialog.5] n3 a[] [5:7/-:request2.0:h0:001000:w0:30:-,4:-:request1.0:h0:001000:w0:30:-,3:10/-:request0.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onAnswer:3:diff.3.10.37:10/-:0:diff:12:0:5:-:-", "[ccommit/3/diff/3/10/-/s6/m0/u0/-/12/-] n4 a[] [3:10/-:commit3:h0:001000:w0:5:-,5:7/-:request2.0:h0:001000:w0:30:-,4:-:request1.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onCommitted:3:12:diff:applied", "[cread/4/3] n5 a[] [3:12/-:read4.0:h0:001000:w0:5:-,5:7/-:request2.0:h0:001000:w0:30:-,4:-:request1.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onAnswer:3:diff.3.12.37:12/-:0:diff:12:1:-:-:-", "[] n5 a[] [3:12/-:-:h0:001000:w0:30:-,5:7/-:request2.0:h0:001000:w0:30:-,4:-:request1.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onAnswer:3:diff.3.12.37:12/-:0:long:30:50:-:-", "[ccommit/5/long/3/12/-/s7/m0/u0/h50/30/30] n6 a[] [3:12/-:commit5:h0:001000:w0:30:-,5:7/-:request2.0:h0:001000:w0:30:-,4:-:request1.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onCommitted:3:30:long:applied", "[] n6 a[] [3:30/-:-:h0:001000:w0:30:-,5:7/-:request2.0:h0:001000:w0:30:-,4:-:request1.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onAnswer:3:diff.3.30.37:30/-:1:long:-:50:-:-", "[ctimer/6/400] n7 a[] [3:30/-:retry6.2:h0:001000:w0:30:-,5:7/-:request2.0:h0:001000:w0:30:-,4:-:request1.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onAnswer:4:diff.4.1.37:-:2:fail:t", "[ctimer/7/600] n8 a[] [4:-:retry7.3:h0:001000:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-,5:7/-:request2.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onAnswer:5:dialog.5:7/-:0:dialog:20:25:-", "[ccommit/8/reset/5/7/-/s8/m0/u0/h25/20/20] n9 a[] [5:7/-:commit8:h0:001000:w0:30:-,4:-:retry7.3:h0:001000:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onCommitted:5:20:reset:rejected:8/-", "[cread/9/5] n10 a[] [5:8/-:read9.1:h0:001000:w0:30:-,4:-:retry7.3:h0:001000:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onCommitted:5:20:reset:applied", "[] n10 a[] [5:20/-:-:h0:001000:w0:30:-,4:-:retry7.3:h0:001000:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onCommitted:4:9:push:rejected:-", "[cread/10/4] n11 a[] [4:-:read10.0:h0:001000:w0:30:-,5:20/-:-:h0:001000:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onCommitted:4:9:quiet:applied", "[] n11 a[] [4:9/-:-:h0:001000:w0:30:-,5:20/-:-:h0:001000:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onCommitted:4:9:diff:rejected:2/-", "[cread/11/4] n12 a[] [4:2/-:read11.0:h0:001000:w0:30:-,5:20/-:-:h0:001000:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onAnswer:5:dialog.5:20/20:0:dialog:-:-:-", "[] n12 a[] [5:20/-:-:h0:001001:w0:30:-,4:2/-:read11.0:h0:001000:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onAnswer:4:diff.4.1.37:-:0:private", "[] n12 a[] [4:2/-:-:h0:001001:w0:30:-,5:20/-:-:h0:001001:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onSighted:5", "[cread/12/5] n13 a[] [5:20/-:read12.0:h0:001000:w0:30:-,4:2/-:-:h0:001001:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
            ("call:*:channels:onSighted:5", "[] n13 a[] [5:20/-:read12.0:h0:001000:w0:30:-,4:2/-:-:h0:001001:w0:30:-,3:30/-:retry6.2:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_view_and_store_rows",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:channels:onWatched:3", "[ctimer/0/1000] n1 a[] [3:-:-:h0:001000:w1:30:0]"),
            ("call:*:channels:onWatched:3", "[] n1 a[] [3:-:-:h0:001000:w2:30:0]"),
            ("call:*:channels:onTimerFired:3:9", "[] n1 a[] [3:-:-:h0:001000:w2:30:0]"),
            ("call:*:channels:onTimerFired:3:0", "[cread/1/3] n2 a[] [3:-:read1.0:h0:001010:w2:30:-]"),
            ("call:*:channels:onTimerFired:3:0", "[] n2 a[] [3:-:read1.0:h0:001010:w2:30:-]"),
            ("call:*:channels:onUnwatched:3", "[] n2 a[] [3:-:read1.0:h0:001010:w1:30:-]"),
            ("call:*:channels:onUnwatched:3", "[] n2 a[] [3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:onOpened:4", "[cread/2/4] n3 a[] [4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:onStoreChanged:5:10/-", "[cread/3/5] n4 a[] [5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:onStoreChanged:5:10/-", "[] n4 a[] [5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:onPushed:6:8:10/-:1:m.11.1.4", "[ccommit/4/push/8/10/-/s6/m0/u1/-/11/-] n5 a[] [8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:run:7:0", "[ctimer/5/17] n6 a[] [7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:onTimerFired:7:0", "[] n6 a[] [7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:retry:9:1", "[ctimer/6/200] n7 a[] [9:-:retry6.1:h0:001000:w0:30:-,7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:onTimerFired:9:0", "[] n7 a[] [9:-:retry6.1:h0:001000:w0:30:-,7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:onTimerFired:9:6", "[csend/7/dialog.9] n8 a[] [9:-:request7.1:h0:001000:w0:30:-,7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-,3:-:read1.0:h0:001010:w0:30:-]"),
            ("call:*:channels:retry:3:1", "[ctimer/8/200] n9 a[] [3:-:retry8.1:h0:001010:w0:30:-,9:-:request7.1:h0:001000:w0:30:-,7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onTimerFired:3:8", "[] n9 a[] [3:-:-:h0:001000:w0:30:-,9:-:request7.1:h0:001000:w0:30:-,7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onWatched:12", "[ctimer/9/1000] n10 a[] [12:-:-:h0:001000:w1:30:9,3:-:-:h0:001000:w0:30:-,9:-:request7.1:h0:001000:w0:30:-,7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-]"),
            ("call:*:channels:retry:12:1", "[ctimer/10/200] n11 a[] [12:-:retry10.1:h0:001000:w1:30:9,3:-:-:h0:001000:w0:30:-,9:-:request7.1:h0:001000:w0:30:-,7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-]"),
            ("call:*:channels:onTimerFired:12:9", "[] n11 a[] [12:-:retry10.1:h0:001000:w1:30:9,3:-:-:h0:001000:w0:30:-,9:-:request7.1:h0:001000:w0:30:-,7:-:read5.1:h0:001000:w0:30:-,8:10/-:commit4:h0:001000:w0:30:-,5:10/-:read3.0:h0:001000:w0:30:-,4:-:read2.0:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_step_routes_by_awaited_token",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:channels:step:watch:3", "[ctimer/0/1000] n1 a[] [3:-:-:h0:001000:w1:30:0]"),
            ("call:*:channels:step:timer:0", "[cread/1/3] n2 a[] [3:-:read1.0:h0:001010:w1:30:-]"),
            ("call:*:channels:step:read:1:10/-", "[csend/2/diff.3.10.37] n3 a[] [3:10/-:request2.0:h0:001010:w1:30:-]"),
            ("call:*:channels:step:read:1:10/-", "[] n3 a[] [3:10/-:request2.0:h0:001010:w1:30:-]"),
            ("call:*:channels:step:ans:2:diff.3.10.37:fail:t", "[ctimer/3/200] n4 a[] [3:10/-:retry3.1:h0:001010:w1:30:-]"),
            ("call:*:channels:step:timer:3", "[csend/4/diff.3.10.37] n5 a[] [3:10/-:request4.1:h0:001010:w1:30:-]"),
            ("call:*:channels:step:ans:4:diff.3.10.37:diff:12:1:-:-:-", "[ccommit/5/diff/3/10/-/s6/m0/u0/-/12/-] n6 a[] [3:10/-:commit5:h0:001010:w1:30:-]"),
            ("call:*:channels:step:ok:99", "[] n6 a[] [3:10/-:commit5:h0:001010:w1:30:-]"),
            ("call:*:channels:step:ok:5", "[ctimer/6/30000] n7 a[] [3:12/-:-:h0:001010:w1:30:6]"),
            ("call:*:channels:step:push:3:12/-:1:m.13.1.4:7", "[ccommit/7/push/3/12/-/s7/m0/u1/-/13/-] n8 a[] [3:12/-:commit7:h0:001010:w1:30:6]"),
            ("call:*:channels:step:ok:6", "[] n8 a[] [3:12/-:commit7:h0:001010:w1:30:6]"),
            ("call:*:channels:step:long:3:13/-:1:20:7", "[] n8 a[] [3:12/-:commit7:h0:101010:w1:30:6]"),
            ("call:*:channels:step:reset:4:0", "[cread/8/4] n9 a[] [4:-:read8.1:h0:001000:w0:30:-,3:12/-:commit7:h0:101010:w1:30:6]"),
            ("call:*:channels:step:sight:3", "[] n9 a[] [4:-:read8.1:h0:001000:w0:30:-,3:12/-:commit7:h0:101010:w1:30:6]"),
            ("call:*:channels:step:open:3", "[] n9 a[] [3:12/-:commit7:h0:101010:w1:30:6,4:-:read8.1:h0:001000:w0:30:-]"),
            ("call:*:channels:step:unwatch:3", "[] n9 a[] [3:12/-:commit7:h0:101010:w0:30:-,4:-:read8.1:h0:001000:w0:30:-]"),
            ("call:*:channels:step:store:5:4/-", "[cread/9/5] n10 a[] [5:4/-:read9.0:h0:001000:w0:30:-,3:12/-:commit7:h0:101010:w0:30:-,4:-:read8.1:h0:001000:w0:30:-]"),
        ],
    },
    Case {
        name: "step2_channel_extension_ignores_view_inputs",
        config: "ext:70:37:100:1000",
        steps: &[
            ("call:*:channels:step:watch:3", "[] n0 a[] []"),
            ("call:*:channels:step:open:3", "[] n0 a[] []"),
            ("call:*:channels:step:unwatch:3", "[] n0 a[] []"),
            ("call:*:channels:onWatched:3", "[] n0 a[] [3:-:-:h0:001000:w1:30:-]"),
            ("call:*:channels:viewTimer:3:40", "[] n0 a[] [3:-:-:h0:001000:w1:30:-]"),
        ],
    },
    Case {
        name: "step2_counters_queries_and_plans_read_the_initial_machine",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:counters:queries:confirm/m.1.-", "0010 batch[] next=- topic=- chat=- t0 one=-"),
            ("call:*:counters:queries:fill/r.2.3", "0011 batch[] next=- topic=- chat=- t0 one=-"),
            ("call:*:counters:queries:all/v.4.-", "0011 batch[] next=- topic=- chat=- t0 one=-"),
            ("call:*:counters:plan:confirm", "ncommit/0/confirm/m1.-/9"),
            ("call:*:counters:plan:fill", "ncommit/0/fill/r2.3/4-5/9"),
            ("call:*:counters:plan:all", "ncommit/0/all/v4.-/6/9"),
            ("call:*:counters:none", "[] V[] A[] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:startAll:4", "[] V[] A[] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:andThen", "[ncancel/40] V[] A[] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q-.- n0"),
        ],
    },
    Case {
        name: "step2_counters_want_bookkeeping_puts_back_only_free_shown_slots",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:counters:wantConfirm:m.1.-", "[] V[] A[] S[] E[] U[] W[cm1.-] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:wantConfirm:m.1.-", "[] V[] A[] S[] E[] U[] W[cm1.-] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:putBack:confirm/m.2.-", "[] V[] A[] S[] E[] U[] W[cm1.-] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:putBack:fill/m.2.-", "[] V[] A[] S[] E[] U[] W[cm1.-,fm2.-] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:putBack:fill/m.2.-", "[] V[] A[] S[] E[] U[] W[cm1.-,fm2.-] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:putBack:all/r.3.-", "[] V[] A[] S[] E[] U[] W[cm1.-,fm2.-,ar3.-.5] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:putBackAll:fill/m.4.-,all/r.3.-,all/r.5.-", "[] V[] A[] S[] E[] U[] W[cm1.-,fm2.-,ar3.-.5,fm4.-,ar5.-.5] R[] B[] K[] T[] S[] Q-.- n0"),
            ("call:*:counters:queries:confirm/m.1.-", "0010 batch[m1.-] next=nsend/0/fill/m2.-/3-8 topic=- chat=nsend/0/confirm/m1.- t0 one=[nsend/0/fill/m2.-/3-8]"),
            ("call:*:counters:queries:fill/m.2.-", "0011 batch[m1.-] next=nsend/0/fill/m2.-/3-8 topic=- chat=nsend/0/confirm/m1.- t0 one=[nsend/0/fill/m2.-/3-8]"),
            ("call:*:counters:startAll:9", "[nsend/0/fill/m2.-/3-8,nsend/1/fill/m4.-/3-8,nsend/2/all/r3.-/5] V[] A[] S[] E[] U[] W[cm1.-,ar5.-.5] R[0.0.r,1.0.r,2.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("call:*:counters:queries:fill/m.2.-", "1001 batch[m1.-] next=nsend/0/all/r5.-/5 topic=- chat=nsend/0/confirm/m1.- t3 one=-"),
            ("call:*:counters:queries:all/r.3.-", "1001 batch[m1.-] next=nsend/0/all/r5.-/5 topic=- chat=nsend/0/confirm/m1.- t3 one=-"),
            ("call:*:counters:advance:0", "[] V[] A[] S[] E[] U[] W[cm1.-,ar5.-.5] R[3.0.c,1.0.r,2.0.r] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:drop:1", "[] V[] A[] S[] E[] U[] W[cm1.-,ar5.-.5] R[3.0.c,2.0.r] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:startAll:1", "[nsend/4/all/r5.-/5] V[] A[] S[] E[] U[] W[cm1.-] R[3.0.c,2.0.r,4.0.r] B[] K[] T[] S[] Q-.- n5"),
        ],
    },
    Case {
        name: "step2_counters_arrivals_and_visibility_drive_the_quiet_and_cap_timers",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:counters:arrive:m.1.-", "[ntimer/0/300,ntimer/1/1000] V[] A[m1.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q0.1 n2"),
            ("call:*:counters:arrive:m.2.-", "[ntimer/2/300] V[] A[m1.-,m2.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q2.1 n3"),
            ("call:*:counters:onVisible:m.1.-,m.2.-,m.2.-", "[] V[m1.-,m2.-,m2.-] A[m1.-,m2.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q2.1 n3"),
            ("call:*:counters:onVisible:m.1.-,m.2.-", "[] V[m1.-,m2.-] A[m1.-,m2.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q2.1 n3"),
            ("call:*:counters:onArrival", "[nsend/3/confirm/m1.-,m2.-] V[m1.-,m2.-] A[] S[m1.-,m2.-] E[] U[] W[] R[3.0.r] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:onVisible:m.1.-,m.2.-", "[] V[m1.-,m2.-] A[] S[m1.-,m2.-] E[] U[] W[] R[3.0.r] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:onVisible:m.1.-,m.3.7,m.3.8", "[ntimer/4/300,ntimer/5/1000] V[m1.-,m3.7,m3.8] A[m3.7,m3.8] S[m1.-] E[] U[] W[] R[3.0.r] B[] K[] T[] S[] Q4.5 n6"),
            ("call:*:counters:onTimerFired:4", "[nsend/6/confirm/m3.7,m3.8] V[m1.-,m3.7,m3.8] A[] S[m1.-,m3.7,m3.8] E[] U[] W[] R[3.0.r,6.0.r] B[] K[] T[] S[] Q-.- n7"),
            ("call:*:counters:onVisible:-", "[] V[] A[] S[] E[] U[] W[] R[3.0.r,6.0.r] B[] K[] T[] S[] Q-.- n7"),
        ],
    },
    Case {
        name: "step2_counters_reask_settle_and_stats_reports",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:counters:onVisible:m.1.-", "[ntimer/0/300,ntimer/1/1000] V[m1.-] A[m1.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q0.1 n2"),
            ("call:*:counters:settleLater:m.1.-", "[] V[m1.-] A[m1.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q0.1 n2"),
            ("call:*:counters:reAskLater:m.2.-", "[] V[m1.-] A[m1.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q0.1 n2"),
            ("call:*:counters:reAskLater:m.1.-", "[] V[m1.-] A[m1.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q0.1 n2"),
            ("call:*:counters:onArrival", "[nsend/2/confirm/m1.-] V[m1.-] A[] S[m1.-] E[] U[] W[] R[2.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("call:*:counters:reAskLater:m.1.-", "[] V[m1.-] A[] S[m1.-] E[] U[m1.-] W[] R[2.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("call:*:counters:onStats:m.1.-:0", "[] V[m1.-] A[] S[m1.-] E[] U[m1.-] W[] R[2.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("call:*:counters:onStats:m.1.-:1", "[] V[m1.-] A[] S[m1.-] E[] U[] W[] R[2.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("call:*:counters:onAnswer:2:ok", "[ncommit/3/confirm/m1.-/12] V[m1.-] A[] S[m1.-] E[] U[] W[] R[3.0.c] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:onCommitted:3:done:-:-", "[] V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:reAskAll:m.1.-", "[ntimer/4/1000] V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[m1.-:1] T[m1.-:4] S[] Q-.- n5"),
            ("call:*:counters:settleLater:m.1.-", "[ntimer/5/30000] V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[m1.-:1] T[m1.-:4] S[m1.-:5] Q-.- n6"),
            ("call:*:counters:settleLater:m.1.-", "[] V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[m1.-:1] T[m1.-:4] S[m1.-:5] Q-.- n6"),
            ("call:*:counters:onTimerFired:5", "[] V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[] T[m1.-:4] S[] Q-.- n6"),
            ("call:*:counters:reAskLater:m.1.-", "[] V[m1.-] A[] S[m1.-] E[] U[] W[] R[] B[] K[] T[m1.-:4] S[] Q-.- n6"),
        ],
    },
    Case {
        name: "step2_counters_jumps_read_alls_and_commit_results",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:counters:onJump:m.1.-:10:20", "[nsend/0/fill/m1.-/10-20] V[] A[] S[] E[] U[] W[] R[0.0.r] B[] K[] T[] S[] Q-.- n1"),
            ("call:*:counters:onJump:m.1.-:30:40", "[] V[] A[] S[] E[] U[] W[] R[0.0.r] B[] K[] T[] S[] Q-.- n1"),
            ("call:*:counters:onReadAll:r.2.-:5", "[nsend/1/all/r2.-/5] V[] A[] S[] E[] U[] W[] R[0.0.r,1.0.r] B[] K[] T[] S[] Q-.- n2"),
            ("call:*:counters:onReadAll:r.2.-:5", "[] V[] A[] S[] E[] U[] W[] R[0.0.r,1.0.r] B[] K[] T[] S[] Q-.- n2"),
            ("call:*:counters:onReadAll:r.2.-:6", "[] V[] A[] S[] E[] U[] W[ar2.-.6] R[0.0.r,1.0.r] B[] K[] T[] S[] Q-.- n2"),
            ("call:*:counters:commit:0", "[ncommit/2/fill/m1.-/10-20/11] V[] A[] S[] E[] U[] W[ar2.-.6] R[2.0.c,1.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("call:*:counters:onCommitted:2:done:m.1.-:-", "[nsend/3/fill/m1.-/10-20] V[] A[] S[] E[] U[] W[ar2.-.6] R[1.0.r,3.0.r] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:onCommitted:1:more:-:-", "[nsend/4/all/r2.-/6] V[] A[] S[] E[] U[] W[] R[3.0.r,4.0.r] B[] K[] T[] S[] Q-.- n5"),
            ("call:*:counters:onAnswer:3:flood", "[ntimer/5/200] V[] A[] S[] E[] U[] W[fm1.-] R[4.0.r] B[5.1] K[] T[] S[] Q-.- n6"),
            ("call:*:counters:onTimerFired:5", "[nsend/6/fill/m1.-/10-20] V[] A[] S[] E[] U[] W[] R[4.0.r,6.1.r] B[-.1] K[] T[] S[] Q-.- n7"),
            ("call:*:counters:backOff:4:5", "[ntimer/7/1000] V[] A[] S[] E[] U[] W[ar2.-.6] R[6.1.r] B[7.5,-.1] K[] T[] S[] Q-.- n8"),
            ("call:*:counters:onAnswer:6:definite", "[ncommit/8/rejected/definite 400 \"BAD\"] V[] A[] S[] E[] U[] W[ar2.-.6] R[8.1.c] B[7.5,-.1] K[] T[] S[] Q-.- n9"),
            ("call:*:counters:onTimerFired:7", "[nsend/9/all/r2.-/6] V[] A[] S[] E[] U[] W[] R[8.1.c,9.5.r] B[-.5,-.1] K[] T[] S[] Q-.- n10"),
        ],
    },
    Case {
        name: "step2_counters_definite_confirmation_errors_end_shown_keys",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:counters:onVisible:m.1.-,v.1.-", "[ntimer/0/300,ntimer/1/1000] V[m1.-,v1.-] A[m1.-,v1.-] S[] E[] U[] W[] R[] B[] K[] T[] S[] Q0.1 n2"),
            ("call:*:counters:onArrival", "[nsend/2/confirm/m1.-,v1.-] V[m1.-,v1.-] A[] S[m1.-,v1.-] E[] U[] W[] R[2.0.r] B[] K[] T[] S[] Q-.- n3"),
            ("call:*:counters:onAnswer:2:definite", "[ncommit/3/rejected/definite 400 \"BAD\"] V[m1.-,v1.-] A[] S[m1.-,v1.-] E[m1.-,v1.-] U[] W[] R[3.0.c] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:onCommitted:3:done:m.1.-:v.1.-", "[] V[m1.-,v1.-] A[] S[m1.-,v1.-] E[m1.-,v1.-] U[] W[] R[] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:reAskLater:v.1.-", "[] V[m1.-,v1.-] A[] S[m1.-,v1.-] E[m1.-,v1.-] U[] W[] R[] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:step:timer:4", "[] V[m1.-,v1.-] A[] S[m1.-,v1.-] E[m1.-,v1.-] U[] W[] R[] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:step:ans:5", "[] V[m1.-,v1.-] A[] S[m1.-,v1.-] E[m1.-,v1.-] U[] W[] R[] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:step:ans:5", "[] V[m1.-,v1.-] A[] S[m1.-,v1.-] E[m1.-,v1.-] U[] W[] R[] B[] K[] T[] S[] Q-.- n4"),
            ("call:*:counters:step:done:6:-:-", "[] V[m1.-,v1.-] A[] S[m1.-,v1.-] E[m1.-,v1.-] U[] W[] R[] B[] K[] T[] S[] Q-.- n4"),
        ],
    },
    Case {
        name: "step2_history_initial_state_host_step_and_host_effects",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:history:initial", "n0 W0 R[] B[] P[]"),
            ("call:*:history:host:want:view:5.-.r.10.90.30.x", "1 1 1"),
            ("call:*:history:host:reset:5", "0 0 0"),
            ("call:*:history:toHost:3:5.-.r.10.90.30.x", "hsend/3/5.-.r10-90x30/9/-30/30/91/9/10-90,hread/3/5.-.r10-90x30/3-9/4.5/6,hconfirm/3/5.-.r10-90x30/7/-,hcommit/3/5.-.r10-90x30/8/1-2/3,htimer/3/33,hcancel/3"),
            ("call:*:history:toHost:4:6.2.a.50.120.r", "hsend/4/6.2.a50x120/50/-50/100/2147483647/0/1-2147483646,hread/4/6.2.a50x120/3-9/4.5/6,hconfirm/4/6.2.a50x120/7/-,hcommit/4/6.2.a50x120/8/1-2/3,htimer/4/33,hcancel/4"),
            ("call:*:history:queries:view:5.-.r.10.90.30.x:0", "0001 f0 p0 t0 next=- best=- yields=- one=-"),
        ],
    },
    Case {
        name: "step2_history_start_and_preempt_queries_see_one_fill_per_key",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:history:none", "[] n0 W0 R[] B[] P[]"),
            ("call:*:history:startAll:3", "[] n0 W0 R[] B[] P[]"),
            ("call:*:history:onWanted:preload:5.-.r.10.90.30.x", "[hsend/0/5.-.r10-90x30/9/-30/30/91/9/10-90] n1 W1 R[0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:queries:view:5.-.r.20.90.30.x:0", "1000 f0 p1 t1 next=- best=preload:5.-.r10-90x30 yields=1 one=-"),
            ("call:*:history:queries:preload:5.-.r.10.90.30.x:0", "1000 f0 p1 t1 next=- best=preload:5.-.r10-90x30 yields=0 one=-"),
            ("call:*:history:onWanted:preload:5.-.r.10.90.30.x", "[] n1 W1 R[0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:preempt:view:5.-.r.10.90.30.x", "[] n1 W1 R[0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:preempt:view:5.-.r.20.90.30.x", "[hcancel/0] n1 W1 R[] B[] P[]"),
            ("call:*:history:startAll:0", "[] n1 W1 R[] B[] P[]"),
            ("call:*:history:startAll:3", "[hsend/1/5.-.r10-90x30/9/-30/30/91/9/10-90] n2 W1 R[1:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:onWanted:view:5.-.r.20.90.30.x", "[hcancel/1,hsend/2/5.-.r20-90x30/19/-30/30/91/19/20-90] n3 W2 R[2:5.-.r20-90x30:request0] B[] P[]"),
            ("call:*:history:onWanted:opener:5.-.a.40.30.x", "[hcancel/2,hsend/3/5.-.a40x30/40/-15/30/2147483647/0/1-2147483646] n4 W3 R[3:5.-.a40x30:request0] B[] P[]"),
            ("call:*:history:onWanted:thread:5.-.r.30.90.30.x", "[] n4 W4 R[3:5.-.a40x30:request0] B[] P[]"),
            ("call:*:history:onUnwanted:opener:5.-.a.40.30.x", "[] n4 W3 R[3:5.-.a40x30:request0] B[] P[]"),
            ("call:*:history:onUnwanted:view:5.-.r.20.90.30.x", "[] n4 W2 R[3:5.-.a40x30:request0] B[] P[]"),
            ("call:*:history:onUnwanted:thread:5.-.r.30.90.30.x", "[] n4 W1 R[3:5.-.a40x30:request0] B[] P[]"),
            ("call:*:history:onUnwanted:preload:5.-.r.10.90.30.x", "[hcancel/3] n4 W0 R[] B[] P[]"),
            ("call:*:history:andThen", "[hcancel/40] n4 W0 R[] B[] P[]"),
        ],
    },
    Case {
        name: "step2_history_page_commits_directly_or_confirms_stored_candidates",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:history:onWanted:view:5.-.r.10.90.30.x", "[hsend/0/5.-.r10-90x30/9/-30/30/91/9/10-90] n1 W1 R[0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:onWanted:view:6.-.r.10.90.30.r", "[hsend/1/6.-.r10-90x30/9/-30/30/91/9/10-90] n2 W2 R[1:6.-.r10-90x30:request0,0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:afterPage:0:3:20:40:25,30:0", "[hcommit/2/5.-.r10-90x30/3/20-40/] n3 W2 R[1:6.-.r10-90x30:request0,2:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:afterPage:1:-:20:40:25,30:2", "[hread/3/6.-.r10-90x30/20-40/25.30/-] n4 W2 R[3:6.-.r10-90x30:reading2,2:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:onCandidates:3:3:20:40:2:22,35", "[hconfirm/4/6.-.r10-90x30/22.35/3] n5 W2 R[4:6.-.r10-90x30:confirming2,2:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:onCandidates:4:-:20:40:0:-", "[hcommit/5/6.-.r10-90x30/-/20-40/] n6 W2 R[5:6.-.r10-90x30:committing,2:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:onConfirmed:5:3:20:40:22", "[hcommit/6/6.-.r10-90x30/3/20-40/22] n7 W2 R[6:6.-.r10-90x30:committing,2:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:replace:2:request", "[] n8 W2 R[6:6.-.r10-90x30:committing,7:5.-.r10-90x30:request7] B[] P[]"),
            ("call:*:history:replace:7:reading", "[] n9 W2 R[6:6.-.r10-90x30:committing,8:5.-.r10-90x30:reading5] B[] P[]"),
            ("call:*:history:replace:8:confirming", "[] n10 W2 R[6:6.-.r10-90x30:committing,9:5.-.r10-90x30:confirming6] B[] P[]"),
            ("call:*:history:replace:9:committing", "[] n11 W2 R[6:6.-.r10-90x30:committing,10:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:endFill:10", "[htimer/11/20000] n12 W2 R[6:6.-.r10-90x30:committing] B[] P[5.-.r10-90x30:11]"),
            ("call:*:history:drop:6", "[] n12 W2 R[] B[] P[5.-.r10-90x30:11]"),
        ],
    },
    Case {
        name: "step2_history_answers_back_off_or_pause_the_entry",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:history:onWanted:view:5.-.r.10.90.30.x", "[hsend/0/5.-.r10-90x30/9/-30/30/91/9/10-90] n1 W1 R[0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:onAnswer:0:0:flood", "[htimer/1/200] n2 W1 R[] B[5.-.r10-90x30:1:1] P[]"),
            ("call:*:history:queries:view:5.-.r.10.90.30.x:9", "0010 f1 p0 t2 next=- best=view:5.-.r10-90x30 yields=- one=-"),
            ("call:*:history:onTimerFired:9", "[] n2 W1 R[] B[5.-.r10-90x30:1:1] P[]"),
            ("call:*:history:onTimerFired:1", "[hsend/2/5.-.r10-90x30/9/-30/30/91/9/10-90] n3 W1 R[2:5.-.r10-90x30:request1] B[5.-.r10-90x30:-:1] P[]"),
            ("call:*:history:onAnswer:2:1:definite", "[htimer/3/20000] n4 W1 R[] B[] P[5.-.r10-90x30:3]"),
            ("call:*:history:queries:view:5.-.r.10.90.30.x:9", "0100 f0 p0 t4 next=- best=view:5.-.r10-90x30 yields=- one=-"),
            ("call:*:history:onTimerFired:3", "[hsend/4/5.-.r10-90x30/9/-30/30/91/9/10-90] n5 W1 R[4:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:onAnswer:4:0:unavailable", "[htimer/5/20000] n6 W1 R[] B[] P[5.-.r10-90x30:5]"),
            ("call:*:history:onResetPeer:7", "[] n6 W1 R[] B[] P[5.-.r10-90x30:5]"),
            ("call:*:history:onResetPeer:5", "[hsend/6/5.-.r10-90x30/9/-30/30/91/9/10-90] n7 W1 R[6:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:onAnswer:6:0:page", "[hcommit/7/5.-.r10-90x30/3/10-14/] n8 W1 R[7:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:onWanted:view:8.-.r.10.90.30.x", "[hsend/8/8.-.r10-90x30/9/-30/30/91/9/10-90] n9 W2 R[8:8.-.r10-90x30:request0,7:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:onAnswer:8:0:same", "[hcommit/9/8.-.r10-90x30/-/10-90/] n10 W2 R[9:8.-.r10-90x30:committing,7:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:backOff:7:4", "[htimer/10/800] n11 W2 R[9:8.-.r10-90x30:committing] B[5.-.r10-90x30:10:4] P[]"),
            ("call:*:history:andThen", "[hcancel/40] n11 W2 R[9:8.-.r10-90x30:committing] B[5.-.r10-90x30:10:4] P[]"),
        ],
    },
    Case {
        name: "step2_history_step_and_held_step_route_by_stage",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:history:stepHeld:0:want:view:5.-.r.10.90.30.r", "[hsend/0/5.-.r10-90x30/9/-30/30/91/9/10-90] n1 W1 R[0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:stepHeld:1:want:preload:6.-.r.10.90.30.x", "[] n1 W1 R[0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:stepHeld:1:want:view:7.-.r.10.90.30.x", "[hsend/1/7.-.r10-90x30/9/-30/30/91/9/10-90] n2 W2 R[1:7.-.r10-90x30:request0,0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:stepHeld:0:cand:0:22", "[] n2 W2 R[1:7.-.r10-90x30:request0,0:5.-.r10-90x30:request0] B[] P[]"),
            ("call:*:history:stepHeld:0:page:0:25,30:-:-:0", "[hread/2/5.-.r10-90x30/10-30/25.30/10] n3 W2 R[1:7.-.r10-90x30:request0,2:5.-.r10-90x30:reading0] B[] P[]"),
            ("call:*:history:stepHeld:0:conf:2:22", "[] n3 W2 R[1:7.-.r10-90x30:request0,2:5.-.r10-90x30:reading0] B[] P[]"),
            ("call:*:history:stepHeld:0:cand:2:-", "[hcommit/3/5.-.r10-90x30/10/10-30/] n4 W2 R[1:7.-.r10-90x30:request0,3:5.-.r10-90x30:committing] B[] P[]"),
            ("call:*:history:stepHeld:0:ok:9", "[] n4 W2 R[1:7.-.r10-90x30:request0,3:5.-.r10-90x30:committing] B[] P[]"),
        ],
    },
    Case {
        name: "step2_outbox_tag_rules_queue_keys_and_range_helpers",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:outbox:rules:pinned@f.1/5/9:pinned@f.1/4/9", "01111 d2000 pinnedChats@f1.-"),
            ("call:*:outbox:rules:saved@g/5/9:saved@g/4/9", "01111 d2000 pinnedSavedChats@g.-"),
            ("call:*:outbox:rules:grouped@g/5/9:grouped@g/4/9", "01000 d0 groupedPeers@g.5"),
            ("call:*:outbox:rules:stickers@g/5/9:stickers@g/4/9", "01011 d0 installedStickers@g.-"),
            ("call:*:outbox:rules:masks@g/5/9:masks@g/4/9", "01011 d0 installedMasks@g.-"),
            ("call:*:outbox:rules:emoji@g/5/9:emoji@g/4/9", "01011 d0 installedEmoji@g.-"),
            ("call:*:outbox:rules:featured@g/5/9:featured@g/4/9", "01110 d0 featuredSeen@g.-"),
            ("call:*:outbox:rules:favs@g/5/9:favs@g/4/9", "01000 d0 savedStickers@g.5"),
            ("call:*:outbox:rules:gifs@g/5/9:gifs@g/4/9", "01000 d0 savedGifs@g.5"),
            ("call:*:outbox:rules:recent@g/5/9:recent@g/4/9", "01000 d0 recentStickers@g.5"),
            ("call:*:outbox:rules:consume@p.3/5/9:consume@p.3/4/9", "01010 d0 consumeContents@p3.-"),
            ("call:*:outbox:rules:drafts@t.3.-/5/9:drafts@t.3.-/4/9", "01111 d2000 drafts@t3.-.-"),
            ("call:*:outbox:rules:cloud@p.3/5/9:cloud@p.3/4/9", "01000 d0 cloudRemove@p3.5"),
            ("call:*:outbox:rules:stories@p.3/5/9:stories@p.3/4/9", "01111 d0 viewedStories@p3.-"),
            ("call:*:outbox:rules:filters@g/5/9:filters@g/4/9", "01111 d0 chatListFilters@g.-"),
            ("call:*:outbox:rules:log@g/5/9:log@g/4/9", "11000 d30000 appLog@g.5"),
            ("call:*:outbox:rules:peerstories@p.3/5/9:peerstories@p.3/4/9", "11011 d0 peerStories@p3.-"),
            ("call:*:outbox:rules:locale@g/5/9:locale@g/4/9", "11011 d0 localization@g.-"),
            ("call:*:outbox:rules:keywords@l.2/5/9:keywords@l.2/4/9", "11011 d0 emojiKeywords@l2.-"),
            ("call:*:outbox:rules:drafts@t.3.-/3/9:drafts@t.3.-/4/9", "00111 d2000 drafts@t3.-.-"),
            ("call:*:outbox:rules:drafts@t.3.-/5/10:drafts@t.3.-/4/9", "00111 d2000 drafts@t3.-.-"),
            ("call:*:outbox:rules:drafts@t.3.-/5/9:drafts@t.3.7/4/9", "00111 d2000 drafts@t3.-.-"),
            ("call:*:outbox:insertWant:0:-:drafts@t.3.-/5/6", "drafts@t3.-.5.6"),
            ("call:*:outbox:insertWant:0:drafts@t.3.-/1/2,consume@p.3/3/4:drafts@t.3.-/5/6", "drafts@t3.-.1.6,consumeContents@p3.3.4"),
            ("call:*:outbox:insertWant:0:consume@p.3/3/4:drafts@t.3.-/5/6", "consumeContents@p3.3.4,drafts@t3.-.5.6"),
            ("call:*:outbox:insertWant:1:consume@p.3/3/4:drafts@t.3.-/5/6", "drafts@t3.-.5.6,consumeContents@p3.3.4"),
            ("call:*:outbox:insertWant:1:cloud@p.3/3/3:cloud@p.3/5/5", "cloudRemove@p3.5.5,cloudRemove@p3.3.3"),
            ("call:*:outbox:none", "[] n0 W[] R[] B[]"),
        ],
    },
    Case {
        name: "step2_outbox_enqueue_delays_supersede_and_remove",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:outbox:queries:drafts@t.3.-:drafts@t.3.-/1/1", "00010 t0 one=-"),
            ("call:*:outbox:enqueue:drafts@t.3.-/1/1", "[otimer/0/2000] n1 W[drafts@t3.-.1.1] R[] B[drafts@t3.-:0:0]"),
            ("call:*:outbox:queries:drafts@t.3.-:drafts@t.3.-/1/1", "10101 t1 one=-"),
            ("call:*:outbox:enqueue:drafts@t.3.-/2/2", "[] n1 W[drafts@t3.-.1.2] R[] B[drafts@t3.-:0:0]"),
            ("call:*:outbox:onTimerFired:5", "[] n1 W[drafts@t3.-.1.2] R[] B[drafts@t3.-:0:0]"),
            ("call:*:outbox:onTimerFired:0", "[osend/1/drafts@t3.-.1.2] n2 W[] R[1:drafts@t3.-.1.2:0:r:1] B[drafts@t3.-:-:0]"),
            ("call:*:outbox:onAdded:drafts@t.3.-/1/2", "[] n2 W[] R[1:drafts@t3.-.1.2:0:r:1] B[drafts@t3.-:-:0]"),
            ("call:*:outbox:onAdded:drafts@t.3.-/3/3", "[ocancel/1,otimer/2/2000] n3 W[drafts@t3.-.1.3] R[] B[drafts@t3.-:2:0]"),
            ("call:*:outbox:onTimerFired:2", "[osend/3/drafts@t3.-.1.3] n4 W[] R[3:drafts@t3.-.1.3:0:r:3] B[drafts@t3.-:-:0]"),
            ("call:*:outbox:onAdded:consume@p.4/7/7", "[osend/4/consumeContents@p4.7.7] n5 W[] R[3:drafts@t3.-.1.3:0:r:3,4:consumeContents@p4.7.7:0:r:4] B[drafts@t3.-:-:0]"),
            ("call:*:outbox:onRemoved:drafts@t.3.-", "[ocancel/3] n5 W[] R[4:consumeContents@p4.7.7:0:r:4] B[]"),
            ("call:*:outbox:onRemoved:drafts@t.3.-", "[] n5 W[] R[4:consumeContents@p4.7.7:0:r:4] B[]"),
            ("call:*:outbox:startAll:5", "[] n5 W[] R[4:consumeContents@p4.7.7:0:r:4] B[]"),
            ("call:*:outbox:enqueue:log@g/1/1", "[otimer/5/30000] n6 W[appLog@g.1.1] R[4:consumeContents@p4.7.7:0:r:4] B[appLog@g:5:0]"),
            ("call:*:outbox:andThen", "[ocancel/40] n6 W[appLog@g.1.1] R[4:consumeContents@p4.7.7:0:r:4] B[appLog@g:5:0]"),
        ],
    },
    Case {
        name: "step2_outbox_answers_commit_back_off_and_free_slots",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:outbox:onAdded:consume@p.1/1/1", "[osend/0/consumeContents@p1.1.1] n1 W[] R[0:consumeContents@p1.1.1:0:r:0] B[]"),
            ("call:*:outbox:onAdded:consume@p.2/2/2", "[osend/1/consumeContents@p2.2.2] n2 W[] R[0:consumeContents@p1.1.1:0:r:0,1:consumeContents@p2.2.2:0:r:1] B[]"),
            ("call:*:outbox:onAdded:consume@p.3/3/3", "[osend/2/consumeContents@p3.3.3] n3 W[] R[0:consumeContents@p1.1.1:0:r:0,1:consumeContents@p2.2.2:0:r:1,2:consumeContents@p3.3.3:0:r:2] B[]"),
            ("call:*:outbox:onAdded:consume@p.4/4/4", "[] n3 W[consumeContents@p4.4.4] R[0:consumeContents@p1.1.1:0:r:0,1:consumeContents@p2.2.2:0:r:1,2:consumeContents@p3.3.3:0:r:2] B[]"),
            ("call:*:outbox:onAdded:log@g/1/1", "[otimer/3/30000] n4 W[consumeContents@p4.4.4,appLog@g.1.1] R[0:consumeContents@p1.1.1:0:r:0,1:consumeContents@p2.2.2:0:r:1,2:consumeContents@p3.3.3:0:r:2] B[appLog@g:3:0]"),
            ("call:*:outbox:queries:log@g:log@g/1/1", "10101 t4 one=-"),
            ("call:*:outbox:onAnswer:0:ok", "[ocommit/4/0/applied/consumeContents@p1.1.1/12] n5 W[consumeContents@p4.4.4,appLog@g.1.1] R[4:consumeContents@p1.1.1:0:c:0,1:consumeContents@p2.2.2:0:r:1,2:consumeContents@p3.3.3:0:r:2] B[appLog@g:3:0]"),
            ("call:*:outbox:onAnswer:1:flood", "[otimer/5/200,osend/6/consumeContents@p4.4.4] n7 W[consumeContents@p2.2.2,appLog@g.1.1] R[4:consumeContents@p1.1.1:0:c:0,2:consumeContents@p3.3.3:0:r:2,6:consumeContents@p4.4.4:0:r:6] B[consumeContents@p2:5:1,appLog@g:3:0]"),
            ("call:*:outbox:onAnswer:2:definite", "[ocommit/7/2/rejected/consumeContents@p3.3.3/definite 400 \"BAD\"] n8 W[consumeContents@p2.2.2,appLog@g.1.1] R[4:consumeContents@p1.1.1:0:c:0,7:consumeContents@p3.3.3:0:c:2,6:consumeContents@p4.4.4:0:r:6] B[consumeContents@p2:5:1,appLog@g:3:0]"),
            ("call:*:outbox:commit:6", "[ocommit/8/6/applied/consumeContents@p4.4.4/7] n9 W[consumeContents@p2.2.2,appLog@g.1.1] R[4:consumeContents@p1.1.1:0:c:0,7:consumeContents@p3.3.3:0:c:2,8:consumeContents@p4.4.4:0:c:6] B[consumeContents@p2:5:1,appLog@g:3:0]"),
            ("call:*:outbox:onCommitted:4", "[] n9 W[consumeContents@p2.2.2,appLog@g.1.1] R[7:consumeContents@p3.3.3:0:c:2,8:consumeContents@p4.4.4:0:c:6] B[consumeContents@p2:5:1,appLog@g:3:0]"),
            ("call:*:outbox:backOff:7:7", "[otimer/9/1400] n10 W[consumeContents@p3.3.3,consumeContents@p2.2.2,appLog@g.1.1] R[8:consumeContents@p4.4.4:0:c:6] B[consumeContents@p3:9:7,consumeContents@p2:5:1,appLog@g:3:0]"),
            ("call:*:outbox:advance:8", "[] n11 W[consumeContents@p3.3.3,consumeContents@p2.2.2,appLog@g.1.1] R[10:consumeContents@p4.4.4:0:c:6] B[consumeContents@p3:9:7,consumeContents@p2:5:1,appLog@g:3:0]"),
            ("call:*:outbox:drop:10", "[] n11 W[consumeContents@p3.3.3,consumeContents@p2.2.2,appLog@g.1.1] R[] B[consumeContents@p3:9:7,consumeContents@p2:5:1,appLog@g:3:0]"),
            ("call:*:outbox:onTimerFired:5", "[osend/11/consumeContents@p2.2.2] n12 W[consumeContents@p3.3.3,appLog@g.1.1] R[11:consumeContents@p2.2.2:1:r:11] B[consumeContents@p3:9:7,consumeContents@p2:-:1,appLog@g:3:0]"),
            ("call:*:outbox:onTimerFired:9", "[osend/12/consumeContents@p3.3.3] n13 W[appLog@g.1.1] R[11:consumeContents@p2.2.2:1:r:11,12:consumeContents@p3.3.3:7:r:12] B[consumeContents@p3:-:7,consumeContents@p2:-:1,appLog@g:3:0]"),
            ("call:*:outbox:onTimerFired:3", "[] n13 W[appLog@g.1.1] R[11:consumeContents@p2.2.2:1:r:11,12:consumeContents@p3.3.3:7:r:12] B[consumeContents@p3:-:7,consumeContents@p2:-:1,appLog@g:-:0]"),
        ],
    },
    Case {
        name: "step2_outbox_step_and_held_step_route_by_stage",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:outbox:stepHeld:1:add:log@g:1:1:0", "[] n0 W[] R[] B[]"),
            ("call:*:outbox:stepHeld:1:add:consume@p.1:2:2:0", "[osend/0/consumeContents@p1.2.2] n1 W[] R[0:consumeContents@p1.2.2:0:r:0] B[]"),
            ("call:*:outbox:stepHeld:1:add:consume@p.2:3:3:1", "[] n1 W[] R[0:consumeContents@p1.2.2:0:r:0] B[]"),
            ("call:*:outbox:stepHeld:0:add:locale@g:4:4:1", "[] n1 W[localization@g.4.4] R[0:consumeContents@p1.2.2:0:r:0] B[]"),
            ("call:*:outbox:step:ans:0", "[ocommit/1/0/applied/consumeContents@p1.2.2/14] n2 W[localization@g.4.4] R[1:consumeContents@p1.2.2:0:c:0] B[]"),
            ("call:*:outbox:step:ans:0", "[] n2 W[localization@g.4.4] R[1:consumeContents@p1.2.2:0:c:0] B[]"),
            ("call:*:outbox:step:ok:0", "[] n2 W[localization@g.4.4] R[1:consumeContents@p1.2.2:0:c:0] B[]"),
            ("call:*:outbox:step:ok:1", "[osend/2/localization@g.4.4] n3 W[] R[2:localization@g.4.4:0:r:2] B[]"),
            ("call:*:outbox:step:fail:9:t", "[] n3 W[] R[2:localization@g.4.4:0:r:2] B[]"),
            ("call:*:outbox:step:timer:9", "[] n3 W[] R[2:localization@g.4.4:0:r:2] B[]"),
            ("call:*:outbox:step:rm:consume@p.1", "[] n3 W[] R[2:localization@g.4.4:0:r:2] B[]"),
        ],
    },
    Case {
        name: "step2_one_clock_queries_and_timer_bookkeeping",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:queries:up:0", "0110 now0 due[] early- more[] next[-] head[-] refresh[]"),
            ("call:*:one:timers:account.1.up.5.-.0,refresh.2.up.9.40.1,priority.3.connected.7.-.2", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T3.0.0 R0.- O"),
            ("call:*:one:queries:up:0", "0110 now0 due[] early5 more[] next[-] head[-] refresh[]"),
            ("call:*:one:queries:connected:0", "0110 now0 due[] early7 more[] next[-] head[-] refresh[]"),
            ("call:*:one:addTimer:history:4:up:0:-", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T4.0.1 R0.- O"),
            ("call:*:one:addTimer:refresh:6:connected:0:12", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T5.0.2 R0.- O"),
            ("call:*:one:queries:up:0", "0110 now0 due[history.4.up.0.-.0,refresh.6.con.0.12.1] early0 more[] next[-] head[-] refresh[]"),
            ("call:*:one:dropTimer:account.1.up.5.-.0", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T4.0.2 R0.- O"),
            ("call:*:one:fireOne:history.4.up.0.-.0", "[store] H01100 Q0.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T3.0.2 R0.- O"),
            ("call:*:one:fireAll:refresh.2.up.9.40.1,priority.3.connected.7.-.2", "[+] H01100 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T1.0.2 R0.- O"),
            ("call:*:one:fireResume", "[] H01100 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T1.0.2 R0.- O"),
            ("call:*:one:unchanged", "[] H01100 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T1.0.2 R0.- O"),
            ("call:*:one:withWake", "[wake/-/0] H01100 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T1.0.2 R0.- O"),
            ("call:*:one:withWake", "[] H01100 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T1.0.2 R0.- O"),
            ("call:*:one:then", "[+] H01100 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T1.0.2 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_absorbed_timer_starts_pick_clock_and_wall_deadline",
        config: "main:70:37:100:500",
        steps: &[
            ("call:*:one:absorbOne:account:1:30:-", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T1.0.1 R0.- O"),
            ("call:*:one:absorbOne:priority:2:40:-", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T2.0.2 R0.- O"),
            ("call:*:one:absorbOne:refresh:3:80:3,9", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T3.0.3 R0.- O"),
            ("call:*:one:absorbOne:refresh:4:80:3,9", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T4.0.4 R0.- O"),
            ("call:*:one:absorbOne:outbox:5:20:-", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T5.0.5 R0.- O"),
            ("call:*:one:absorbAdded:6:2000:o:add:drafts@t.3.-:1:1:0", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T6.1.6 R0.- O"),
            ("call:*:one:absorbAdded:7:2000:o:add:drafts@t.3.-:2:2:0", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T7.1.7 R0.- O"),
            ("call:*:one:absorbAdded:8:5:a:launched", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T8.1.8 R0.- O"),
            ("call:*:one:absorbOne:history:9:10:-", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T9.1.9 R0.- O"),
            ("call:*:one:queries:up:0", "0110 now0 due[] early5 more[] next[-] head[-] refresh[]"),
            ("call:*:one:flush:drafts@t.3.-", "[store] H01100 Q0.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T8.0.9 R0.- O"),
            ("call:*:one:flush:drafts@t.3.-", "[] H01100 Q0.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T8.0.9 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_inbox_keeps_and_paces_before_the_start",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:dropNext", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:enqueue:4:h~reset~5", "[+] H01100 Q1.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:pace:-:c~watch~3", "[store] H01100 Q1.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:pace:-:c~push~3~-~1~-~9", "[] H01100 Q1.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:pace:-:a~launched", "[] H01100 Q1.1.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:keep:6:c~watch~4", "[] H01100 Q1.2.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:gate:7:c:watch:5", "[] H01100 Q1.3.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:gate:-:c:push:3:-:1:-:9", "[] H01100 Q1.3.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:gate:-:p:start", "[+] H01100 Q2.3.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:post:8:h:reset:6", "[] H01100 Q2.4.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:queries:up:0", "0111 now0 due[] early- more[+] next[input/4] head[posted.4] refresh[]"),
            ("call:*:one:dropNext", "[] H01100 Q1.4.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:dropNext", "[] H01100 Q0.4.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:dropNext", "[] H01100 Q0.3.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:stored:1:-", "[+] H01101 Q0.3.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:queries:up:0", "0111 now0 due[] early- more[+] next[input/6] head[posted.6] refresh[]"),
            ("call:*:one:dropNext", "[] H01101 Q0.2.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:dropNext", "[] H01101 Q0.1.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:gate:9:c:watch:8", "[+] H01101 Q1.1.1 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:pace:9:c~watch~9", "[] H01101 Q1.1.2 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:dropNext", "[] H01101 Q0.1.2 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:dropNext", "[] H01101 Q0.0.2 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:queries:up:0", "0111 now0 due[] early- more[+] next[launched/-] head[launched] refresh[]"),
        ],
    },
    Case {
        name: "step2_one_hold_keeps_background_wants_until_release",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:holdPost:h:want:preload:5.-.r.10.90.30.x", "pass H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:r:validate:4.-:9", "consumed H01100 Q0.0.0 K0.1.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:stepPriority:start", "[hold/background,ptimer/0/100] H11100 Q0.0.0 K0.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:h:want:preload:5.-.r.10.90.30.x", "consumed H11100 Q0.0.0 K1.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:h:want:preload:5.-.r.10.90.30.x", "consumed H11100 Q0.0.0 K1.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:h:want:view:6.-.r.10.90.30.x", "pass H11100 Q0.0.0 K1.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:h:unwant:preload:7.-.r.10.90.30.x", "pass H11100 Q0.0.0 K1.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:h:want:preload:7.-.r.10.90.30.x", "consumed H11100 Q0.0.0 K2.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:h:unwant:preload:7.-.r.10.90.30.x", "consumed H11100 Q0.0.0 K1.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:r:validate:4.-:9", "consumed H11100 Q0.0.0 K1.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:r:validate:4.-:9", "consumed H11100 Q0.0.0 K1.1.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:r:validate:2.7:9", "consumed H11100 Q0.0.0 K1.2.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:o:add:log@g:1:1:0", "consumed H11100 Q0.0.0 K1.2.0.1.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:o:add:stickers@g:2:2:0", "consumed H11100 Q0.0.0 K1.2.0.2.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:o:add:consume@p.1:3:3:0", "pass H11100 Q0.0.0 K1.2.0.2.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:o:rm:log@g", "pass H11100 Q0.0.0 K1.2.0.1.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:a:launched", "pass H11100 Q0.0.0 K1.2.0.1.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:kept:3,4", "[] H11100 Q0.0.0 K1.2.0.1.0.2 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:queries:up:0", "1110 now0 due[] early- more[] next[-] head[-] refresh[]"),
            ("call:*:one:handBack", "[cread/0/3,cread/0/4] H11100 Q0.0.0 K1.2.0.1.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:release:1", "[H/preload/5.-.r10-90x30,R/2.7,R/4.-,O/installedStickers@g.2.2/false,done/true] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:release:0", "[done/false] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_installed_sets_wait_for_the_account_idle",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:onHost:launch", "[+,+] H11110 Q2.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:release:0", "[done/false] H00110 Q2.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:o:add:stickers@g:2:2:0", "consumed H00110 Q2.0.0 K0.0.0.0.1.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:o:add:masks@g:3:3:0", "consumed H00110 Q2.0.0 K0.0.0.0.2.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:o:add:consume@p.1:4:4:0", "pass H00110 Q2.0.0 K0.0.0.0.2.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:holdPost:o:rm:masks@g", "pass H00110 Q2.0.0 K0.0.0.0.1.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:statusGlue:catchingUp", "[account/catchingUp] H00110 Q2.0.0 K0.0.0.0.1.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:statusGlue:idle", "[account/idle,O/installedStickers@g.2.2/false] H00010 Q2.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_glue_passes_machine_effects_and_priority_hold",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:priorityGlue:timer", "[ptimer/6/9] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:priorityGlue:status", "[idle] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:priorityGlue:hold", "[hold/background] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:priorityGlue:release", "[release/background/true,done/true] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueOne:end", "[endchain/41/5,end/41/false,page/0] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueOne:probe", "[probe/42] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueOne:idle", "[account/idle] H01000 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueOne:catching", "[account/catchingUp] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueOne:settled", "[resetsended] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueOne:history", "[htimer/7/8] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueOne:hold", "[hold/background] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueOne:release", "[release/background/false,done/false] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:glueEffects:end", "[endchain/41/5,end/41/false,page/0]"),
            ("call:*:one:glueEffects:settled", "[resetsended]"),
            ("call:*:one:glueEffects:probe", "[probe/42]"),
            ("call:*:one:glueEffects:history", "[htimer/7/8]"),
            ("call:*:one:holdsChannel:0:4", "00"),
        ],
    },
    Case {
        name: "step2_one_extension_glue_reads_no_page",
        config: "ext:70:37:100:1000",
        steps: &[
            ("call:*:one:queries:up:0", "0000 now0 due[] early- more[] next[-] head[-] refresh[]"),
            ("call:*:one:glueEffects:end", "[endchain/41/5,end/41/false]"),
            ("call:*:one:priorityGlue:hold", "[hold/background] H00101 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_catch_up_page_and_chain_rows",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:pageReport", "pending[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:asRun:p:page:9:0:-", "pending[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:asRun:p:pending:9", "pending[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:asRun:a:launched", "launched H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:refreshPending:1", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:startChain", "[chain,hold/background,ptimer/0/100,page/-] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:page:1:3=5.1,-=4.0,4=2.0:0", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G11.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:name:6,3:6=9.0,3=1.0", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G11.1.[6.3.4].[6.3] T0.0.0 R0.- O"),
            ("call:*:one:name:6:6=9.0", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G11.1.[6.3.4].[6.3] T0.0.0 R0.- O"),
            ("call:*:one:name:8:-", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:pageReport", "page[6.3.4.8].0[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:asRun:p:page:9:0:-", "page[6.3.4.8].0[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:asRun:p:pending:9", "page[6.3.4.8].0[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:refreshPending:0", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:refreshPending:1", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("m:c:reset:3,6:0", "[cread/0/3,cread/1/6]"),
            ("call:*:one:refreshPending:0", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:refreshPending:0", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:preScan:poll", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G11.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:preScan:end", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G10.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:preScan:probe", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G10.1.[6.3.4.8].[6.3.8] T0.0.0 R0.- O"),
            ("call:*:one:preScan:poll", "[chain] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.1. G11.2.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:preScan:idle", "[idle,release/background/false,done/false] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.2.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:preScanAll:probe,end,poll,idle", "[chain,catchingUp,hold/background,ptimer/1/100,idle,release/background/false,done/false] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.3.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:preRun:a:launched", "[] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.3.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:preRun:c:watch:3", "[] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.3.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:beforeRun:p:end", "[] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.3.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:beforeRun:a:launched", "[] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.3.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:afterRun:c:watch:3", "[] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.3.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:afterRun:p:page:3:0:-", "[] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.3.[3.4].[] T0.0.0 R0.- O"),
            ("call:*:one:afterRun:a:launched", "[] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.1. G11.3.[3.4].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_stored_state_starts_and_filters_kept_holes",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:gate:1:l:want:1.2.3.4", "[store] H01100 Q0.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:gate:2:l:want:5.6.7.8", "[] H01100 Q0.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:gate:3:l:unwant:5.6.7.8", "[] H01100 Q0.3.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:stored:0:-", "[] H01100 Q0.3.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:stored:1:1.2.3.4", "[+] H01101 Q0.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:stored:1:-", "[] H01101 Q0.2.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_input_machine_and_run_rows",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:stepMachine:f:want:reply.3:1:1", "[fsend/0/reply.3/1]"),
            ("call:*:one:stepNow:p:start", "[hold/background,ptimer/0/100] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:stepNow:c:watch:3", "[ctimer/0/1000] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:stepNow:a:launched", "[chain,page/-,poll/0] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:run", "[] H11100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:enqueue:1:p~end", "[+] H11100 Q1.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:enqueue:2:p~idle", "[+] H11100 Q2.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:run", "[+] H11100 Q1.0.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:run", "[idle,release/background/false,done/false] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.0. G01.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:run", "[] H01100 Q0.0.0 K0.0.0.0.0.0 Pidle.0.0. G01.1.[].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_one_pure_helpers_of_the_coordinator_and_launch",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:rank:-:-", "0 "),
            ("call:*:one:rank:-:1", "1 1"),
            ("call:*:one:rank:1:-", "0 1"),
            ("call:*:one:rank:1,2:1,3", "1 1.3"),
            ("call:*:one:rank:2,0:1,9", "0 2.0"),
            ("call:*:one:rank:1,1:1,1", "0 1.1"),
            ("call:*:one:naming:3=5.0,4=2.0:3,9,3", "3=5.0 u[9]"),
            ("call:*:one:rankedFirstPage:3=5.0,-=7.0,4=1.0:9,4,8:9=6.0,4=8.0:2", "4.8"),
            ("call:*:one:rankedFirstPage:3=5.0,4=1.0:3,8:3=9.0=1:20", "4.8"),
            ("call:*:one:beforeStartOf:a:launched", "runs"),
            ("call:*:one:beforeStartOf:p:start", "runs"),
            ("call:*:one:beforeStartOf:c:long:3:-:1:-:0", "dropped"),
            ("call:*:one:beforeStartOf:c:watch:3", "kept"),
            ("call:*:one:givenAtStart:-:l:want:1.2.3.4", "1"),
            ("call:*:one:givenAtStart:1.2.3.4:l:want:1.2.3.4", "1"),
            ("call:*:one:givenAtStart:1.2.3.4:l:want:5.6.7.8", "0"),
            ("call:*:one:givenAtStart:1.2.3.4:l:unwant:5.6.7.8", "1"),
            ("call:*:one:keys:1.-:2.-", "1"),
            ("call:*:one:keys:2.-:1.-", "0"),
            ("call:*:one:keys:1.-:1.4", "1"),
            ("call:*:one:keys:1.4:1.-", "0"),
            ("call:*:one:keys:1.4:1.5", "1"),
            ("call:*:one:keys:1.5:1.4", "0"),
            ("call:*:one:keys:1.-:1.-", "0"),
            ("call:*:one:kind:reply:stickers", "0 1"),
            ("call:*:one:kind:message:masks", "1 1"),
            ("call:*:one:kind:story:emoji", "2 1"),
            ("call:*:one:kind:topic:pinned", "3 0"),
            ("call:*:one:kind:emoji:gifs", "4 0"),
            ("call:*:one:timerInput:account:1", "atimer1 1 account"),
            ("call:*:one:timerInput:channels:2", "ctimer2 2 channels"),
            ("call:*:one:timerInput:chatList:3", "ltimer3 3 chatList"),
            ("call:*:one:timerInput:history:4", "htimer4 4 history"),
            ("call:*:one:timerInput:topicList:5", "ttimer5 5 topicList"),
            ("call:*:one:timerInput:readState:6", "rtimer6 6 readState"),
            ("call:*:one:timerInput:outbox:7", "otimer7 7 outbox"),
            ("call:*:one:timerInput:priority:8", "ptimer8 8 priority"),
            ("call:*:one:timerInput:refs:9", "ftimer9 9 refs"),
            ("call:*:one:timerInput:counters:10", "ntimer10 10 counters"),
            ("call:*:one:timerInput:refresh:11", "xtimer11 11 refresh"),
            ("call:*:one:refreshSends", "4,6"),
            ("call:*:one:observe:3:12", "observe3.12.17"),
            ("call:*:one:observe:4:-", "observe4.-.17"),
            ("call:*:one:host:1:2:3:run", "0 - 00"),
            ("call:*:one:host:1:2:3:launch", "2 made.priority 00"),
            ("call:*:one:host:1:2:3:stored", "0 - 00"),
            ("call:*:one:host:1:2:3:wake", "0 - 00"),
        ],
    },
    Case {
        name: "step2_one_host_launch_and_step_through_the_clocks",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:one:launchRefresh", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:onHost:enable", "[] H01100 Q0.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:onHost:launch", "[+,+,launch/true] H11110 Q2.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:launchRefresh", "[] H11110 Q2.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:onHost:launch", "[+] H11110 Q3.0.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R0.- O"),
            ("call:*:one:onHost:foreground", "[store] H11110 Q3.1.0 K0.0.0.0.0.0 PcatchingUp.0.0. G00.0.[].[] T0.0.0 R1.100 O"),
            ("call:*:one:stepInput:run", "[hold/background,refresh/true,ptimer/0/100,+] H11110 Q2.1.0 K0.0.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R1.100 O"),
            ("call:*:one:stepInput:host:conn:1", "[] H11110 Q2.1.0 K0.0.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R1.100 O"),
            ("call:*:one:stepInput:post:5:c:watch:3", "[] H11110 Q2.2.0 K0.0.0.0.0.0 PcatchingUp.1.0. G00.0.[].[] T0.0.0 R1.100 O"),
            ("call:*:one:step:10:20:30:run", "[chain,page/-,poll/0,+,wake/-/100] H11110 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R1.100 O"),
            ("call:*:one:step:11:21:31:host:wake", "[] H11110 Q1.2.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R1.100 O"),
            ("call:*:one:step:12:22:32:post:6:p:idle", "[+] H11110 Q2.2.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R1.100 O"),
            ("call:*:one:step:5000:5000:5000:run", "[+,wake/-/-] H11110 Q1.3.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R0.- O"),
            ("call:*:one:rerank", "[] H11110 Q1.3.0 K0.0.0.0.0.0 PcatchingUp.1.0. G01.1.[].[] T0.0.0 R0.- O"),
        ],
    },
    Case {
        name: "step2_priority_hold_reads_of_the_channel_machine",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:priority:queries:3:0", "000 - []"),
            ("m:c:reset:3,4:0", "[cread/0/3,cread/1/4]"),
            ("call:*:priority:queries:3:0", "010 3 [3]"),
            ("call:*:priority:queries:3:1", "010 - [3]"),
            ("call:*:priority:queries:4:1", "010 4 [4]"),
            ("call:*:priority:onChainStarted", "[hold/background,ptimer/0/10000] catchingUp.0001 [] [] 0.1"),
            ("call:*:priority:queries:3:0", "011 3 [3]"),
            ("m:p:page:3:0:-", "[]"),
            ("call:*:priority:queries:3:0", "010 3 [3]"),
            ("call:*:priority:queries:4:1", "011 4 [4]"),
        ],
    },
    Case {
        name: "step2_priority_direct_rows_report_status_and_release_once",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:priority:settle", "[] catchingUp.0000 [] [] -.0"),
            ("call:*:priority:release:0", "[] catchingUp.0000 [] [] -.0"),
            ("call:*:priority:onTimerFired:0", "[] catchingUp.0000 [] [] -.0"),
            ("call:*:priority:onChainStarted", "[hold/background,ptimer/0/10000] catchingUp.0001 [] [] 0.1"),
            ("call:*:priority:onChainStarted", "[] catchingUp.0001 [] [] 0.1"),
            ("call:*:priority:onTimerFired:3", "[] catchingUp.0001 [] [] 0.1"),
            ("call:*:priority:onTimerFired:0", "[release/background/true] catchingUp.0000 [] [] -.1"),
            ("call:*:priority:onIdle", "[idle] idle.1000 [] [] -.1"),
            ("call:*:priority:onIdle", "[] idle.1000 [] [] -.1"),
            ("call:*:priority:onChainStarted", "[catchingUp,hold/background,ptimer/1/10000] catchingUp.0001 [] [] 1.2"),
            ("call:*:priority:release:0", "[release/background/false] catchingUp.0000 [] [] -.2"),
            ("call:*:priority:release:1", "[] catchingUp.0000 [] [] -.2"),
            ("m:p:start", "[hold/background,ptimer/2/10000]"),
            ("m:p:end", "[]"),
            ("m:p:page:-:0:-", "[chatListCurrent,release/background/false]"),
            ("call:*:priority:settle", "[] chatListCurrent.1100 [] [] -.3"),
        ],
    },
    Case {
        name: "step2_priority_host_exports_classes_and_read_hold",
        config: "main:70:37:100:1000",
        steps: &[
            ("call:*:priority:host:0:500:0:3", "[hold/background,ptimer/0/500] catchingUp.0001 [] [] 0.1 0 0"),
            ("call:*:priority:host:1:500:0:3", "[] catchingUp.0000 [] [] -.0 0 0"),
            ("call:*:priority:classes:preload:log:0", "11101010"),
            ("call:*:priority:classes:validation:stickers:0", "01001010"),
            ("call:*:priority:classes:view:drafts:1", "01001010"),
            ("call:*:priority:classes:opener:drafts:0", "00000010"),
            ("call:*:priority:readHeld:1:changed:3.-:9", "[rpush/0/3.-/9]"),
            ("call:*:priority:readHeld:1:validate:4.-:9", "[]"),
            ("call:*:priority:readHeld:0:validate:5.-:9", "[rvalidate/0/5.-]"),
        ],
    },
];

#[test]
fn step2_account_first_launch_retries_batch_until_record_commits_then_polls() {
    check("step2_account_first_launch_retries_batch_until_record_commits_then_polls");
}

#[test]
fn step2_account_batches_absorb_pushes_and_hold_gaps_until_the_wait_ends() {
    check("step2_account_batches_absorb_pushes_and_hold_gaps_until_the_wait_ends");
}

#[test]
fn step2_account_session_reset_commits_unguarded_then_polls() {
    check("step2_account_session_reset_commits_unguarded_then_polls");
}

#[test]
fn step2_account_push_without_stored_state_polls() {
    check("step2_account_push_without_stored_state_polls");
}

#[test]
fn step2_account_events_dispatch_then_gap_wait_drops_later_push() {
    check("step2_account_events_dispatch_then_gap_wait_drops_later_push");
}

#[test]
fn step2_account_barriers_join_probe_and_follow_queued_customs() {
    check("step2_account_barriers_join_probe_and_follow_queued_customs");
}

#[test]
fn step2_account_barrier_waits_behind_two_customs_before_probing() {
    check("step2_account_barrier_waits_behind_two_customs_before_probing");
}

#[test]
fn step2_account_barrier_rotates_behind_batch_and_ignores_stale_probe() {
    check("step2_account_barrier_rotates_behind_batch_and_ignores_stale_probe");
}

#[test]
fn step2_account_prebuilt_replay_dispatches_events_before_custom_work() {
    check("step2_account_prebuilt_replay_dispatches_events_before_custom_work");
}

#[test]
fn step2_account_launch_replaces_queued_batch_and_rejected_difference_restarts() {
    check("step2_account_launch_replaces_queued_batch_and_rejected_difference_restarts");
}

#[test]
fn step2_account_slices_resets_too_long_and_duplicate_auth_key() {
    check("step2_account_slices_resets_too_long_and_duplicate_auth_key");
}

#[test]
fn step2_account_channel_resets_ended_early_join_the_chain_events() {
    check("step2_account_channel_resets_ended_early_join_the_chain_events");
}

#[test]
fn step2_account_failures_back_off_and_stale_tokens_change_nothing() {
    check("step2_account_failures_back_off_and_stale_tokens_change_nothing");
}

#[test]
fn step2_account_first_launch_commit_is_followed_by_a_difference() {
    check("step2_account_first_launch_commit_is_followed_by_a_difference");
}

#[test]
fn step2_account_extension_keeps_date_and_seq_and_delivers_no_events() {
    check("step2_account_extension_keeps_date_and_seq_and_delivers_no_events");
}

#[test]
fn step2_account_extension_without_stored_state_goes_idle() {
    check("step2_account_extension_without_stored_state_goes_idle");
}

#[test]
fn step2_account_extension_ends_on_too_long_or_duplicate_key_and_restarts_on_rejection() {
    check("step2_account_extension_ends_on_too_long_or_duplicate_key_and_restarts_on_rejection");
}

#[test]
fn step2_account_extension_waits_behind_custom_and_retries_first_page_answer() {
    check("step2_account_extension_waits_behind_custom_and_retries_first_page_answer");
}

#[test]
fn step2_channel_account_reset_settles_after_commit_and_private_exclusion() {
    check("step2_channel_account_reset_settles_after_commit_and_private_exclusion");
}

#[test]
fn step2_channel_rejected_reset_reads_again_and_private_answer_excludes() {
    check("step2_channel_rejected_reset_reads_again_and_private_answer_excludes");
}

#[test]
fn step2_channel_view_polls_stop_retrying_without_watchers() {
    check("step2_channel_view_polls_stop_retrying_without_watchers");
}

#[test]
fn step2_channel_too_long_hint_answer_and_store_changes() {
    check("step2_channel_too_long_hint_answer_and_store_changes");
}

#[test]
fn step2_channel_view_timer_firing_during_retry_is_dropped_and_never_rearmed() {
    check("step2_channel_view_timer_firing_during_retry_is_dropped_and_never_rearmed");
}

#[test]
fn step2_channel_extension_ignores_views_and_opens() {
    check("step2_channel_extension_ignores_views_and_opens");
}

#[test]
fn step2_channel_partial_and_rejected_differences_continue_from_the_store() {
    check("step2_channel_partial_and_rejected_differences_continue_from_the_store");
}

#[test]
fn step2_channel_unreachable_channels_ask_nothing() {
    check("step2_channel_unreachable_channels_ask_nothing");
}

#[test]
fn step2_channel_private_dialog_settles_the_remaining_account_reset() {
    check("step2_channel_private_dialog_settles_the_remaining_account_reset");
}

#[test]
fn step2_history_preload_has_three_slots_and_opener_preempts() {
    check("step2_history_preload_has_three_slots_and_opener_preempts");
}

#[test]
fn step2_history_reconciling_opener_confirms_backs_off_and_pauses() {
    check("step2_history_reconciling_opener_confirms_backs_off_and_pauses");
}

#[test]
fn step2_history_confirmation_failures_back_off_or_pause() {
    check("step2_history_confirmation_failures_back_off_or_pause");
}

#[test]
fn step2_history_unwanted_keys_cancel_the_running_request() {
    check("step2_history_unwanted_keys_cancel_the_running_request");
}

#[test]
fn step2_history_commit_outlives_unwant_and_reset_peer_lifts_pause() {
    check("step2_history_commit_outlives_unwant_and_reset_peer_lifts_pause");
}

#[test]
fn step2_counters_arrival_batches_topics_before_chats_and_reasks_unsettled() {
    check("step2_counters_arrival_batches_topics_before_chats_and_reasks_unsettled");
}

#[test]
fn step2_counters_limit_three_and_fill_read_all_order() {
    check("step2_counters_limit_three_and_fill_read_all_order");
}

#[test]
fn step2_counters_confirmation_failure_backs_off_and_definite_error_ends_keys() {
    check("step2_counters_confirmation_failure_backs_off_and_definite_error_ends_keys");
}

#[test]
fn step2_counters_reask_delay_and_settle_timers() {
    check("step2_counters_reask_delay_and_settle_timers");
}

#[test]
fn step2_outbox_limit_merges_wants_and_backs_off_a_failed_slot() {
    check("step2_outbox_limit_merges_wants_and_backs_off_a_failed_slot");
}

#[test]
fn step2_outbox_delays_cancel_superseded_requests_and_hold_background() {
    check("step2_outbox_delays_cancel_superseded_requests_and_hold_background");
}

#[test]
fn step2_outbox_cancelling_tags_fold_the_running_range() {
    check("step2_outbox_cancelling_tags_fold_the_running_range");
}

#[test]
fn step2_outbox_one_pending_sync_queues_and_removal_cancels() {
    check("step2_outbox_one_pending_sync_queues_and_removal_cancels");
}

#[test]
fn step2_outbox_three_slots_bound_distinct_queues() {
    check("step2_outbox_three_slots_bound_distinct_queues");
}

#[test]
fn step2_one_keeps_inputs_until_stored_state_and_filters_chat_list_holes() {
    check("step2_one_keeps_inputs_until_stored_state_and_filters_chat_list_holes");
}

#[test]
fn step2_one_paces_page_positions_around_the_start() {
    check("step2_one_paces_page_positions_around_the_start");
}

#[test]
fn step2_one_page_commit_observes_positions_before_its_commit() {
    check("step2_one_page_commit_observes_positions_before_its_commit");
}

#[test]
fn step2_one_launch_runs_hold_before_account_and_starts_refresh_once() {
    check("step2_one_launch_runs_hold_before_account_and_starts_refresh_once");
}

#[test]
fn step2_one_extension_ignores_pages_and_has_no_hold() {
    check("step2_one_extension_ignores_pages_and_has_no_hold");
}

#[test]
fn step2_one_hold_cap_releases_on_connected_time() {
    check("step2_one_hold_cap_releases_on_connected_time");
}

#[test]
fn step2_one_release_offers_every_kept_want_in_order() {
    check("step2_one_release_offers_every_kept_want_in_order");
}

#[test]
fn step2_one_account_idle_releases_before_the_cap() {
    check("step2_one_account_idle_releases_before_the_cap");
}

#[test]
fn step2_one_keeps_off_page_channel_resets_until_the_page_or_release() {
    check("step2_one_keeps_off_page_channel_resets_until_the_page_or_release");
}

#[test]
fn step2_one_outbox_flush_fires_only_named_delays() {
    check("step2_one_outbox_flush_fires_only_named_delays");
}

#[test]
fn step2_one_foreground_before_start_keeps_refresh_hold_and_resume_deadline() {
    check("step2_one_foreground_before_start_keeps_refresh_hold_and_resume_deadline");
}

#[test]
fn step2_one_names_reset_channels_on_the_page_and_asks_owed_once() {
    check("step2_one_names_reset_channels_on_the_page_and_asks_owed_once");
}

#[test]
fn step2_one_foreground_rearms_refresh_timers_by_wall_clock() {
    check("step2_one_foreground_rearms_refresh_timers_by_wall_clock");
}

#[test]
fn step2_one_foreground_after_cap_releases_and_reports_the_next_wake() {
    check("step2_one_foreground_after_cap_releases_and_reports_the_next_wake");
}

#[test]
fn step2_one_head_names_posted_and_fired_inputs() {
    check("step2_one_head_names_posted_and_fired_inputs");
}

#[test]
fn step2_one_chain_end_waits_for_the_current_generation() {
    check("step2_one_chain_end_waits_for_the_current_generation");
}

#[test]
fn step2_one_page_commit_after_start_and_reset_settling() {
    check("step2_one_page_commit_after_start_and_reset_settling");
}

#[test]
fn step2_one_holes_keep_chat_list_stale_until_channel_resets_end() {
    check("step2_one_holes_keep_chat_list_stale_until_channel_resets_end");
}

#[test]
fn step2_one_private_reset_off_page_settles_while_held() {
    check("step2_one_private_reset_off_page_settles_while_held");
}

#[test]
fn step2_account_sequencing_helpers_classify_spans_by_value_and_hole() {
    check("step2_account_sequencing_helpers_classify_spans_by_value_and_hole");
}

#[test]
fn step2_account_group_projections_keep_each_kind_and_sort_by_end_or_date() {
    check("step2_account_group_projections_keep_each_kind_and_sort_by_end_or_date");
}

#[test]
fn step2_account_difference_plans_and_answer_predicates() {
    check("step2_account_difference_plans_and_answer_predicates");
}

#[test]
fn step2_account_entry_classes_and_running_tokens() {
    check("step2_account_entry_classes_and_running_tokens");
}

#[test]
fn step2_account_queue_placement_helpers() {
    check("step2_account_queue_placement_helpers");
}

#[test]
fn step2_account_head_building_blocks_move_one_token_each() {
    check("step2_account_head_building_blocks_move_one_token_each");
}

#[test]
fn step2_account_effects_for_the_head_and_cycle_ends() {
    check("step2_account_effects_for_the_head_and_cycle_ends");
}

#[test]
fn step2_account_difference_chain_through_direct_handlers() {
    check("step2_account_difference_chain_through_direct_handlers");
}

#[test]
fn step2_account_reset_and_first_launch_handlers() {
    check("step2_account_reset_and_first_launch_handlers");
}

#[test]
fn step2_account_commit_outcomes_by_direct_handlers() {
    check("step2_account_commit_outcomes_by_direct_handlers");
}

#[test]
fn step2_account_custom_barrier_and_probe_handlers() {
    check("step2_account_custom_barrier_and_probe_handlers");
}

#[test]
fn step2_account_extension_handlers_end_the_poll_without_events() {
    check("step2_account_extension_handlers_end_the_poll_without_events");
}

#[test]
fn step2_account_policy_entry_points_dispatch_by_kind() {
    check("step2_account_policy_entry_points_dispatch_by_kind");
}

#[test]
fn step2_channel_sequencing_and_plan_helpers() {
    check("step2_channel_sequencing_and_plan_helpers");
}

#[test]
fn step2_channel_building_blocks_run_one_request_at_a_time() {
    check("step2_channel_building_blocks_run_one_request_at_a_time");
}

#[test]
fn step2_channel_reset_asks_and_context_settle() {
    check("step2_channel_reset_asks_and_context_settle");
}

#[test]
fn step2_channel_direct_answer_and_commit_rows() {
    check("step2_channel_direct_answer_and_commit_rows");
}

#[test]
fn step2_channel_view_and_store_rows() {
    check("step2_channel_view_and_store_rows");
}

#[test]
fn step2_channel_step_routes_by_awaited_token() {
    check("step2_channel_step_routes_by_awaited_token");
}

#[test]
fn step2_channel_extension_ignores_view_inputs() {
    check("step2_channel_extension_ignores_view_inputs");
}

#[test]
fn step2_counters_queries_and_plans_read_the_initial_machine() {
    check("step2_counters_queries_and_plans_read_the_initial_machine");
}

#[test]
fn step2_counters_want_bookkeeping_puts_back_only_free_shown_slots() {
    check("step2_counters_want_bookkeeping_puts_back_only_free_shown_slots");
}

#[test]
fn step2_counters_arrivals_and_visibility_drive_the_quiet_and_cap_timers() {
    check("step2_counters_arrivals_and_visibility_drive_the_quiet_and_cap_timers");
}

#[test]
fn step2_counters_reask_settle_and_stats_reports() {
    check("step2_counters_reask_settle_and_stats_reports");
}

#[test]
fn step2_counters_jumps_read_alls_and_commit_results() {
    check("step2_counters_jumps_read_alls_and_commit_results");
}

#[test]
fn step2_counters_definite_confirmation_errors_end_shown_keys() {
    check("step2_counters_definite_confirmation_errors_end_shown_keys");
}

#[test]
fn step2_history_initial_state_host_step_and_host_effects() {
    check("step2_history_initial_state_host_step_and_host_effects");
}

#[test]
fn step2_history_start_and_preempt_queries_see_one_fill_per_key() {
    check("step2_history_start_and_preempt_queries_see_one_fill_per_key");
}

#[test]
fn step2_history_page_commits_directly_or_confirms_stored_candidates() {
    check("step2_history_page_commits_directly_or_confirms_stored_candidates");
}

#[test]
fn step2_history_answers_back_off_or_pause_the_entry() {
    check("step2_history_answers_back_off_or_pause_the_entry");
}

#[test]
fn step2_history_step_and_held_step_route_by_stage() {
    check("step2_history_step_and_held_step_route_by_stage");
}

#[test]
fn step2_outbox_tag_rules_queue_keys_and_range_helpers() {
    check("step2_outbox_tag_rules_queue_keys_and_range_helpers");
}

#[test]
fn step2_outbox_enqueue_delays_supersede_and_remove() {
    check("step2_outbox_enqueue_delays_supersede_and_remove");
}

#[test]
fn step2_outbox_answers_commit_back_off_and_free_slots() {
    check("step2_outbox_answers_commit_back_off_and_free_slots");
}

#[test]
fn step2_outbox_step_and_held_step_route_by_stage() {
    check("step2_outbox_step_and_held_step_route_by_stage");
}

#[test]
fn step2_one_clock_queries_and_timer_bookkeeping() {
    check("step2_one_clock_queries_and_timer_bookkeeping");
}

#[test]
fn step2_one_absorbed_timer_starts_pick_clock_and_wall_deadline() {
    check("step2_one_absorbed_timer_starts_pick_clock_and_wall_deadline");
}

#[test]
fn step2_one_inbox_keeps_and_paces_before_the_start() {
    check("step2_one_inbox_keeps_and_paces_before_the_start");
}

#[test]
fn step2_one_hold_keeps_background_wants_until_release() {
    check("step2_one_hold_keeps_background_wants_until_release");
}

#[test]
fn step2_one_installed_sets_wait_for_the_account_idle() {
    check("step2_one_installed_sets_wait_for_the_account_idle");
}

#[test]
fn step2_one_glue_passes_machine_effects_and_priority_hold() {
    check("step2_one_glue_passes_machine_effects_and_priority_hold");
}

#[test]
fn step2_one_extension_glue_reads_no_page() {
    check("step2_one_extension_glue_reads_no_page");
}

#[test]
fn step2_one_catch_up_page_and_chain_rows() {
    check("step2_one_catch_up_page_and_chain_rows");
}

#[test]
fn step2_one_stored_state_starts_and_filters_kept_holes() {
    check("step2_one_stored_state_starts_and_filters_kept_holes");
}

#[test]
fn step2_one_input_machine_and_run_rows() {
    check("step2_one_input_machine_and_run_rows");
}

#[test]
fn step2_one_pure_helpers_of_the_coordinator_and_launch() {
    check("step2_one_pure_helpers_of_the_coordinator_and_launch");
}

#[test]
fn step2_one_host_launch_and_step_through_the_clocks() {
    check("step2_one_host_launch_and_step_through_the_clocks");
}

#[test]
fn step2_priority_hold_reads_of_the_channel_machine() {
    check("step2_priority_hold_reads_of_the_channel_machine");
}

#[test]
fn step2_priority_direct_rows_report_status_and_release_once() {
    check("step2_priority_direct_rows_report_status_and_release_once");
}

#[test]
fn step2_priority_host_exports_classes_and_read_hold() {
    check("step2_priority_host_exports_classes_and_read_hold");
}
