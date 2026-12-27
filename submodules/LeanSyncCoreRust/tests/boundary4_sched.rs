mod common;

#[test]
fn scheduler_merges_delays_leases_and_cooldowns_keep_every_earlier_state() {
    let traces = [(
        "s000",
        concat!(
            "w.10.1 w.20.2 w.30.3 w.30.4 w.10.1 w.10.5 an.0.0.commit an.2.c.done ",
            "an.1.0.transient an.3.0.definite tf.4 an.6.0.again.7.1 an.7.0.again.-.0 u.10 ",
            "w.31.1 w.31.2 tf.9 an.5.0.done w.31.3 tf.10 tf.11 tf.12 an.12.0.commit ",
            "an.13.c.definite tf.14 w.31.4 tf.15 an.16.0.done cc.31 tm.20.40 tf.18 h.0.1 ",
            "w.10.8 wd.10 w.10.8 h.0.0 ds.20",
        ),
        concat!(
            "send(0,10,1,[]);send(1,20,2,[]);-;-;-;-;advanced(0,2,10);ended(10,1,done) ",
            "send(3,30,403,[]);timer(4,200) send(5,10,5,[]);ended(30,403,definite);send(6,20,",
            "2,[]);send(7,20,7,[]);send(8,20,7,[]);-;timer(9,50);-;-;ended(10,5,done) ",
            "send(10,31,201,[]) timer(10,70);cancel(10) timer(11,50);-;send(12,31,501,[]) ",
            "timer(12,70);-;advanced(12,13,31);ended(31,501,definite) timer(14,30);-;",
            "timer(15,50);send(16,31,4,[]) timer(16,70);ended(31,4,done) timer(17,90);-;",
            "timer(18,40);fired(18,20);-;-;-;-;send(19,10,8,[]);- # q[] r[8:20:7+[]f0a0,",
            "19:10:8+[]f0a0] w[] t[] h[] n20 # unchanged",
        ),
    )];
    for (start, trace, expected) in traces {
        let modes = [
            "kept", "once", "queue", "running", "waiting", "timers", "held", "wants", "jobs",
            "waits", "others",
        ];
        let args = modes.map(|mode| format!("{mode}|{start}|{trace}"));
        let actual = common::run("Boundary4Sched", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn scheduler_kept_wants_retry_and_idle_classes_keep_every_earlier_state() {
    let traces = [(
        "s101",
        concat!(
            "w.12.5 w.12.5 w.22.3 w.43.7 w.53.2 an.0.0.transient u.12 tf.1 an.2.0.done ",
            "an.3.0.transient u.43 tf.5 an.6.0.definite w.12.9 an.7.0.definite cc.12 ds.12 ",
            "an.9.0.next.2 an.10.2.again.-.0 an.11.0.commit u.12 an.12.c.done",
        ),
        concat!(
            "send(0,12,5,[]);-;-;-;-;timer(1,200) send(2,22,3,[]);-;-;ended(22,3,done) ",
            "send(3,53,2,[]) send(4,43,7,[]);timer(5,200);cancel(4);send(6,53,202,[]);",
            "ended(53,202,definite);send(7,12,9,[]);timer(8,200);-;send(9,12,9,[]);",
            "advanced(9,10,12);send(11,12,9,[]);advanced(11,12,12);-;ended(12,9,done) # q[] ",
            "r[] w[] t[] h[] n13 # unchanged",
        ),
    )];
    for (start, trace, expected) in traces {
        let modes = [
            "kept", "once", "queue", "running", "waiting", "timers", "held", "wants", "jobs",
            "waits", "others",
        ];
        let args = modes.map(|mode| format!("{mode}|{start}|{trace}"));
        let actual = common::run("Boundary4Sched", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn scheduler_preemption_and_commits_keep_every_earlier_state() {
    let traces = [(
        "s000",
        "w.10.5 w.12.9 w.12.1 w.10.2 an.1.0.commit w.12.0 an.2.c.done tf.99",
        concat!(
            "send(0,10,5,[]);-;cancel(0) send(1,12,109,[]);-;advanced(1,2,12);-;ended(12,109,",
            "done) send(3,10,2,[]);- # q[12:0] r[3:10:2+[]f0a0] w[] t[] h[] n4 # unchanged",
        ),
    )];
    for (start, trace, expected) in traces {
        let modes = [
            "kept", "once", "queue", "running", "waiting", "timers", "held", "wants", "jobs",
            "waits", "others",
        ];
        let args = modes.map(|mode| format!("{mode}|{start}|{trace}"));
        let actual = common::run("Boundary4Sched", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn scheduler_batches_and_persisting_wants_keep_every_earlier_state() {
    let traces = [
        (
            "s100",
            "h.0.1 w.40.1 w.50.2 w.60.3 h.0.0 an.0.0.transient tf.1 u.50 an.2.0.done",
            concat!(
                "-;-;-;-;send(0,40,1,[50:2,60:3]);timer(1,200);send(2,40,101,[50:202,60:303]);-;",
                "ended(40,101,done) # q[] r[] w[] t[] h[] n3 # unchanged",
            ),
        ),
        (
            "s110",
            "w.10.1 an.0.0.done u.10 an.1.0.again.5.1 an.2.0.done",
            concat!(
                "send(0,10,1,[]);ended(10,1,done) send(1,10,1,[]);-;send(2,10,5,[]);ended(10,5,",
                "done) send(3,10,5,[]) # q[10:5] r[3:10:5+[]f0a0] w[] t[] h[] n4 # unchanged",
            ),
        ),
    ];
    for (start, trace, expected) in traces {
        let modes = [
            "kept", "once", "queue", "running", "waiting", "timers", "held", "wants", "jobs",
            "waits", "others",
        ];
        let args = modes.map(|mode| format!("{mode}|{start}|{trace}"));
        let actual = common::run("Boundary4Sched", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn scheduler_front_requeues_and_superseding_keep_every_earlier_state() {
    let traces = [(
        "s000",
        concat!(
            "w.11.1 w.21.2 tf.0 an.2.0.transient tf.3 tf.1 u.21 w.11.7 tf.6 an.7.0.commit ",
            "u.11 ds.11 an.8.c.again.-.1",
        ),
        concat!(
            "timer(0,50);timer(1,50);send(2,11,1,[]) timer(2,70);timer(3,200);send(4,11,1,",
            "[]) timer(4,70);send(5,21,2,[]) timer(5,70);cancel(5);cancel(4) timer(6,50);",
            "send(7,11,701,[]) timer(7,70);advanced(7,8,11);-;-;send(9,11,701,[]) timer(9,",
            "70) # q[] r[9:11:701+[]f0a0] w[] t[] h[] n10 # unchanged",
        ),
    )];
    for (start, trace, expected) in traces {
        let modes = [
            "kept", "once", "queue", "running", "waiting", "timers", "held", "wants", "jobs",
            "waits", "others",
        ];
        let args = modes.map(|mode| format!("{mode}|{start}|{trace}"));
        let actual = common::run("Boundary4Sched", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}
