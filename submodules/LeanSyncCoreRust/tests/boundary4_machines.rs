mod common;

#[test]
fn read_state_traces_keep_every_earlier_state() {
    let traces = [
        (
            concat!(
                "c.1.5 c.2.3 v.3.7 c.4.1 v.5.2 c.4.9 c.1.4 v.1.8 ap.0.100 af.1.t as.2.6.200 ",
                "af.5.d.400 k.3.a k.2.s d.2 d.5 d.4 c.2.6 t.4 af.8.w.2 t.10 k.7.a as.12.9.300 ",
                "af.11.t",
            ),
            concat!(
                "s(0,1,p5);s(1,2,p3);s(2,3,v);-;-;-;-;-;c(3,push,1,5,100);tm(4,200) s(5,4,p9);",
                "s(6,5,v);c(7,reject,4,9,d400);s(8,1,v);-;-;x(6) s(9,3,p7);-;-;-;tm(10,200) s(11,",
                "2,p6);-;s(12,1,v);c(13,valid,1,9,300);tm(14,200) # W[2:6p] R[9:3:7p:f0r,",
                "13:1:8v:f1k] B[2:14:f1,1:-:f1] n15 # unchanged",
            ),
        ),
        (
            concat!(
                "c.1.5 c.1.7 c.2.1 c.1.9 af.0.t t.2 c.1.3 v.1.12 ap.3.100 k.4.a c.1.2 as.5.10.0 ",
                "af.6.d.400 k.7.s",
            ),
            concat!(
                "s(0,1,p5);-;s(1,2,p1);-;tm(2,200);s(3,1,p9);-;-;c(4,push,1,9,100);s(5,1,v);-;",
                "s(6,1,p12);c(7,reject,1,12,d400);- # W[] R[1:2:1p:f0r] B[] n8 # unchanged",
            ),
        ),
    ];
    for (trace, expected) in traces {
        let modes = [
            "kept", "once", "wanted", "running", "waiting", "wants", "ops", "waits",
        ];
        let args = modes.map(|mode| format!("readState|{mode}|{trace}"));
        let actual = common::run("Boundary4Machines", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn reference_traces_keep_every_earlier_state() {
    let traces = [
        (
            concat!(
                "w.1.5.0 w.2.1.0 w.3.2.0 w.4.1.0 w.5.1.1 w.6.1.0 w.4.3.0 w.4.2.0 w.1.4.0 w.1.8.1 ",
                "r.0.100 af.1.t af.2.d.3 k.3.o k.6.a d.6 d.5 t.4 t.4 af.9.w.5 r.7.200 k.11.a ",
                "hw.7.1.0 hw.7.1.1 d.1 d.4",
            ),
            concat!(
                "s(0,1,g5);s(1,2,g1);s(2,3,g2);-;-;-;-;-;-;-;c(3,res,1,5,100);tm(4,200) s(5,5,",
                "g1);c(6,reject,3,2,d3);s(7,1,g8);s(8,4,g3);-;x(5);s(9,2,g1);-;tm(10,400);c(11,",
                "res,1,8,200);-;-;s(12,7,g1);-;x(8) # W[2:1] R[12:7:1v:f0r] B[2:10:f2] n13 # ",
                "unchanged",
            ),
        ),
        (
            "w.1.1.0 w.1.3.0 w.2.1.0 w.1.2.1 af.0.t t.2 r.3.100 w.1.4.0 k.4.o r.5.200 k.6.a",
            concat!(
                "s(0,1,g1);-;s(1,2,g1);-;tm(2,200);s(3,1,g3);c(4,res,1,3,100);-;s(5,1,g4);c(6,",
                "res,1,4,200);- # W[] R[1:2:1:f0r] B[] n7 # unchanged",
            ),
        ),
    ];
    for (trace, expected) in traces {
        let modes = [
            "kept", "once", "wanted", "running", "waiting", "wants", "ops", "waits",
        ];
        let args = modes.map(|mode| format!("refs|{mode}|{trace}"));
        let actual = common::run("Boundary4Machines", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn chat_list_traces_keep_every_earlier_state() {
    let traces = [(
        concat!(
            "w.10 w.30 w.20 w.30 pg.0.100 pg.1.100 k.1.a af.2.t u.30 u.20 w.30 w.5 nm.5 t.3 ",
            "k.6.g st.7 u.30 t.8 t.8 w.40 w.50 af.9.d.400",
        ),
        concat!(
            "s(0,10);-;-;-;c(1,10,100);-;s(2,30);tm(3,200) s(4,20);-;x(4);-;s(5,5);c(6,5,-);",
            "-;s(7,30);tm(8,400);-;-;-;s(9,40);-;tm(10,200) s(11,50) # W[50,40] R[11:50:f0r] ",
            "B[40:10:f1] n12 # unchanged",
        ),
    )];
    for (trace, expected) in traces {
        let modes = [
            "kept", "once", "wanted", "running", "waiting", "wants", "waits",
        ];
        let args = modes.map(|mode| format!("chatList|{mode}|{trace}"));
        let actual = common::run("Boundary4Machines", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn topic_list_traces_keep_every_earlier_state() {
    let traces = [(
        concat!(
            "w.1:- w.2:5 w.1:7 w.3:- w.4:- w.4:- pg.0.100.- pg.1.200.9+8 pg.4.200.- ",
            "cf.4.3:-.9 cf.4.2:5.9 af.2.t k.3.a k.5.m u.3:- u.4:- pg.8.300.1 cx.9.t t.6 t.10 ",
            "st.11 w.5:3 w.6:- u.5:3 cf.99.1:-.- k.14.a pg.14.400.- u.6:-",
        ),
        concat!(
            "s(0,1:-);s(1,2:5);-;s(2,3:-);-;-;c(3,1:-,100,);q(4,2:5,9+8);-;-;c(5,2:5,200,9);",
            "tm(6,200) s(7,4:-);s(8,1:7);-;-;x(7);q(9,1:7,1);tm(10,200);-;s(11,1:7);tm(12,",
            "400);s(13,5:3);s(14,6:-);x(13);-;-;c(15,6:-,400,);- # W[1:7] R[15:6:-:f0k] ",
            "B[1:7:12:f2] n16 # unchanged",
        ),
    )];
    for (trace, expected) in traces {
        let modes = [
            "kept", "once", "wanted", "running", "waiting", "wants", "ops", "waits",
        ];
        let args = modes.map(|mode| format!("topicList|{mode}|{trace}"));
        let actual = common::run("Boundary4Machines", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn refresh_traces_keep_every_earlier_state() {
    let traces = [(
        concat!(
            "lh.1 hd.0 an.0.- fl.1 du.0 t.2 an.2.1000 sr hd.1 an.3.- t.4 t.4 hd.0 an.5.- ",
            "an.7.- an.99.- fl.99 t.6 fl.8",
        ),
        concat!(
            "-;s(0,0,h) tm(0,30000) s(1,1,-) tm(1,30000) s(2,2,-) tm(2,30000) s(3,3,-) tm(3,",
            "30000);tm(4,3600000) s(5,4,-) tm(5,30000);tm(6,200) s(7,5,-) tm(7,30000);-;s(8,",
            "0,h) tm(8,30000);tm(9,1000);-;-;tm(10,600000);-;-;s(11,6,-) tm(11,30000);tm(12,",
            "28800000) s(13,7,-) tm(13,30000);s(14,8,-) tm(14,30000);-;-;-;tm(15,200) s(16,0,",
            "h) tm(16,30000) # E[0:i16f1t15,1:df1,2:t9,3:t10,4:t12,6:i11,7:i13,8:i14,9:d,",
            "10:d,11:d,12:d,13:d,14:d,15:d,16:d,17:d,18:d,19:d,20:d,21:d,22:d,23:d,24:d,25:d,",
            "26:d,27:d,28:d,29:d,30:d,31:d,32:d,33:d,34:d,35:d,36:d,37:d,38:d,39:d,40:d,41:d,",
            "42:d,43:d,44:d,45:d,46:d,47:d,48:d,49:d] held=false launched=true n17 # ",
            "unchanged",
        ),
    )];
    for (trace, expected) in traces {
        let modes = ["kept", "once", "entries", "each"];
        let args = modes.map(|mode| format!("refresh|{mode}|{trace}"));
        let actual = common::run("Boundary4Machines", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn combined_machine_traces_keep_every_earlier_state() {
    let traces = [(
        concat!(
            "n7 cl/w.10 hi/w tl/w.1:- rs/c.1.5 rf/w.1.1.0 fr/lh.1 fr/hd.0 ac/99 ch/99 ob/99 ",
            "pr/99 co/99 cl/pg.0.1 rs/ap.0.1 rf/r.0.1 hi/n.0 tl/pg.0.1.- fr/an.0.-",
        ),
        concat!(
            "chatList:s(0,10);history:s(0);topicList:s(0,1:-);readState:s(0,1,p5);refs:s(0,1,",
            "g1);-;refresh:s(0,0,h) refresh:tm(0,30000) refresh:s(1,1,-) refresh:tm(1,30000) ",
            "refresh:s(2,2,-) refresh:tm(2,30000) refresh:s(3,3,-) refresh:tm(3,30000);-;-;-;",
            "-;-;chatList:c(1,10,1);readState:c(1,push,1,5,1);refs:c(1,res,1,1,1);",
            "history:c(1);topicList:c(1,1:-,1,);refresh:tm(4,3600000) refresh:s(5,4,-) ",
            "refresh:tm(5,30000) # chat 2 history 2 topic 2 read 2 refs 2 refresh 6 # ",
            "unchanged",
        ),
    )];
    for (trace, expected) in traces {
        let modes = [
            "kept",
            "once",
            "account",
            "channels",
            "chatList",
            "history",
            "topicList",
            "readState",
            "outbox",
            "priority",
            "refs",
            "counters",
            "refresh",
        ];
        let args = modes.map(|mode| format!("sync|{mode}|{trace}"));
        let actual = common::run("Boundary4Machines", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}
