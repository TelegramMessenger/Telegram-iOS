mod common;

use serde_json::{json, Value};

const TOP: u64 = 2_147_483_646;
const MAIN: (u64, u64, u64) = (0, 0, 0);

struct Case {
    line: u32,
    input: Value,
    expected: Value,
}

fn run(cases: &[Case]) -> Vec<Value> {
    let inputs: Vec<_> = cases.iter().map(|case| case.input.to_string()).collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    common::run("Guardindex", &args)
        .iter()
        .map(|line| serde_json::from_str(line).expect("JSON observation"))
        .collect()
}

fn check(cases: &[Case]) {
    for (case, result) in cases.iter().zip(run(cases)) {
        assert_eq!(result, case.expected, "guard {}: {}", case.line, case.input);
        mapped_case(case.line);
    }
}

macro_rules! g {
    ($line:literal, [$($arg:expr),*] => [$($result:expr),*]) => {
        Case { line: $line, input: json!([$($arg),*]), expected: json!([$($result),*]) }
    };
    ($line:literal, [$($arg:expr),*] => $expected:expr) => {
        Case { line: $line, input: json!([$($arg),*]), expected: json!($expected) }
    };
}

macro_rules! ctor {
    ($name:ident, $($field:ident: $value:expr),+ $(,)?) => {
        json!({ (stringify!($name)): { $((stringify!($field)): $value),+ } })
    };
}

macro_rules! functions {
    ($($rust:ident => $lean:ident ($($field:ident: $ty:ty),+);)+) => {
        $(fn $rust($($field: $ty),+) -> Value { ctor!($lean, $($field: $field),+) })+
    };
}

fn space((thread, tag, custom): (u64, u64, u64)) -> Value {
    json!({"thread": thread, "tag": tag, "custom": custom})
}

fn item(id: u64, stored: bool, thread: u64, tags: &[u64], custom: &[u64]) -> Value {
    json!({"id": id, "stored": stored, "thread": thread, "tags": tags, "custom": custom})
}

fn row(id: u64) -> Value {
    item(id, false, 0, &[], &[])
}

fn mark(thread: u64, mark: u64, custom: u64) -> Value {
    json!({"thread": thread, "mark": mark, "custom": custom})
}

fn store(anchor: Value, newest: Value, lowest: Value, items: Vec<Value>) -> Value {
    store_batch(anchor, newest, lowest, Value::Null, vec![], items)
}

fn store_batch(
    anchor: Value,
    newest: Value,
    lowest: Value,
    above_batch: Value,
    threads: Vec<Value>,
    items: Vec<Value>,
) -> Value {
    json!({"anchor": anchor, "newest": newest, "lowestAboveAnchor": lowest,
           "lowestAboveBatch": above_batch, "threads": threads, "items": items})
}

fn anchored(anchor: Value, newest: Value, lowest: Value) -> Value {
    json!({"anchor": anchor, "newest": newest, "lowestAbove": lowest})
}

functions! {
    add_raw => add(sp: Value, lo: u64, hi: u64);
    add_in_raw => addIn(sp: Value, lo: u64, hi: u64);
    remove_in_raw => removeIn(sp: Value, lo: u64, hi: u64);
    add_all => addEverywhere(lo: u64, hi: u64);
    add_thread => addThreadEverywhere(thread: u64, custom: u64, lo: u64, hi: u64);
    add_tags => addThreadTags(thread: u64, custom: u64, lo: u64, hi: u64);
    remove_all => removeEverywhere(lo: u64, hi: u64);
    remove_thread => removeThreadEverywhere(thread: u64, custom: u64, lo: u64, hi: u64);
    remove_written => removeWritten(lo: u64, hi: u64);
    anchor => setAnchor(a: u64);
    set_mark => setMark(thread: u64, mark: u64);
    stored => noteStored(id: u64);
    deleted => noteDeleted(id: u64);
    drop_marks => dropMarks(thread: u64);
}

fn add(sp: (u64, u64, u64), lo: u64, hi: u64) -> Value {
    add_raw(space(sp), lo, hi)
}

fn add_in(sp: (u64, u64, u64), lo: u64, hi: u64) -> Value {
    add_in_raw(space(sp), lo, hi)
}

fn remove_in(sp: (u64, u64, u64), lo: u64, hi: u64) -> Value {
    remove_in_raw(space(sp), lo, hi)
}

const N: Value = Value::Null;

