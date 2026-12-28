mod common;

const SERIAL: &str = "old/back/0/reject/1/-/0/-/1/0/0/latest/-/-/-/-";
const GROUP_POLICY: &str = "refs/0/1/1/old/back/0/0/-";

fn assert_steps(probe: &str, policy: &str, steps: &[(impl AsRef<str>, impl AsRef<str>)]) {
    let commands: Vec<_> = steps.iter().map(|(command, _)| command.as_ref()).collect();
    let input = format!("{policy};{}", commands.join(";"));
    let output = common::run(probe, &[&input]);
    let rows: Vec<_> = output[0].split(';').collect();
    assert_eq!(rows.len(), steps.len(), "{probe}, policy {policy}");
    for (i, (row, (command, expected))) in rows.iter().zip(steps).enumerate() {
        assert_eq!(
            *row,
            expected.as_ref(),
            "{probe}, policy {policy}, step {} ({})",
            i + 1,
            command.as_ref()
        );
    }
}

#[test]
fn retry_delay_saturates_without_losing_failure_count_and_success_resets_it() {
    let delays = [
        200, 400, 600, 800, 1000, 1200, 1400, 1600, 1800, 2000, 2200, 2400, 2600, 2800, 3000, 3200,
        3400, 3600, 3800, 4000, 4200, 4400, 4600, 4800, 5000, 5000,
    ];
    let mut steps = vec![("want:41:700".to_owned(), "send:0:41=700[]".to_owned())];
    for (attempt, delay) in delays.into_iter().enumerate() {
        let token = 2 * attempt;
        let failures = attempt + 1;
        let timer = token + 1;
        let next = token + 2;
        let outcome = if attempt % 2 == 0 { "fail" } else { "reject" };
        steps.extend([
            (
                format!("reply:{token}:0:{outcome}"),
                format!("timer:{timer}:{delay}"),
            ),
            ("waits".to_owned(), format!("41:{timer}:{failures}:false")),
            ("jobs".to_owned(), String::new()),
            (format!("fire:{timer}"), format!("send:{next}:41=700[]")),
            (
                "jobs".to_owned(),
                format!("{next}:0:{failures}:false[41=700]"),
            ),
        ]);
    }
    steps.extend(
        [
            ("reply:52:0:done", "done:41=700"),
            ("waits", ""),
            ("fire:51", ""),
            ("want:41:701", "send:53:41=701[]"),
            ("jobs", "53:0:0:false[41=701]"),
            ("reply:53:0:fail", "timer:54:200"),
            ("waits", "41:54:1:false"),
        ]
        .map(|(command, expected)| (command.to_owned(), expected.to_owned())),
    );
    assert_steps(
        "SchedulerCalls",
        "old/back/0/retry/1/-/0/-/1/0/0/latest/-/-/-/-",
        &steps,
    );
}

#[test]
fn atomic_commit_and_unwant_respect_input_order_before_dispatching_waiting_work() {
    let before = [("want:41:100", "send:0:41=100[]"), ("want:52:200", "")];
    let commit_first = [
        (
            "atomic/reply:0:0:commit,unwant:41,timer:41:0",
            "advance:0:1:41+timer:2:0",
        ),
        ("queue", "52=200"),
        ("jobs", "1:c:0:false[41=100]"),
        ("reply:0:0:fail", ""),
        ("reply:1:0:done", ""),
        ("fire:2", "fired:2:41"),
        ("reply:1:c:done", "done:41=100+send:3:52=200[]"),
        ("reply:3:0:done", "done:52=200"),
        ("capacity/0", "0:false:4"),
    ];
    let unwant_first = [
        (
            "atomic/unwant:41,reply:0:0:commit,timer:41:0",
            "cancel:0+timer:1:0+send:2:52=200[]",
        ),
        ("queue", ""),
        ("jobs", "2:0:0:false[52=200]"),
        ("reply:0:0:fail", ""),
        ("reply:1:c:done", ""),
        ("fire:1", "fired:1:41"),
        ("reply:2:0:done", "done:52=200"),
        ("capacity/0", "0:false:3"),
    ];
    for after in [commit_first.as_slice(), unwant_first.as_slice()] {
        assert_steps(
            "SchedulerCalls",
            SERIAL,
            &[before.as_slice(), after].concat(),
        );
    }
}

#[test]
fn dispatch_uses_the_oldest_ready_policy_again_after_each_group_fills() {
    let policy = format!(
        "0/0/latest;{GROUP_POLICY};\
         1=refs/7/0/1/rank/back/0/0/-,2=refs/1/1/1/rank/back/0/0/-,\
         3=refs/1/1/1/old/back/0/0/-,4=refs/2/1/1/old/back/0/0/-,\
         5=refs/3/1/1/old/back/0/0/-;-;-;-"
    );
    assert_steps(
        "SchedBoundaryCalls",
        &policy,
        &[
            ("apply/want:1:0", ""),
            ("apply/want:2:90", ""),
            ("apply/want:3:20", ""),
            ("apply/want:4:80", ""),
            ("apply/want:5:30", ""),
            ("status/1/0", "true:false:false:0:false"),
            ("hold:refs:0", "send:0:3=20[]+send:1:4=80[]+send:2:5=30[]"),
            ("queue", "1=0,2=90"),
            ("status/2/90", "true:false:false:0:false"),
            ("capacity/7", "0:true:3"),
            ("reply:1:0:done", "done:4=80"),
            ("reply:0:0:done", "done:3=20+send:3:2=90[]"),
            ("queue", "1=0"),
            ("jobs", "2:0:0:false[5=30],3:0:0:false[2=90]"),
        ],
    );
}

