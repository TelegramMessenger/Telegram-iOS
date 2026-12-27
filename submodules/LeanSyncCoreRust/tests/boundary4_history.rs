mod common;

#[test]
fn history_slot_traces_keep_every_earlier_state() {
    let traces = [(
        "fresh:5",
        "w.p.A w.v.B w.p.C w.p.D w.p.E w.p.F w.p.F u.p.E u.v.B u.p.A u.v.E",
        concat!(
            "send(0,A,11/0/100/11/0/1-10);cancel(0) send(1,B,50/-50/100/M/0/1-T);send(2,C,",
            "4/-100/100/21/4/5-20);send(3,D,7/-50/100/M/0/1-T);send(4,E,31/0/60/31/0/1-30);-;",
            "-;cancel(4) send(5,F,31/0/60/31/0/1-30);-;cancel(1);- # w[p:F,p:D,p:C] ",
            "r[5:p:F:q0,3:p:D:q0,2:p:C:q0] b[] p[] n6 # unchanged",
        ),
    )];
    for (start, trace, expected) in traces {
        let modes = [
            "kept", "once", "wanted", "running", "waiting", "paused", "wants", "ops", "waits",
            "pauses",
        ];
        let args = modes.map(|mode| format!("{mode}|{start}|{trace}"));
        let actual = common::run("Boundary4History", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn history_fill_traces_keep_every_earlier_state() {
    let traces = [(
        "fresh:5",
        concat!(
            "w.v.A pg.0.77.8+6.-.-.0 pg.0.77.8+6.-.-.0 cd.0.2 cd.1.9+7 cf.1.- cf.2.7 cd.3.1 ",
            "cf.3.1 cx.3.t nm.3 u.v.A w.v.B k.3.a w.v.A t.99 af.5.t t.4 nm.7 cd.8.- k.9.r ",
            "t.6 af.11.w.3 t.10 pg.13.5.-.-.-.0 cd.14.3 cx.15.t rp.1 u.v.B u.v.A",
        ),
        concat!(
            "send(0,A,11/0/100/11/0/1-10);read(1,A,6-10,[8,6],77);-;-;confirm(2,A,[9,7],77);",
            "-;commit(3,A,6-10,[7],77);-;-;-;-;-;-;timer(4,20000) send(5,B,",
            "50/-50/100/M/0/1-T);-;-;timer(6,200);send(7,A,11/0/100/11/0/1-10);read(8,A,1-10,",
            "[],-);commit(9,A,1-10,[],-);timer(10,200);send(11,B,50/-50/100/M/0/1-T);",
            "timer(12,400);send(13,A,11/0/100/11/0/1-10);read(14,A,1-10,[],5);confirm(15,A,",
            "[3],5);timer(16,400);-;-;- # w[] r[] b[] p[] n17 # unchanged",
        ),
    )];
    for (start, trace, expected) in traces {
        let modes = [
            "kept", "once", "wanted", "running", "waiting", "paused", "wants", "ops", "waits",
            "pauses",
        ];
        let args = modes.map(|mode| format!("{mode}|{start}|{trace}"));
        let actual = common::run("Boundary4History", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn history_ending_traces_keep_every_earlier_state() {
    let traces = [
        (
            "fresh:5",
            concat!(
                "w.v.C af.0.d.400 w.o.C un.2 rp.2 pg.4.9.12+8.-.-.0 w.v.D cx.6.d.400 k.5.s ",
                "pg.6.1.7.1.-.0 k.8.g t.7 w.v.A pg.11.3.4.-.-.0 cd.12.5 cx.13.d.400",
            ),
            concat!(
                "send(0,C,4/-100/100/21/4/5-20);timer(1,20000);send(2,C,4/-100/100/21/4/5-20);",
                "timer(3,20000);send(4,C,4/-100/100/21/4/5-20);commit(5,C,5-12,[],9);send(6,D,",
                "7/-50/100/M/0/1-T);-;timer(7,20000);commit(8,D,7-7,[],1);timer(9,20000);send(10,",
                "C,4/-100/100/21/4/5-20);send(11,A,11/0/100/11/0/1-10);read(12,A,4-10,[4],3);",
                "confirm(13,A,[5],3);timer(14,20000) # w[v:A,v:D,o:C,v:C] r[10:o:C:q0] b[] ",
                "p[A:14,D:9] n15 # unchanged",
            ),
        ),
        (
            "stale:5",
            "k.0.a",
            "timer(7,20000) # w[v:A] r[] b[] p[A:7,C:6] n8 # unchanged",
        ),
    ];
    for (start, trace, expected) in traces {
        let modes = [
            "kept", "once", "wanted", "running", "waiting", "paused", "wants", "ops", "waits",
            "pauses",
        ];
        let args = modes.map(|mode| format!("{mode}|{start}|{trace}"));
        let actual = common::run("Boundary4History", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}