#[test]
fn index_store_guards() {
    let stored12 = item(12, true, 0, &[], &[]);
    let eleven = json!(11);
    let ten = json!(10);
    let in_order = |items| store(ten.clone(), ten.clone(), N, items);
    let high = |items| store(ten.clone(), ten.clone(), eleven.clone(), items);
    let low = |items| store(ten.clone(), json!(12), N, items);
    let above = |items| store(ten.clone(), json!(30), eleven.clone(), items);
    check(&[
        g!(22, ["random", low(vec![row(20)])] => [anchor(12), add(MAIN,13,19), stored(20)]),
        g!(26, ["random", low(vec![stored12.clone()])] => [anchor(12)]),
        g!(30, ["random", store(json!(5),json!(5),N,vec![row(6)])] => [add(MAIN,6,5),stored(6),anchor(6)]),
        g!(34, ["random", high(vec![item(30,false,7,&[1],&[])])] =>
            [add(MAIN,11,29),stored(30),add((7,0,0),11,29),add((7,1,0),11,29),add((0,1,0),11,29)]),
        g!(39, ["random", high(vec![item(30,false,0,&[1],&[3])])] =>
            [add(MAIN,11,29),stored(30),add((0,0,4),11,29),add((0,1,4),11,29),add((0,1,0),11,29)]),
        g!(43, ["random", high(vec![item(30,false,7,&[],&[3])])] =>
            [add(MAIN,11,29),stored(30),add((7,0,0),11,29),add((0,0,4),11,29),add((7,0,4),11,29)]),
        g!(47, ["random", store(N,N,N,vec![row(9)])] => [add(MAIN,1,8),stored(9)]),
        g!(50, ["random", store(json!(3),json!(3),N,vec![row(8),row(6),row(8),item(2,true,0,&[],&[])])] =>
            [add(MAIN,4,7),stored(8),add(MAIN,4,5),stored(6)]),
        g!(54, ["random", store(json!(4),N,N,vec![row(5)])] => [add(MAIN,5,4),stored(5),anchor(5)]),
        g!(65, ["inOrder", in_order(vec![row(11),row(12)])] =>
            [remove_all(11,12),stored(11),stored(12),anchor(12),remove_all(12,TOP)]),
        g!(70, ["inOrder", store_batch(json!(10),json!(15),json!(11),json!(13),vec![],vec![row(11),row(12)])] =>
            [remove_all(11,12),stored(11),stored(12),anchor(12)]),
        g!(74, ["inOrder", store(json!(10),json!(15),json!(11),vec![row(11),row(12)])] =>
            [remove_all(11,12),stored(11),stored(12),anchor(12),anchor(15)]),
        g!(78, ["inOrder", in_order(vec![item(11,false,7,&[],&[])])] =>
            [remove_all(11,11),remove_thread(7,0,11,11),stored(11),anchor(11),remove_all(11,TOP)]),
        g!(82, ["inOrder", in_order(vec![item(11,false,7,&[1],&[])])] =>
            [remove_all(11,11),remove_thread(7,0,11,11),remove_thread(7,0,11,11),stored(11),anchor(11),remove_all(11,TOP)]),
        g!(87, ["inOrder", in_order(vec![item(11,false,0,&[],&[3])])] =>
            [remove_all(11,11),remove_thread(0,4,11,11),stored(11),anchor(11),remove_all(11,TOP)]),
        g!(93, ["inOrder", store_batch(N,N,N,N,vec![mark(7,15,0),mark(0,2,4)],vec![row(20)])] =>
            [add_all(1,19),add((7,0,0),16,19),add_tags(7,0,1,19),add((0,0,4),3,19),add_tags(0,4,1,19),stored(20),anchor(20),remove_all(20,TOP)]),
        g!(99, ["inOrder", store_batch(N,N,N,N,vec![mark(7,15,0)],vec![row(20)])] =>
            [add_all(1,19),add((7,0,0),16,19),add_tags(7,0,1,19),stored(20),anchor(20),remove_all(20,TOP)]),
        g!(104, ["inOrder", store(json!(30),json!(30),N,vec![item(25,true,0,&[],&[])])] => [anchor(30)]),
        g!(107, ["inOrder", store(json!(30),json!(30),N,vec![row(25)])] => [stored(25),anchor(30)]),
        g!(110, ["inOrder", low(vec![])] => [anchor(12)]),
        g!(117, ["upper", high(vec![row(20)])] => [add(MAIN,11,19),stored(20),remove_all(20,TOP)]),
        g!(122, ["upper", store(json!(10),json!(10),json!(15),vec![row(11)])] =>
            [add(MAIN,11,10),stored(11),remove_all(11,TOP),anchor(11)]),
        g!(126, ["upper", above(vec![row(20)])] => [add(MAIN,11,19),stored(20)]),
        g!(130, ["upper", store(json!(20),json!(15),N,vec![row(20)])] => [add(MAIN,21,19),stored(20)]),
        g!(134, ["upper", store(json!(10),json!(12),json!(11),vec![stored12])] => [remove_all(12,TOP)]),
        g!(138, ["upper", store(json!(TOP),json!(TOP),json!(TOP+1),vec![row(TOP+1)])] =>
            [add(MAIN,TOP+1,TOP),stored(TOP+1),remove_all(TOP+1,TOP)]),
        g!(142, ["upper", low(vec![])] => [anchor(12)]),
    ]);
}

#[test]
fn index_fill_anchor_and_mark_guards() {
    let fill = |newest: u64,
                lowest: Value,
                sp,
                space_newest: Value,
                mark: u64,
                closed,
                items: Vec<Value>| {
        json!({"anchor":10,"newest":newest,"lowestAboveAnchor":lowest,"space":space(sp),
               "spaceNewest":space_newest,"mark":mark,"closed":closed,"items":items})
    };
    let tag = (0, 1, 0);
    let tagged = || item(50, false, 0, &[1], &[]);
    let floor = [stored(50), add(MAIN, 11, 49), add_in(tag, 11, 39)];
    let view = |a, n, lo| anchored(a, n, lo);
    let mark_view = |mark: u64, closed: Vec<[u64; 2]>, holes: Vec<[u64; 2]>| json!({"anchor":10,"mark":mark,"closed":closed,"holes":holes});
    check(&[
        g!(154, ["fill", fill(10,N,MAIN,json!(10),0,[40,60],vec![row(50),row(60)])] => [stored(50),stored(60),add(MAIN,11,39)]),
        g!(158, ["fill", fill(10,N,MAIN,json!(10),0,[40,60],vec![tagged()])] => [stored(50),add(MAIN,11,39),add(tag,11,39)]),
        g!(162, ["fill", fill(10,N,MAIN,json!(10),0,[11,12],vec![row(11),row(12)])] => [stored(11),stored(12),add(MAIN,11,10),anchor(12)]),
        g!(168, ["fill", fill(10,N,(7,1,0),json!(5),0,[40,60],vec![item(50,false,7,&[1],&[]),item(45,true,7,&[1],&[])])] =>
            [stored(50),add(MAIN,11,49),add((7,0,0),11,49),add(tag,11,49),add_in((7,1,0),11,39)]),
        g!(173, ["fill", fill(30,json!(11),tag,json!(25),0,[40,60],vec![tagged()])] => [stored(50),add(MAIN,11,49),add_in(tag,26,39)]),
        g!(178, ["fill", fill(30,json!(11),tag,json!(8),0,[40,60],vec![tagged()])] => &floor),
        g!(178, ["fill", fill(30,json!(11),tag,N,0,[40,60],vec![tagged()])] => &floor),
        g!(182, ["fill", fill(40,json!(11),(7,0,0),json!(20),30,[50,60],vec![item(55,false,7,&[],&[])])] =>
            [stored(55),add(MAIN,11,54),add_in((7,0,0),31,49)]),
        g!(186, ["fill", fill(10,N,tag,N,0,[40,60],vec![])] => [add_in(tag,11,0)]),
        g!(191, ["raise", view(json!(10),json!(30),json!(21))] => [anchor(20)]),
        g!(194, ["raise", view(json!(10),json!(30),json!(11))] => []),
        g!(197, ["raise", view(json!(10),N,N)] => []),
        g!(198, ["raise", view(N,json!(30),N)] => []),
        g!(201, ["raise", view(json!(10),json!(5),N)] => []),
        g!(204, ["anchor", view(N,json!(20),N),20] => [anchor(20)]),
        g!(207, ["anchor", view(N,json!(30),N),20] => [anchor(20),anchor(30)]),
        g!(210, ["anchor", view(N,json!(30),json!(26)),20] => [anchor(20),anchor(25)]),
        g!(213, ["anchor", view(json!(25),json!(18),N),20] => [anchor(20)]),
        g!(219, ["mark", mark_view(0,vec![[11,40]],vec![]),7,40] => [set_mark(7,40)]),
        g!(222, ["mark", mark_view(0,vec![[21,40]],vec![[11,20]]),7,40] => [set_mark(7,40)]),
        g!(225, ["mark", mark_view(50,vec![[11,40]],vec![]),7,40] => []),
        g!(228, ["mark", mark_view(0,vec![[21,40]],vec![[11,14]]),7,40] => []),
        g!(231, ["mark", mark_view(0,vec![[11,30]],vec![[31,50]]),7,40] => []),
    ]);
}

