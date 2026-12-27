mod common;

#[test]
fn fill_writes_leave_retained_views_unchanged() {
    let cases = [
        (
            "write|00100;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "applied[F(0.0.0,[5,8],5-12), D[], close(0.0.0,[5,8],5-12,0,true)] # unchanged",
        ),
        (
            "write|00111;1-20;6+14;6;5+8;100;0.0.0;5+8;7;0;6+13+0;5-12",
            concat!(
                "applied[F(0.0.0,[5,8],5-12), D[7], close(0.0.0,[5,8],5-12,0,false), H(0.0.0,1,",
                "4), H(0.0.0,13,20), H(0.0.0,6,6)] # unchanged",
            ),
        ),
        (
            "write|11100;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "stale[F(0.0.0,[5,8],5-12), M[5,8], close(0.0.0,[5,8],5-12,0,true)] # unchanged",
        ),
        (
            "write|11110;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "raced # unchanged",
        ),
        (
            "write|00100;1-2147483646;-;-;5+8;100;0.0.0;8+5;-;0;-;5-12",
            concat!(
                "applied[F(0.0.0,[8,5],5-12), D[], close(0.0.0,[5,8],5-12,0,true), raise(8)] # ",
                "unchanged",
            ),
        ),
        (
            "stale|11100;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "[F(0.0.0,[5,8],5-12), M[5,8], close(0.0.0,[5,8],5-12,0,true)] # unchanged",
        ),
        (
            "stale|11110;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "[F(0.0.0,[5,8],5-12), M[5,8], close(0.0.0,[5,8],5-12,0,false)] # unchanged",
        ),
        (
            "applied|00111;1-20;6+14;6;5+8;100;0.0.0;5+8;7;0;6+13+0;5-12",
            concat!(
                "[F(0.0.0,[5,8],5-12), D[7], close(0.0.0,[5,8],5-12,0,false), H(0.0.0,1,4), ",
                "H(0.0.0,13,20), H(0.0.0,6,6)] # unchanged",
            ),
        ),
        (
            "rehole|00111;1-20;6+14;6;5+8;100;0.0.0;5+8;7;0;6+13+0;5-12",
            "[H(0.0.0,1,4), H(0.0.0,13,20), H(0.0.0,6,6)] # unchanged",
        ),
        (
            "rehole|00100;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "[] # unchanged",
        ),
        (
            "top|00100;1-2147483646;-;-;5+8;100;0.0.0;8+5;-;0;-;5-12",
            "[raise(8)] # unchanged",
        ),
        (
            "top|00100;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "[] # unchanged",
        ),
        (
            "close|00100;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "true # unchanged",
        ),
        (
            "close|00111;1-20;6+14;6;5+8;100;0.0.0;5+8;7;0;6+13+0;5-12",
            "true # unchanged",
        ),
        (
            "close|11100;1-20;-;-;3;100;0.0.0;5+8;-;0;-;5-12",
            "false # unchanged",
        ),
        (
            "late|11100;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "true # unchanged",
        ),
        (
            "late|11110;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "false # unchanged",
        ),
        (
            "answer|00100;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "true # unchanged",
        ),
        (
            "answer|11100;1-20;-;-;3;100;0.0.0;5+8;-;0;-;5-12",
            "false # unchanged",
        ),
        (
            "answer|11110;1-20;-;-;5+8;100;0.0.0;5+8;-;0;-;5-12",
            "true # unchanged",
        ),
    ];
    for (case, expected) in cases {
        let modes = ["kept", "once", "page", "answer", "reopened", "gone", "view"];
        let args = modes.map(|mode| format!("fill|{mode}|{case}"));
        let actual = common::run("Boundary4Writes", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn close_writes_leave_retained_views_unchanged() {
    let cases = [
        (
            "expand|30;15-16;4.0.0;5+9;5-20;10;1",
            "[C(4.0.0,5,14), C(4.0.0,17,20), R(4,[5-14,17-20],9)] # unchanged",
        ),
        (
            "expand|30;15-16;4.0.0;5+9;5-20;30;1",
            "[C(4.0.0,5,20), R(4,[5-20],9)] # unchanged",
        ),
        (
            "expand|10;6-7;4.0.0;5+9;5-20;0;1",
            "[C(4.0.0,5,20), R(4,[5-20],9)] # unchanged",
        ),
        (
            "expand|30;15-16;4.0.0;25;5-20;10;1",
            "[C(4.0.0,5,20), R(4,[5-20],25)] # unchanged",
        ),
        (
            "expand|30;15-16;4.0.0;-;5-20;10;1",
            "[C(4.0.0,5,14), C(4.0.0,17,20)] # unchanged",
        ),
        (
            "expand|30;15-16;4.0.0;5+9;5-20;10;0",
            "[C(4.0.0,5,14), C(4.0.0,17,20)] # unchanged",
        ),
        (
            "expand|30;15-16;4.1.0;5+9;5-20;10;1",
            "[C(4.1.0,5,14), C(4.1.0,17,20)] # unchanged",
        ),
        (
            "expand|30;15-16;0.0.0;5+9;5-20;10;1",
            "[C(0.0.0,5,14), C(0.0.0,17,20)] # unchanged",
        ),
        (
            "host|30;15-16;4.0.0;5+9;5-20;10;1",
            "C(4.0.0,5,14) C(4.0.0,17,20) R(4,[5-14,17-20],9) # unchanged",
        ),
        (
            "host|30;15-16;4.0.0;5+9;5-20;30;1",
            "C(4.0.0,5,20) R(4,[5-20],9) # unchanged",
        ),
        (
            "host|10;6-7;4.0.0;5+9;5-20;0;1",
            "C(4.0.0,5,20) R(4,[5-20],9) # unchanged",
        ),
        (
            "host|30;15-16;4.0.0;25;5-20;10;1",
            "C(4.0.0,5,20) R(4,[5-20],25) # unchanged",
        ),
        (
            "host|30;15-16;4.0.0;-;5-20;10;1",
            "C(4.0.0,5,14) C(4.0.0,17,20) # unchanged",
        ),
        (
            "host|30;15-16;4.0.0;5+9;5-20;10;0",
            "C(4.0.0,5,14) C(4.0.0,17,20) # unchanged",
        ),
        (
            "host|30;15-16;4.1.0;5+9;5-20;10;1",
            "C(4.1.0,5,14) C(4.1.0,17,20) # unchanged",
        ),
        (
            "host|30;15-16;0.0.0;5+9;5-20;10;1",
            "C(0.0.0,5,14) C(0.0.0,17,20) # unchanged",
        ),
        (
            "thread|0;1-2+5-6;4.0.0;6;0-0;0;1",
            "[C(4.0.0,1,2), C(4.0.0,5,6), R(4,[1-2,5-6],6)] # unchanged",
        ),
        (
            "thread|0;1-2+5-6;4.0.0;6;0-0;0;0",
            "[C(4.0.0,1,2), C(4.0.0,5,6)] # unchanged",
        ),
        (
            "hostthread|0;1-2+5-6;4.0.0;6;0-0;0;1",
            "C(4.0.0,1,2) C(4.0.0,5,6) R(4,[1-2,5-6],6) # unchanged",
        ),
        (
            "parts|30;15-16;4.0.0;5+9;5-20;10;1",
            "[5-14,17-20] # unchanged",
        ),
        ("parts|30;15-16;4.0.0;5+9;5-20;30;1", "[5-20] # unchanged"),
        ("window|30;15-16;4.0.0;5+9;5-20;10;1", "[10-20] # unchanged"),
        ("window|30;15-16;4.0.0;5+9;5-20;30;1", "none # unchanged"),
    ];
    for (case, expected) in cases {
        let modes = ["kept", "once", "holes", "answer", "view"];
        let args = modes.map(|mode| format!("close|{mode}|{case}"));
        let actual = common::run("Boundary4Writes", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn raise_writes_leave_retained_views_unchanged() {
    let cases = [
        ("expand|5;2-3+7-8;10", "[V(2,3), V(7,8), a=10] # unchanged"),
        ("expand|5;2-3+7-8;5", "[] # unchanged"),
        ("expand|-;1-1;3", "[V(1,1), a=3] # unchanged"),
        ("expand|-;1-1;0", "[a=0] # unchanged"),
    ];
    for (case, expected) in cases {
        let modes = ["kept", "once", "passed", "view"];
        let args = modes.map(|mode| format!("raise|{mode}|{case}"));
        let actual = common::run("Boundary4Writes", &args.each_ref().map(String::as_str));
        assert_eq!(actual, modes.map(|_| expected));
    }
}

#[test]
fn dialog_top_writes_passed_as_values() {
    let cases = [
        (
            "-;12;10;1;0",
            "false [U[10], H(0.0.0,12,T)] U[10] H(0.0.0,12,T)",
        ),
        ("-;-;10;1;0", "true [U[10], V(1,9), a=10] U[10] V(1,9) a=10"),
        ("4;-;10;0;1", "true [U[10], V(5,9), a=10] U[10] V(5,9) a=10"),
        ("4;2;10;0;0", "false [U[10]] U[10]"),
        ("-;1;10;0;1", "true [U[10], V(1,9), a=10] U[10] V(1,9) a=10"),
    ];
    let args = cases.map(|(case, _)| format!("dialog|{case}"));
    let actual = common::run("Boundary4Writes", &args.each_ref().map(String::as_str));
    assert_eq!(actual, cases.map(|(_, expected)| expected));
}

#[test]
fn previous_and_channel_closes_passed_as_values() {
    let cases = [
        ("0;-;-;0", "T []"),
        ("10;15;8;1", "9 [C(0.0.0,10,T), a=10]"),
        ("10;10;10;1", "9 [C(0.0.0,10,T)]"),
        ("10;4;8;0", "9 []"),
        ("10;15;12;1", "9 []"),
    ];
    let args = cases.map(|(case, _)| format!("previous|{case}"));
    let actual = common::run("Boundary4Writes", &args.each_ref().map(String::as_str));
    assert_eq!(actual, cases.map(|(_, expected)| expected));
}
