mod common;

#[test]
fn store_decisions_leave_retained_views_unchanged() {
    let cases = [
        (
            "random|-|5;8;-;-;-;6",
            "[anchor=8, A(0.0.0,9,5), +6] # unchanged",
        ),
        (
            "random|-|-;-;-;-;-;6:0:4:1:-",
            "[A(0.0.0,1,5), +6, A(4.0.0,1,5), A(4.1.0,1,5), A(0.1.0,1,5)] # unchanged",
        ),
        ("random|-|5;5;-;-;-;3", "[A(0.0.0,6,2), +3] # unchanged"),
        (
            "random|-|1;-;-;-;-;2",
            "[A(0.0.0,2,1), +2, anchor=2] # unchanged",
        ),
        ("random|-|-;-;-;-;-;1", "[A(0.0.0,1,0), +1] # unchanged"),
        ("inorder|-|1;4;-;-;-;-", "[anchor=4] # unchanged"),
        (
            "inorder|-|-;-;-;-;4:2:0;7,9:1:0:-:-",
            "[E(1,6), A(4.0.0,3,6), G(4,0,1,6), +7, anchor=9, RE(9,T)] # unchanged",
        ),
        (
            "inorder|-|5;20;6;12;-;8",
            "[RE(6,8), +8, anchor=8, anchor=11] # unchanged",
        ),
        (
            "inorder|-|10;20;11;-;-;8:0:4:-:-",
            "[+8, anchor=10] # unchanged",
        ),
        (
            "inorder|-|-;30;-;25;-;7",
            "[E(1,6), +7, anchor=7, anchor=24] # unchanged",
        ),
        ("upper|-|1;4;-;-;-;-", "[anchor=4] # unchanged"),
        (
            "upper|-|-;-;-;-;-;1",
            "[A(0.0.0,1,0), +1, RE(1,T)] # unchanged",
        ),
        (
            "upper|-|1;-;-;-;-;2",
            "[A(0.0.0,2,1), +2, RE(2,T), anchor=2] # unchanged",
        ),
        (
            "upper|-|1;9;3;-;-;9:1:0:-:-",
            "[anchor=2, RE(9,T)] # unchanged",
        ),
        (
            "upper|-|5;20;7;-;-;8",
            "[anchor=6, A(0.0.0,7,7), +8] # unchanged",
        ),
        (
            "upper|-|-;-;5;-;-;3",
            "[A(0.0.0,1,2), +3, RE(3,T)] # unchanged",
        ),
        (
            "retag|0.1.0,4.0.0|2;-;-;-;-;9:1:0:-:-",
            "[A(0.1.0,3,8), A(4.0.0,3,8)] # unchanged",
        ),
        ("retag|0.1.0,4.0.0|2;-;-;-;-;9", "[] # unchanged"),
        ("retag|0.1.0,4.0.0|-;-;-;-;-;6,7", "[] # unchanged"),
        ("retag|0.1.0,4.0.0|-;-;-;-;-;-", "[] # unchanged"),
        ("sent|0|2;-;-;-;-;9:1:0:-:-", "[] # unchanged"),
        ("sent|1|2;-;-;-;-;9", "[+9] # unchanged"),
        ("sent|0|2;-;-;-;-;9", "[A(0.0.0,3,8), +9] # unchanged"),
        ("sent|0|-;-;-;-;-;5", "[A(0.0.0,1,4), +5] # unchanged"),
        ("sent|0|-;-;-;-;-;6,7", "[] # unchanged"),
        ("sent|0|-;-;-;-;-;-", "[] # unchanged"),
    ];
    for (case, expected) in cases {
        let modes = ["kept", "once", "items", "rows", "tags", "threads"];
        let args = modes.map(|mode| format!("store|{mode}|{case}"));
        let actual = common::run("Boundary4Index", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn item_helpers_leave_retained_items_unchanged() {
    let cases = [
        (
            "r2|2|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            concat!(
                "[A(0.0.0,3,9), +10, A(4.0.0,3,9), A(4.1.0,3,9), A(0.0.3,3,9), A(0.1.3,3,9), ",
                "A(4.0.3,3,9), A(4.1.3,3,9), A(0.1.0,3,9)] [A(0.0.0,3,4), +5, A(0.0.6,3,4)] # ",
                "unchanged",
            ),
        ),
        (
            "other|-|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            "[4.0.0,4.1.0,0.0.3,0.1.3,4.0.3,4.1.3,0.1.0] [0.0.6] # unchanged",
        ),
        (
            "refs|-|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            "[4.0,0.3,4.3] [0.6] # unchanged",
        ),
        (
            "occurrences|-|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            "[4.0,4.0,0.3,0.3,4.3,4.3] [0.6] # unchanged",
        ),
        (
            "above|8|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            "true # unchanged",
        ),
        (
            "above|9|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            "false # unchanged",
        ),
        (
            "holes|3.1.10|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            concat!(
                "[RE(4,10), RT(4,0,4,10), RT(4,0,4,10), RT(0,3,4,10), RT(0,3,4,10), RT(4,3,4,10),",
                " RT(4,3,4,10), RT(0,6,4,10)] # unchanged",
            ),
        ),
        (
            "holes|10.1.10|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            "[] # unchanged",
        ),
        (
            "holes|-.6.10|-;-;-;-;4:2:0;10:0:4:1:2,5:0:0:-:5",
            "[E(1,5), A(4.0.0,3,5), G(4,0,1,5)] # unchanged",
        ),
    ];
    for (case, expected) in cases {
        let modes = ["kept", "once", "items", "rows", "tags"];
        let args = modes.map(|mode| format!("item|{mode}|{case}"));
        let actual = common::run("Boundary4Index", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn fill_decisions_leave_retained_views_unchanged() {
    let cases = [
        (
            "2;4;-;0.0.0;-;0;8;12;9:0:0:1:-,11:1:0:-:-",
            "[anchor=4, +9, A(0.0.0,5,7), A(0.1.0,5,7)] # unchanged",
        ),
        (
            "2;9;20;0.0.0;-;0;5;12;7,10",
            "[anchor=9, +7, +10, A(0.0.0,10,4), anchor=10] # unchanged",
        ),
        ("-;-;1;0.0.0;-;0;3;4;-", "[A(0.0.0,1,0)] # unchanged"),
        (
            "-;-;5;0.0.0;-;0;30;40;35",
            "[+35, A(0.0.0,1,29)] # unchanged",
        ),
        (
            "2;-;-;4.0.0;6;8;10;12;11:0:4:1:-",
            "[+11, A(0.0.0,3,10), A(4.1.0,3,10), A(0.1.0,3,10), I(4.0.0,9,9)] # unchanged",
        ),
        (
            "2;2;-;4.0.0;-;0;1;3;3:0:4:-:-",
            "[+3, I(4.0.0,3,0), anchor=3] # unchanged",
        ),
        ("-;-;-;0.0.0;-;0;3;6;5", "[+5, A(0.0.0,1,2)] # unchanged"),
        ("-;-;-;4.0.0;-;0;1;2;-", "[I(4.0.0,1,0)] # unchanged"),
        ("9;4;-;0.0.0;-;0;20;25;-", "[A(0.0.0,10,0)] # unchanged"),
    ];
    for (case, expected) in cases {
        let modes = ["kept", "once", "items", "rows", "tags"];
        let args = modes.map(|mode| format!("fill|{mode}|{case}"));
        let actual = common::run("Boundary4Index", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn clear_decisions_leave_retained_views_unchanged() {
    let cases = [
        ("to|0|-;-;-;-", "[clear, drop 0] # unchanged"),
        (
            "to|5|-;-;-;-",
            "[clear, RE(1,5), RW(1,5), drop 0, anchor=5] # unchanged",
        ),
        (
            "to|5|9;3;-;-",
            "[clear, RE(1,5), RW(1,5), drop 0, anchor=9] # unchanged",
        ),
        (
            "all|0|5;9;4:7:0;-",
            "[drop 0, E(1,9), A(4.0.0,1,9), G(4,0,1,9), clear] # unchanged",
        ),
        ("all|0|-;-;-;-", "[drop 0, E(1,0), clear] # unchanged"),
        (
            "all|4|-;-;-;8:0:4:1:-,6:1:4:-:-",
            concat!(
                "[drop 4, A(0.0.0,6,8), A(4.0.0,6,8), A(4.1.0,6,8), A(0.1.0,6,8), A(0.0.0,6,8), ",
                "A(4.0.0,6,8), -8, -6] # unchanged",
            ),
        ),
        ("all|4|-;-;-;-", "[drop 4] # unchanged"),
    ];
    for (case, expected) in cases {
        let modes = ["kept", "once", "items", "rows", "tags", "threads"];
        let args = modes.map(|mode| format!("clear|{mode}|{case}"));
        let actual = common::run("Boundary4Index", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn history_start_and_retag_passed_as_values() {
    let cases = [
        (
            "start|4.0.0,0.1.0;0;5",
            "[RE(1,4), RI(4.0.0,1,4), RI(0.1.0,1,4)]",
        ),
        ("start|4.0.0,0.1.0;4;5", "[RT(4,0,1,4)]"),
        (
            "retag|0.1.0,4.0.0;9:1:0:-:-;0",
            "[A(0.1.0,1,8), A(4.0.0,1,8)]",
        ),
        ("retag|0.1.0,4.0.0;9;0", "[]"),
    ];
    let args = cases.map(|(case, _)| format!("start|{case}"));
    let actual = common::run("Boundary4Index", &args.each_ref().map(String::as_str));
    assert_eq!(actual, cases.map(|(_, expected)| expected));
}

#[test]
fn a_hole_added_everywhere_reaches_each_written_thread() {
    let cases = [
        (
            "7:4:0,9:20:2|3|30",
            "[E(3,30), A(7.0.0,5,30), G(7,0,3,30), A(9.0.2,21,30), G(9,2,3,30)]",
        ),
        ("-|5|9", "[E(5,9)]"),
    ];
    let args = cases.map(|(case, _)| format!("everywhere|{case}"));
    let actual = common::run("Boundary4Index", &args.each_ref().map(String::as_str));
    assert_eq!(actual, cases.map(|(_, expected)| expected));
}