#[test]
fn index_holes_tags_and_clear_guards() {
    let s = space;
    let clear = |anchor: Value, newest: Value, threads: Vec<Value>, items: Vec<Value>| json!({"anchor":anchor,"newest":newest,"threads":threads,"items":items});
    let stored_20 = || store(json!(10), json!(30), N, vec![item(20, true, 0, &[], &[])]);
    check(&[
        g!(238, ["addHole",s(MAIN),10,5] => []),
        g!(239, ["addHole",s((7,3,0)),10,9] => []),
        g!(240, ["closeRange",s((7,0,0)),10,9] => []),
        g!(241, ["closeRange",s((0,0,2)),10,9] => []),
        g!(245, ["addHole",s(MAIN),3,8] => [add_all(3,8)]),
        g!(246, ["addHole",s((7,0,0)),3,8] => [add_thread(7,0,3,8)]),
        g!(247, ["addHole",s((7,3,0)),3,8] => [add_in((7,3,0),3,8)]),
        g!(248, ["addHole",s((0,0,2)),3,8] => [add_in((0,0,2),3,8)]),
        g!(249, ["closeRange",s(MAIN),3,8] => [remove_all(3,8)]),
        g!(250, ["closeRange",s((7,0,0)),3,8] => [remove_thread(7,0,3,8)]),
        g!(251, ["closeRange",s((0,4,0)),3,8] => [remove_in((0,4,0),3,8)]),
        g!(255, ["addHoleEverywhere",[mark(7,0,0),mark(9,20,0),mark(0,0,3)],1,30] =>
            [add_all(1,30),add((7,0,0),1,30),add_tags(7,0,1,30),add((9,0,0),21,30),add_tags(9,0,1,30),add((0,0,3),1,30),add_tags(0,3,1,30)]),
        g!(262, ["historyStart",json!({"spaces":[s((7,0,0)),s((0,3,0)),s((7,3,0))]}),0,10] =>
            [remove_all(1,9),remove_in((7,0,0),1,9),remove_in((0,3,0),1,9),remove_in((7,3,0),1,9)]),
        g!(264, ["historyStart",json!({"spaces":[]}),7,10] => [remove_thread(7,0,1,9)]),
        g!(267, ["retag",stored_20(),[s((0,0,3)),s((0,2,0))]] => [add((0,0,3),11,19),add((0,2,0),11,19)]),
        g!(270, ["retag",store(json!(10),json!(30),N,vec![row(20)]),[s((0,2,0))]] => []),
        g!(274, ["sentInPlace",stored_20(),false] => []),
        g!(275, ["sentInPlace",store(json!(10),json!(12),N,vec![row(20)]),true] => [stored(20)]),
        g!(276, ["sentInPlace",store(json!(10),json!(12),N,vec![item(20,false,7,&[2],&[])]),false] =>
            [add(MAIN,11,19),stored(20),add((7,0,0),11,19),add((7,2,0),11,19),add((0,2,0),11,19)]),
        g!(284, ["clearTo",clear(json!(10),json!(30),vec![],vec![]),40] =>
            [json!("noteCleared"),remove_all(1,40),remove_written(1,40),drop_marks(0),anchor(40)]),
        g!(286, ["clearTo",clear(json!(50),json!(30),vec![],vec![]),40] =>
            [json!("noteCleared"),remove_all(1,40),remove_written(1,40),drop_marks(0),anchor(50)]),
        g!(288, ["clearTo",clear(N,N,vec![],vec![]),0] => [json!("noteCleared"),drop_marks(0)]),
        g!(292, ["clear",clear(N,N,vec![mark(7,15,0)],vec![]),0] =>
            [drop_marks(0),add_all(1,0),add((7,0,0),1,0),add_tags(7,0,1,0),json!("noteCleared")]),
        g!(294, ["clear",clear(json!(10),N,vec![mark(7,15,0)],vec![]),0] =>
            [drop_marks(0),add_all(1,10),add((7,0,0),1,10),add_tags(7,0,1,10),json!("noteCleared")]),
        g!(297, ["clear",clear(json!(10),json!(30),vec![],vec![]),0] => [drop_marks(0),add_all(1,30),json!("noteCleared")]),
        g!(300, ["clear",clear(json!(10),json!(30),vec![],vec![item(12,true,7,&[2],&[]),item(15,true,7,&[],&[])]),7] =>
            [drop_marks(7),add(MAIN,12,15),add((7,0,0),12,15),add((7,2,0),12,15),add((0,2,0),12,15),
             add(MAIN,12,15),add((7,0,0),12,15),deleted(12),deleted(15)]),
        g!(304, ["clear",clear(json!(10),json!(30),vec![],vec![]),7] => [drop_marks(7)]),
    ]);
}

functions! {
    upper => storeUpper(ids: Vec<u64>);
    random => storeRandom(ids: Vec<u64>);
    hole => addHole(sp: Value, lo: u64, hi: u64);
    hole_all => addHoleEverywhere(lo: u64, hi: u64);
    close => closeRange(sp: Value, lo: u64, hi: u64);
    raise_mark => raiseMark(thread: u64, closed: Vec<[u64; 2]>, top: u64);
    delete_received => deleteAsReceived(ids: Vec<u64>);
    call => call(c: Value);
    raise_on_fill => raiseOverMainHoles(n: u64);
    applied => applied(steps: Vec<Value>);
    stale => stale(steps: Vec<Value>);
}

#[test]
fn writes_dialog_top_guards() {
    let top = |anchor: Value, above: Value, id: u64, confirms: bool, new_state: bool| {
        (
            json!({"anchor":anchor,"lowestAbove":above}),
            json!({"top":id,"confirms":confirms,"newState":new_state}),
        )
    };
    let look_above = [upper(vec![15]), hole(space(MAIN), 20, TOP)];
    let first = [upper(vec![15]), hole_all(1, 14), anchor(15)];
    let c = |line, anchor, above, id, confirms, new_state, expected| {
        let (view, args) = top(anchor, above, id, confirms, new_state);
        Case {
            line,
            input: json!(["dialogTop", view, args]),
            expected,
        }
    };
    check(&[
        c(28, json!(10), N, 5, true, false, json!([upper(vec![5])])),
        c(29, json!(10), N, 10, true, false, json!([upper(vec![10])])),
        c(30, json!(10), N, 15, true, false, json!([upper(vec![15])])),
        c(32, json!(10), json!(20), 15, true, false, json!(look_above)),
        c(33, json!(30), json!(20), 15, true, false, json!(look_above)),
        c(35, N, N, 15, true, false, json!(first)),
        c(37, N, json!(20), 15, true, false, json!(look_above)),
        c(39, N, N, 15, true, true, json!(first)),
        c(39, N, N, 15, true, false, json!(first)),
        c(40, json!(4), N, 15, true, true, json!([upper(vec![15])])),
        c(
            42,
            N,
            N,
            1,
            true,
            false,
            json!([upper(vec![1]), hole_all(1, 0), anchor(1)]),
        ),
        c(
            47,
            json!(4),
            N,
            9,
            false,
            true,
            json!([upper(vec![9]), hole_all(5, 8), anchor(9)]),
        ),
        c(
            48,
            json!(4),
            json!(12),
            9,
            false,
            true,
            json!([upper(vec![9]), hole_all(5, 8), anchor(9)]),
        ),
        c(
            50,
            N,
            N,
            9,
            false,
            true,
            json!([upper(vec![9]), hole_all(1, 8), anchor(9)]),
        ),
        c(52, json!(9), N, 9, false, true, json!([upper(vec![9])])),
        c(53, json!(12), N, 9, false, true, json!([upper(vec![9])])),
        c(55, json!(4), N, 9, false, false, json!([upper(vec![9])])),
        c(56, N, N, 9, false, false, json!([upper(vec![9])])),
    ]);
}