#[test]
fn a_batch_takes_its_ready_members_in_queue_order_without_expanding_their_batches() {
    let policy = format!(
        "0/0/latest;{GROUP_POLICY};11=refs/2/1/1/old/back/0/0/-,\
         20=refs/1/1/1/old/back/0/0/-,21=refs/1/1/1/old/back/0/0/-,\
         30=visible/3/1/1/old/back/0/0/-;-;-;10:21,10:30,10:11,10:40,40:50"
    );
    assert_steps(
        "SchedBoundaryCalls",
        &policy,
        &[
            ("want:20:400", "send:0:20=400[]"),
            ("hold:visible:1", ""),
            (
                "atomic/want:10:100,want:40:500,want:21:410,want:30:470,want:11:110,want:50:600",
                "send:1:10=100[40=500,11=110]",
            ),
            ("queue", "21=410,30=470,50=600"),
            (
                "jobs",
                "0:0:0:false[20=400],1:0:0:false[10=100,40=500,11=110]",
            ),
            ("capacity/2", "0:true:2"),
            ("status/11/110", "false:true:false:0:false"),
            ("hold:visible:0", "send:2:30=470[]"),
            ("queue", "21=410,50=600"),
            ("reply:0:0:done", "done:20=400+send:3:21=410[]"),
            ("reply:1:0:done", "done:10=100+send:4:50=600[]"),
            ("capacity/2", "0:false:5"),
            ("queue", ""),
        ],
    );
}

#[test]
fn zero_millisecond_lease_cooldown_and_domain_timer_each_require_their_own_fire() {
    assert_steps(
        "SchedulerCalls",
        "old/back/0/reject/1/0/0/0/1/0/0/latest/-/-/-/-",
        &[
            ("want:41:100", "send:0:41=100[]+timer:0:0"),
            ("want:52:200", ""),
            ("timer:41:0", "timer:1:0"),
            ("fire:1", "fired:1:41"),
            ("capacity/0", "1:true:2"),
            ("fire:0", "send:2:52=200[]+timer:2:0"),
            ("want:41:110", ""),
            ("reply:0:0:done", "done:41=100+timer:3:0"),
            ("waits", "41:3:0:true"),
            ("fire:0", ""),
            ("fire:3", ""),
            ("waits", ""),
            ("queue", "41=110"),
            ("fire:2", "send:4:41=110[]+timer:4:0"),
            ("jobs", "2:0:0:true[52=200],4:0:0:false[41=110]"),
            ("reply:2:0:done", "done:52=200+timer:5:0"),
            ("fire:5", ""),
            ("fire:1", ""),
            ("waits", ""),
            ("capacity/0", "1:true:6"),
        ],
    );
}

#[test]
fn a_failed_commit_retries_the_batch_and_a_later_again_can_replace_its_primary_with_zero() {
    assert_steps(
        "SchedulerCalls",
        "old/back/0/reject/1/-/0/-/1/0/0/latest/-/-/11,12/-",
        &[
            ("atomic/want:11:30,want:12:50", "send:0:11=30[12=50]"),
            ("reply:0:0:next:0", "advance:0:1:11"),
            ("reply:0:0:done", ""),
            ("reply:1:0:commit", "advance:1:2:11"),
            ("want:17:70", ""),
            ("reply:2:0:again:0:0", ""),
            ("reply:2:c:fail", "timer:3:200+send:4:17=70[]"),
            ("queue", "11=30,12=50"),
            ("waits", "11:3:1:false,12:3:1:false"),
            ("fire:3", ""),
            ("reply:4:0:done", "done:17=70+send:5:11=30[12=50]"),
            ("jobs", "5:0:1:false[11=30,12=50]"),
            ("reply:5:0:commit", "advance:5:6:11"),
            ("reply:6:c:again:0:0", "send:7:11=0[12=50]"),
            ("jobs", "7:0:0:false[11=0,12=50]"),
            ("waits", ""),
            ("reply:6:c:done", ""),
            ("reply:7:0:done", "done:11=0"),
            ("capacity/0", "0:false:8"),
        ],
    );
}

#[test]
fn unwant_clears_shared_retry_history_without_releasing_an_independent_running_slot() {
    assert_steps(
        "SchedulerCalls",
        "old/back/0/reject/2/-/0/-/1/0/0/latest/11,12/11,13/-/-",
        &[
            ("want:11:75", "send:0:11=75[]"),
            ("want:12:80", ""),
            ("want:13:90", "send:1:13=90[]"),
            ("reply:0:0:fail", "timer:2:200+send:3:12=80[]"),
            ("jobs", "1:0:0:false[13=90],3:0:0:false[12=80]"),
            ("status/11/75", "true:true:true:1:false"),
            ("status/12/80", "false:true:false:0:false"),
            ("status/13/90", "false:true:true:1:false"),
            ("unwant:13", "cancel:1"),
            ("waits", ""),
            ("status/11/75", "true:true:false:0:false"),
            ("fire:2", ""),
            ("reply:1:0:done", ""),
            ("reply:3:0:done", "done:12=80+send:4:11=75[]"),
            ("jobs", "4:0:0:false[11=75]"),
            ("reply:4:0:fail", "timer:5:200"),
            ("waits", "11:5:1:false"),
        ],
    );
}