fn with(mut record: Value, fields: Value) -> Value {
    record
        .as_object_mut()
        .unwrap()
        .extend(fields.as_object().unwrap().clone());
    record
}

fn write_page(sp: (u64, u64, u64), page: &[u64], closed: [u64; 2]) -> Value {
    call(ctor!(storeFill, sp:space(sp), page:page, closed:closed))
}

fn close_page(sp: (u64, u64, u64), closed: [u64; 2], channel: bool) -> Value {
    json!({"closeFill":{"sp":space(sp),"answer":[6,8],"closed":closed,"n₀":0,"channel":channel}})
}

fn fill_steps(
    sp: (u64, u64, u64),
    page: &[u64],
    closed: [u64; 2],
    gone: &[u64],
    channel: bool,
) -> Vec<Value> {
    vec![
        write_page(sp, page, closed),
        call(ctor!(deleteIds,ids:gone)),
        close_page(sp, closed, channel),
    ]
}

#[test]
fn writes_fill_guards() {
    let chan = json!({"gapMoved":false,"invalidated":true,"shapeOk":true,"filled":[5,10],
        "reconciles":false,"cands":null,"batch":[],"confirmed":false,"answer":[6,8],"next":100,
        "sp":space(MAIN),"page":[6,8],"gone":[],"newestAtSend":0,"reopened":[]});
    let private = with(
        chan.clone(),
        json!({"reconciles":true,"cands":[7],"batch":[7],"confirmed":true,"gone":[7]}),
    );
    let moved = with(chan.clone(), json!({"gapMoved":true}));
    let c = |overrides| with(chan.clone(), overrides);
    let p = |overrides| with(private.clone(), overrides);
    let m = |overrides| with(moved.clone(), overrides);
    let applied_chan = || applied(fill_steps(MAIN, &[6, 8], [5, 10], &[], true));
    let private_edges = || {
        let mut steps = fill_steps(MAIN, &[6, 8], [6, 9], &[7], false);
        steps.extend([
            call(hole(space(MAIN), 5, 5)),
            call(hole(space(MAIN), 10, 10)),
        ]);
        steps
    };
    let mut reopened = private_edges();
    reopened.extend([call(hole(space(MAIN), 6, 6)), call(hole(space(MAIN), 9, 9))]);
    let stale_steps = || {
        stale(vec![
            write_page(MAIN, &[6, 8], [5, 10]),
            call(ctor!(markUnverified,ids:[6,8])),
            close_page(MAIN, [5, 10], true),
        ])
    };
    let mut raised = fill_steps(MAIN, &[6, 8], [5, TOP], &[], true);
    raised.push(raise_on_fill(8));
    check(&[
        g!(74, ["writeFill",chan.clone(),[5,10]] => applied_chan()),
        g!(76, ["writeFill",c(json!({"page":[]})),[5,10]] => applied(fill_steps(MAIN,&[],[5,10],&[],true))),
        g!(79, ["writeFill",chan.clone(),[4,10]] => "guarded"),
        g!(80, ["writeFill",chan.clone(),[5,11]] => "guarded"),
        g!(81, ["writeFill",chan.clone(),[7,10]] => "guarded"),
        g!(83, ["writeFill",private.clone(),[5,10]] => applied(fill_steps(MAIN,&[6,8],[5,10],&[7],false))),
        g!(84, ["writeFill",private.clone(),[6,9]] => applied(private_edges())),
        g!(87, ["writeFill",p(json!({"reopened":[6,9,12]})),[6,9]] => applied(reopened)),
        g!(91, ["writeFill",p(json!({"cands":null})),[5,10]] => "guarded"),
        g!(93, ["writeFill",p(json!({"confirmed":false})),[5,10]] => "guarded"),
        g!(94, ["writeFill",p(json!({"batch":[]})),[5,10]] => "guarded"),
        g!(97, ["writeFill",moved.clone(),[5,10]] => stale_steps()),
        g!(99, ["writeFill",m(json!({"next":10})),[5,10]] => "raced"),
        g!(100, ["writeFill",m(json!({"next":11})),[5,10]] => stale_steps()),
        g!(101, ["writeFill",p(json!({"gapMoved":true})),[5,10]] => "raced"),
        g!(102, ["writeFill",m(json!({"invalidated":false})),[5,10]] => "raced"),
        g!(103, ["writeFill",moved.clone(),[4,10]] => "raced"),
        g!(106, ["writeFill",c(json!({"filled":[5,TOP]})),[5,TOP]] => applied(raised)),
        g!(108, ["writeFill",c(json!({"filled":[5,TOP],"page":[]})),[5,TOP]] => applied(fill_steps(MAIN,&[],[5,TOP],&[],true))),
        g!(110, ["writeFill",p(json!({"filled":[5,TOP]})),[5,TOP]] => applied(fill_steps(MAIN,&[6,8],[5,TOP],&[7],false))),
        g!(111, ["writeFill",c(json!({"filled":[5,TOP],"sp":space((7,0,0))})),[5,TOP]] =>
            applied(fill_steps((7,0,0),&[6,8],[5,TOP],&[],true))),
        g!(192, ["appliedSteps",chan.clone(),[4,10]] => fill_steps(MAIN,&[6,8],[4,10],&[],true)),
        g!(193, ["writeFill",chan.clone(),[5,10]] => applied_chan()),
        g!(193, ["appliedSteps",chan,[5,10]] => fill_steps(MAIN,&[6,8],[5,10],&[],true)),
    ]);
}

#[test]
fn writes_close_and_raise_guards() {
    let whole = json!({"proven":3,"keptHoles":[]});
    let kept = json!({"proven":20,"keptHoles":[[9,10]]});
    let thread = space((7, 0, 0));
    let tag = space((7, 3, 0));
    let comments = space((11, 0, 0));
    check(&[
        g!(117, ["expandClose",whole.clone(),space(MAIN),[6,8],[5,10],0,false] => [close(space(MAIN),5,10)]),
        g!(119, ["keptWindow",20,[6,8],[5,10],0] => [9,10]),
        g!(120, ["expandClose",kept,space(MAIN),[6,8],[5,10],0,false] => [close(space(MAIN),5,8)]),
        g!(123, ["keptWindow",20,[6,8],[5,10],20] => N),
        g!(125, ["expandClose",whole.clone(),thread.clone(),[6,8],[5,10],0,true] =>
            [close(thread.clone(),5,10),raise_mark(7,vec![[5,10]],8)]),
        g!(127, ["expandClose",whole.clone(),thread.clone(),[6,8],[5,10],0,false] => [close(thread,5,10)]),
        g!(128, ["expandClose",whole,tag.clone(),[6,8],[5,10],0,true] => [close(tag,5,10)]),
        g!(130, ["expandRaise",json!({"anchor":3,"passed":[[4,5]]}),8] => [hole_all(4,5),anchor(8)]),
        g!(131, ["expandRaise",json!({"anchor":8,"passed":[]}),8] => []),
        g!(132, ["expandRaise",json!({"anchor":9,"passed":[]}),8] => []),
        g!(133, ["expandRaise",json!({"anchor":null,"passed":[[1,2]]}),8] => [hole_all(1,2),anchor(8)]),
        g!(202, ["threadClose",comments.clone(),[[3,5],[8,9]],[4,9],true] =>
            [close(comments.clone(),3,5),close(comments.clone(),8,9),raise_mark(11,vec![[3,5],[8,9]],9)]),
        g!(204, ["threadClose",comments.clone(),[[3,5]],json!([]),true] => [close(comments.clone(),3,5)]),
        g!(205, ["threadClose",comments.clone(),[[3,5]],[4],false] => [close(comments,3,5)]),
    ]);
}

#[test]
fn writes_reset_and_previous_state_guards() {
    let reset = |anchor: Value, newest: Value, above: &[u64]| json!({"anchor":anchor,"newest":newest,"above":above});
    let prev = |start: u64, anchor: Value| json!({"start":start,"anchor":anchor});
    let chat = |tops: &[u64], past: bool| ctor!(chat, top:6,tops:tops,past:past);
    let at = |tops: &[u64]| ctor!(channelAt, top:6,tops:tops);
    let moved =
        |tops: &[u64], fresh: bool| ctor!(channelMoved,top:6,tops:tops,fresh:fresh,storedAny:false);
    let ghost_tail = || reset(json!(5), json!(9), &[8, 9]);
    let listing = || reset(json!(9), json!(6), &[]);
    let reset_hole = || hole_all(1, TOP);
    let close_top = || close(space(MAIN), 6, TOP);
    let pinned = |hi| hole(space((0, 1024, 0)), 1, hi);
    let drop = json!("dropAnchor");
    let unverified = json!("markUnverifiedAll");
    check(&[
        g!(141, ["reset",reset(json!(5),json!(7),&[]),ctor!(unlisted,confirms:true)] => [reset_hole(),drop.clone()]),
        g!(142, ["reset",reset(json!(5),json!(7),&[]),ctor!(unlisted,confirms:false)] => [reset_hole()]),
        g!(144, ["reset",ghost_tail(),chat(&[6],false)] =>
            [reset_hole(),drop.clone(),upper(vec![6]),delete_received(vec![8,9]),close_top(),anchor(6)]),
        g!(147, ["reset",reset(N,N,&[]),chat(&[6],false)] => [reset_hole(),drop.clone(),upper(vec![6]),anchor(6)]),
        g!(150, ["reset",ghost_tail(),chat(&[6],true)] => [reset_hole(),drop.clone(),random(vec![6]),anchor(9)]),
        g!(152, ["reset",reset(N,N,&[]),ctor!(chat,top:0,tops:json!([]),past:true)] => [reset_hole(),drop.clone()]),
        g!(155, ["reset",listing(),at(&[6])] => [reset_hole(),upper(vec![6]),close_top(),anchor(6)]),
        g!(157, ["reset",reset(json!(6),json!(6),&[]),at(&[6])] => [reset_hole(),upper(vec![6]),close_top()]),
        g!(159, ["reset",reset(json!(3),json!(6),&[]),at(&[6])] => [reset_hole(),upper(vec![6])]),
        g!(160, ["reset",reset(json!(9),json!(8),&[8]),at(&[6])] => [reset_hole(),upper(vec![6])]),
        g!(162, ["reset",listing(),moved(&[6],false)] => [reset_hole(),upper(vec![6]),anchor(6),close_top(),unverified.clone()]),
        g!(164, ["reset",reset(N,N,&[]),moved(&[6],true)] => [reset_hole(),upper(vec![6]),anchor(6)]),
        g!(165, ["reset",reset(N,N,&[]),"channelNoTop"] => [reset_hole(),drop.clone(),unverified.clone()]),
        g!(167, ["reset",reset(json!(9),json!(9),&[9]),ctor!(channelPast,top:6,tops:[6])] => [reset_hole(),upper(vec![6])]),
        g!(173, ["prev",prev(4,json!(3)),9] => [hole_all(4,8),pinned(8),anchor(9)]),
        g!(175, ["prev",prev(1,N),9] => [hole_all(1,8),pinned(8),anchor(9)]),
        g!(177, ["prev",prev(9,json!(8)),9] => [anchor(9)]),
        g!(178, ["prev",prev(10,json!(9)),9] => []),
        g!(179, ["prev",prev(13,json!(12)),9] => []),
        g!(181, ["prev",prev(4,json!(12)),9] => [hole_all(4,8),pinned(8)]),
        g!(183, ["prev",prev(4,json!(3)),0] => [hole_all(4,TOP),pinned(TOP)]),
        g!(185, ["topicReset",[1,2],11,5] => [hole(space((11,0,0)),5,TOP),hole(space((11,1,0)),5,TOP),hole(space((11,2,0)),5,TOP)]),
        g!(187, ["topicReset",[1],11,0] => [hole(space((11,0,0)),1,TOP),hole(space((11,1,0)),1,TOP)]),
        g!(195, ["reset",ghost_tail(),chat(&[],false)] => [reset_hole(),drop.clone(),delete_received(vec![8,9]),anchor(6)]),
        g!(197, ["reset",ghost_tail(),chat(&[],true)] => [reset_hole(),drop,anchor(9)]),
        g!(198, ["reset",listing(),at(&[])] => [reset_hole()]),
        g!(199, ["reset",listing(),moved(&[],false)] => [reset_hole(),anchor(6),unverified]),
    ]);
}

const ALL_IDS: &[u64] = &[1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
const BASE: &[u64] = &[1, 2];
const FOUR_FIVE: &[u64] = &[1, 2, 4, 5];
const FOUR_SEVEN: &[u64] = &[1, 2, 4, 5, 6, 7];
const TAGS: &[u64] = &[1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384];

fn model_config(channel: bool, threads: &[u64], customs: &[u64], msgs: Vec<Value>) -> Value {
    json!({"channel":channel,"threads":threads,"customs":customs,"msgs":msgs})
}

fn msg(id: u64, thread: u64, tags: u64, custom: &[u64]) -> Value {
    json!({"id":id,"thread":thread,"tags":tags,"custom":custom})
}

functions! {
    in_order => inOrder(ids: Vec<u64>);
    random_op => random(id: u64);
    hole_every => holeEvery(lo: u64, hi: u64);
    remove_hole => removeHole(thread: u64, tag: u64, custom: u64, lo: u64, hi: u64);
    add_hole => addHole(thread: u64, tag: u64, custom: u64, lo: u64, hi: u64);
    seed => seed(thread: u64, tag: u64, custom: u64);
    sent => sentInPlace(id: u64, sequenced: bool);
    retag => retag(id: u64, tags: u64, custom: Vec<u64>);
    set_anchor => setAnchor(set: bool, anchor: u64);
}

fn order() -> Value {
    in_order(vec![1, 2, 3])
}

fn fill_op(thread: u64, page: &[u64], lo: u64, hi: u64, sent: u64) -> Value {
    ctor!(fill, thread:thread, tag:0, custom:0, page:page, gone:json!([]), lo:lo, hi:hi, sent:sent)
}

fn model_input(cfg: &Value, ops: &[Value]) -> Value {
    json!(["holeStore", cfg, ops, 10])
}

fn snapshot(
    stored: &[u64],
    anchor: Option<u64>,
    main: &[u64],
    tags: &[u64],
    tag1: &[u64],
) -> String {
    let mut text = format!(
        "stored={} anchor={} main={}",
        json!(stored),
        anchor.map_or_else(|| "-".to_owned(), |a| a.to_string()),
        json!(main)
    );
    for &t in TAGS {
        text.push_str(&format!(
            " t{t}={}",
            json!(if t == 1 { tag1 } else { tags })
        ));
    }
    text
}

fn thread_snapshot(
    mut text: String,
    holes: &[u64],
    mark: u64,
    seeded_tag: Option<(u64, &[u64])>,
) -> String {
    text.push_str(&format!(" th11={} mark11={mark}", json!(holes)));
    for &t in TAGS {
        let holes = seeded_tag
            .filter(|(tag, _)| *tag == t)
            .map_or(ALL_IDS, |(_, holes)| holes);
        text.push_str(&format!(" th11t{t}={}", json!(holes)));
    }
    text
}

enum ModelExpected {
    Last(String),
    Trace(Vec<String>),
    Contains(&'static str),
    Same {
        other: Value,
        fields: &'static str,
    },
    Different {
        other: Value,
        fields: &'static str,
        other_fields: &'static str,
    },
}

struct ModelCase {
    line: u32,
    input: Value,
    expected: ModelExpected,
}

fn last_snapshot(result: &Value) -> &str {
    result.as_array().unwrap().last().unwrap().as_str().unwrap()
}

fn check_fields(snapshot: &str, expected: &str, line: u32) {
    let fields: Vec<_> = snapshot.split_whitespace().collect();
    for field in expected.split_whitespace() {
        assert!(
            fields.contains(&field),
            "guard {line}: missing field {field} in {snapshot}"
        );
    }
}

fn check_model(cases: &[ModelCase]) {
    let mut args = Vec::new();
    for case in cases {
        args.push(case.input.to_string());
        match &case.expected {
            ModelExpected::Same { other, .. } | ModelExpected::Different { other, .. } => {
                args.push(other.to_string())
            }
            _ => {}
        }
    }
    let args: Vec<_> = args.iter().map(String::as_str).collect();
    let outputs = common::run("Guardindex", &args);
    let mut values = outputs
        .iter()
        .map(|line| serde_json::from_str::<Value>(line).unwrap());
    for case in cases {
        let result = values.next().unwrap();
        let last = last_snapshot(&result);
        let line = case.line;
        mapped_case(line);
        match &case.expected {
            ModelExpected::Last(expected) => assert_eq!(last, expected, "guard {line}"),
            ModelExpected::Trace(expected) => assert_eq!(result, json!(expected), "guard {line}"),
            ModelExpected::Contains(part) => {
                assert!(
                    last.contains(part),
                    "guard {line}: missing {part:?} in {last}"
                );
            }
            ModelExpected::Same { other: _, fields } => {
                let other = values.next().unwrap();
                assert_eq!(last, last_snapshot(&other), "guard {line}");
                check_fields(last, fields, line);
            }
            ModelExpected::Different {
                other: _,
                fields,
                other_fields,
            } => {
                let other = values.next().unwrap();
                assert_ne!(last, last_snapshot(&other), "guard {line}");
                check_fields(last, fields, line);
                check_fields(last_snapshot(&other), other_fields, line);
            }
        }
    }
    assert!(values.next().is_none());
}

#[test]
fn negative_controls_at_exact_range_edges() {
    let tag = space((7, 3, 0));
    let covered = json!({"anchor":10,"mark":0,"closed":[[21,40]],"holes":[[11,20]]});
    let one_short = json!({"anchor":10,"mark":0,"closed":[[21,40]],"holes":[[11,19]]});
    check(&[
        g!(0, ["addHole",tag.clone(),10,10] => [add_in((7,3,0),10,10)]),
        g!(0, ["addHole",tag,10,9] => []),
        g!(0, ["mark",covered,7,40] => [set_mark(7,40)]),
        g!(0, ["mark",one_short,7,40] => []),
    ]);
}

macro_rules! model {
    ($line:literal, $cfg:expr, [$($op:expr),+] => $expected:expr) => {
        ModelCase { line: $line, input:model_input($cfg,&[$($op),+]), expected:$expected }
    };
    ($line:literal, $cfg:expr, $ops:expr => $expected:expr) => {
        ModelCase { line: $line, input:model_input($cfg,&$ops), expected:$expected }
    };
}

#[test]
fn hole_store_delivery_retag_and_fill_guards() {
    use ModelExpected::{Last, Same, Trace};
    let plain = &model_config(true, &[], &[], vec![]);
    let tagged = &model_config(true, &[], &[], vec![msg(8, 0, 1, &[])]);
    let pinnable = &model_config(true, &[], &[], vec![msg(8, 0, 0, &[])]);
    let threaded = &model_config(true, &[11], &[], vec![]);
    let thread_msgs = &model_config(
        true,
        &[11],
        &[],
        vec![msg(4, 11, 0, &[]), msg(5, 11, 0, &[])],
    );
    let clear_tag = || remove_hole(0, 1, 0, 4, 7);
    let tag8 = || snapshot(&[1, 2, 3, 8], Some(3), FOUR_SEVEN, BASE, FOUR_SEVEN);
    let initial_order = || snapshot(&[1, 2, 3], Some(3), BASE, BASE, BASE);
    let thread_holes = || snapshot(&[1, 2, 3], Some(3), FOUR_FIVE, FOUR_FIVE, FOUR_FIVE);
    let filled_thread = || snapshot(&[1, 2, 3, 4, 5], Some(3), &[1, 2, 4], BASE, BASE);
    let six = snapshot(
        &[1, 2, 3, 4, 5, 6],
        Some(6),
        &[1, 2, 3, 4, 5],
        &[1, 2, 3, 4, 5],
        &[1, 2, 3, 4, 5],
    );
    check_model(&[
        model!(15, plain, [random_op(5)] => Last(snapshot(&[5],None,ALL_IDS,ALL_IDS,ALL_IDS))),
        model!(20, plain, [order()] => Last(initial_order())),
        model!(22, plain, [order(),random_op(7)] => Last(snapshot(&[1,2,3,7],Some(3),&[1,2,4,5,6],BASE,BASE))),
        model!(26, plain, [order(),random_op(7),remove_hole(0,0,0,4,6),random_op(7)] =>
            Same { other:model_input(plain,&[order(),random_op(7),remove_hole(0,0,0,4,6)]),
                   fields:"stored=[1,2,3,7] anchor=7 main=[1,2] t1=[1,2]" }),
        model!(30, plain, [order(),hole_every(5,6),remove_hole(0,0,0,5,5)] =>
            Last(snapshot(&[1,2,3],Some(3),&[1,2,6],&[1,2,6],&[1,2,6]))),
        model!(34, plain, [set_anchor(true,4)] => Last(snapshot(&[],Some(4),ALL_IDS,ALL_IDS,ALL_IDS))),
        model!(39, tagged, [order(),random_op(8)] => Last(tag8())),
        model!(46, pinnable, [order(),random_op(8),retag(8,1,vec![])] =>
            Same { other:model_input(tagged,&[order(),random_op(8)]),
                   fields:"stored=[1,2,3,8] anchor=3 main=[1,2,4,5,6,7] t1=[1,2,4,5,6,7]" }),
        model!(47, tagged, [order(),random_op(8),clear_tag(),retag(8,0,vec![])] =>
            Same { other:model_input(tagged,&[order(),random_op(8),clear_tag()]), fields:"t1=[1,2] main=[1,2,4,5,6,7]" }),
        model!(49, pinnable, [order(),retag(2,1,vec![])] =>
            Same { other:model_input(plain,&[order()]), fields:"stored=[1,2,3] anchor=3 t1=[1,2]" }),
        model!(50, pinnable, [order(),retag(8,1,vec![])] =>
            Same { other:model_input(plain,&[order()]), fields:"stored=[1,2,3] anchor=3 t1=[1,2]" }),
        model!(51, pinnable, [order(),retag(8,1,vec![]),random_op(8)] =>
            Same { other:model_input(tagged,&[order(),random_op(8)]), fields:"stored=[1,2,3,8] t1=[1,2,4,5,6,7]" }),
        model!(54, tagged, [order(),ctor!(randomBatch,ids:[8,6,8,2])] =>
            Same { other:model_input(tagged,&[order(),random_op(8),random_op(6)]),
                   fields:"stored=[1,2,3,6,8] anchor=3 main=[1,2,4,5,6,7] t1=[1,2,4,5,6,7]" }),
        model!(57, plain, [order(),remove_hole(0,1,0,1,2),random_op(6),ctor!(fillToTop,n:6)] =>
            Last(snapshot(&[1,2,3,6],Some(6),FOUR_FIVE,FOUR_FIVE,&[4,5]))),
        model!(64, threaded, [order(),remove_hole(11,0,0,1,10),hole_every(4,5)] =>
            Last(thread_snapshot(thread_holes(),&[4,5],0,None))),
        model!(66, threaded, [order(),seed(11,1,0),remove_hole(11,0,0,1,10),hole_every(4,5)] =>
            Last(thread_snapshot(thread_holes(),&[4,5],0,Some((1,&[4,5]))))),
        model!(74, thread_msgs, [order(),fill_op(11,&[4,5],1,10,0)] =>
            Last(thread_snapshot(filled_thread(),&[],5,None))),
        model!(76, thread_msgs, [seed(11,2,0),order(),fill_op(11,&[4,5],1,10,0)] =>
            Last(thread_snapshot(filled_thread(),&[],5,Some((2,&[]))))),
        model!(82, tagged, [order(),fill_op(0,&[7,8],6,9,0)] =>
            Last(snapshot(&[1,2,3,7,8],Some(3),FOUR_FIVE,BASE,FOUR_FIVE))),
        model!(87, plain, [order(),random_op(9),fill_op(0,&[5],4,8,3)] =>
            Last(snapshot(&[1,2,3,5,9],Some(5),&[1,2,6,7,8],BASE,BASE))),
        model!(92, plain, [in_order(vec![1,2,3,4,5,6]),ctor!(dialogAnchor,top:3)] => Trace(vec![six.clone(),six])),
    ]);
}

#[test]
fn hole_store_custom_spaces_guards() {
    use ModelExpected::{Different, Same};
    let plain = &model_config(false, &[], &[0], vec![]);
    let saved_8 = &model_config(false, &[], &[0], vec![msg(8, 0, 0, &[0])]);
    let saved_5 = &model_config(false, &[], &[0], vec![msg(5, 0, 0, &[0])]);
    let tagged_5 = &model_config(false, &[], &[0], vec![msg(5, 0, 1, &[0])]);
    let clear_custom = || remove_hole(0, 0, 1, 1, 10);
    let batch = || in_order(vec![4, 5, 6]);
    let custom_batch = || remove_hole(0, 0, 1, 4, 6);
    let add_custom = || add_hole(0, 0, 1, 4, 7);
    let with_custom = "stored=[1,2,3,8] main=[1,2,4,5,6,7] c0=[4,5,6,7]";
    let delivered = "stored=[1,2,3,4,5,6] anchor=6 c0=[1,2,3,7,8,9,10]";
    check_model(&[
        model!(100, saved_8, [order(),clear_custom(),random_op(8)] =>
            Same { other:model_input(plain,&[order(),clear_custom(),random_op(8),add_custom()]), fields:with_custom }),
        model!(102, saved_8, [order(),clear_custom(),random_op(8)] =>
            Different { other:model_input(plain,&[order(),clear_custom(),random_op(8)]), fields:with_custom,
                        other_fields:"stored=[1,2,3,8] main=[1,2,4,5,6,7] c0=[]" }),
        model!(106, saved_5, [order(),batch()] =>
            Same { other:model_input(plain,&[order(),batch(),custom_batch()]), fields:delivered }),
        model!(110, tagged_5, [order(),batch()] =>
            Same { other:model_input(plain,&[order(),batch(),custom_batch()]), fields:"c0=[1,2,3,7,8,9,10] c0t1=[1,2,3,4,5,6,7,8,9,10]" }),
        model!(112, tagged_5, [seed(0,1,1),order(),batch()] =>
            Same { other:model_input(plain,&[seed(0,1,1),order(),batch(),custom_batch(),remove_hole(0,1,1,4,6)]),
                   fields:"c0=[1,2,3,7,8,9,10] c0t1=[1,2,3,7,8,9,10]" }),
        model!(116, plain, [order(),clear_custom(),hole_every(4,5)] =>
            Same { other:model_input(plain,&[order(),clear_custom(),hole_every(4,5),add_hole(0,0,1,4,5)]), fields:"c0=[4,5] main=[1,2,4,5]" }),
        model!(118, plain, [order(),clear_custom(),hole_every(4,5)] =>
            Different { other:model_input(plain,&[order(),clear_custom()]), fields:"c0=[4,5] main=[1,2,4,5]", other_fields:"c0=[] main=[1,2]" }),
        model!(122, saved_8, [order(),clear_custom(),retag(8,0,vec![]),random_op(8),retag(8,0,vec![0])] =>
            Same { other:model_input(plain,&[order(),clear_custom(),random_op(8),add_custom()]), fields:with_custom }),
        model!(126, plain, [seed(0,1,1),clear_custom()] =>
            Different { other:model_input(plain,&[seed(0,1,1),clear_custom(),remove_hole(0,1,1,1,10)]),
                        fields:"c0=[] c0t1=[1,2,3,4,5,6,7,8,9,10]", other_fields:"c0=[] c0t1=[]" }),
    ]);
}

#[test]
fn hole_store_clear_start_and_sent_guards() {
    use ModelExpected::{Contains, Same};
    let plain = &model_config(true, &[], &[], vec![]);
    let threaded = &model_config(true, &[11], &[], vec![]);
    let thread_msgs = &model_config(
        true,
        &[11],
        &[],
        vec![msg(4, 11, 0, &[]), msg(5, 11, 0, &[])],
    );
    let thread_tagged = &model_config(
        true,
        &[11],
        &[],
        vec![msg(4, 11, 0, &[]), msg(5, 11, 1, &[])],
    );
    let above = || add_hole(0, 0, 0, 9, 10);
    let del = |id: u64| ctor!(delete,id:id);
    let retained = "stored=[] anchor=8 main=[9,10] t1=[9,10]";
    let empty = "stored=[] anchor=3 main=[1,2,3,4,5,6,7,8]";
    let clear_thread = || [order(), in_order(vec![4, 5, 6]), ctor!(clearThread,th:11)];
    let clear_mark = || {
        [
            order(),
            fill_op(11, &[4, 5], 1, 10, 0),
            ctor!(clearThread,th:11),
        ]
    };
    let start = |th: u64, id: u64| ctor!(historyStart,th:th,id:id);
    let no_anchor = || model_input(threaded, &[set_anchor(false, 0)]);
    let sent_fields = "stored=[1,2,3,6] anchor=3 main=[1,2,4,5]";
    check_model(&[
        model!(133, threaded, [order(),random_op(8),above(),ctor!(clearTo,top:8)] =>
            Same { other:model_input(threaded,&[order(),random_op(8),above(),del(1),del(2),del(3),del(8),
                   remove_hole(0,0,0,1,8),remove_hole(11,0,0,1,8),set_anchor(true,8)]),fields:retained }),
        model!(136, threaded, [order(),random_op(8),above(),ctor!(clearTo,top:8)] => Contains(retained)),
        model!(141, threaded, [order(),random_op(8),json!("clearChat")] =>
            Same { other:model_input(threaded,&[order(),random_op(8),hole_every(1,8),del(1),del(2),del(3),del(8)]),fields:empty }),
        model!(143, threaded, [order(),random_op(8),json!("clearChat")] => Contains("stored=[] anchor=3 main=[1,2,3,4,5,6,7,8] ")),
        model!(149, thread_tagged, clear_thread() =>
            Contains("stored=[1,2,3,6] anchor=6 main=[1,2,4,5] t1=[1,2,4,5] t2=[1,2] ")),
        model!(151, thread_tagged, clear_thread() =>
            Contains(" th11=[1,2,3,4,5,7,8,9,10] ")),
        model!(155, thread_msgs, clear_mark() => Contains(" mark11=0 ")),
        model!(156, thread_msgs, [order(),fill_op(11,&[4,5],1,10,0)] => Contains(" mark11=5 ")),
        model!(160, threaded, [start(11,5)] => Contains(" th11=[5,6,7,8,9,10] ")),
        model!(161, threaded, [start(11,5)] => Contains("main=[1,2,3,4,5,6,7,8,9,10] ")),
        model!(162, threaded, [start(0,5)] => Contains("main=[5,6,7,8,9,10] t1=[5,6,7,8,9,10] ")),
        model!(163, threaded, [start(0,5)] => Contains(" th11=[5,6,7,8,9,10] ")),
        model!(164, threaded, [start(0,1)] => Same { other:no_anchor(),fields:"anchor=- main=[1,2,3,4,5,6,7,8,9,10]" }),
        model!(165, threaded, [start(11,1)] => Same { other:no_anchor(),fields:"anchor=- th11=[1,2,3,4,5,6,7,8,9,10]" }),
        model!(171, plain, [order(),sent(4,true)] => Contains("stored=[1,2,3,4] anchor=4 main=[1,2] ")),
        model!(172, plain, [order(),random_op(5),sent(6,true)] => Contains("stored=[1,2,3,5,6] anchor=3 main=[1,2,4] ")),
        model!(173, thread_msgs, [order(),sent(4,true)] => Contains(" th11=[1,2,3,4,5,6,7,8,9,10] mark11=0 ")),
        model!(174, plain, [order(),sent(6,false)] => Same { other:model_input(plain,&[order(),random_op(6)]),fields:sent_fields }),
        model!(175, plain, [order(),random_op(6),sent(6,true)] => Same { other:model_input(plain,&[order(),random_op(6)]),fields:sent_fields }),
        model!(176, plain, [order(),random_op(6),sent(6,false)] => Same { other:model_input(plain,&[order(),random_op(6)]),fields:sent_fields }),
    ]);
}

fn mapped_case(line: u32) {
    if line == 0 {
        return;
    }
    let thread = std::thread::current();
    let test = format!("guard_index::{}", thread.name().unwrap());
    let matches = include_str!("../checks/guards/index.tsv")
        .lines()
        .filter(|row| {
            let mut fields = row.split('\t');
            fields.nth(1).unwrap().parse::<u32>().unwrap() == line
                && fields.next() == Some(test.as_str())
        })
        .count();
    assert_eq!(matches, 1, "{test} source line {line}");
}
