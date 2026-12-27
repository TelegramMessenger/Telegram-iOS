use super::*;

fn run_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn combined_index_ties_and_thread_tag_summary_encoding() {
    run_case(
        "ML01",
        vec![
            (
                json!([
                    "messagelast",
                    "sort",
                    [
                        [100, 8, 2],
                        [100, 7, 5],
                        [100, 7, 1],
                        [100, 7, 1],
                        [99, 9, 2],
                        [100, -1, 5]
                    ]
                ]),
                json!([
                    [99, 9, 2],
                    [100, -1, 5],
                    [100, 7, 1],
                    [100, 7, 1],
                    [100, 7, 5],
                    [100, 8, 2]
                ]),
            ),
            (
                json!([
                    "messagelast",
                    "summary",
                    [[8, 3], [0x8000_0000_u32, 7]],
                    10,
                    true
                ]),
                json!([{"u":10,"h":true,"ts":[{"t":8,"c":3},{"t":i32::MIN,"c":7}]},[[8,3],[0x8000_0000_u32,7]],1]),
            ),
            (
                json!(["messagelast", "summary", [[1, 2]], 2, false]),
                json!([{"u":2,"h":false,"ts":[{"t":1,"c":2}]},[[1,2]],0]),
            ),
        ],
    );
}

#[test]
fn automatic_thread_metadata_exclusive_pages_and_empty_rows() {
    run_case(
        "ML02",
        vec![
            (
                json!(["messagelast","tx",["put",0,1,90,{"thread":7}],["put",0,2,100,{"thread":7}],
            ["put",0,3,100,{"thread":8}],["put",0,4,120,{"thread":9}]]),
                json!([]),
            ),
            (
                json!([
                    "messagelast",
                    "tx",
                    ["page", "lower", "upper", 0],
                    ["page", "upper", "lower", 2],
                    ["page", [100, 7, 2], [120, 9, 4], 10],
                    ["legacy", 88],
                    ["delete", 0, 2]
                ]),
                json!([
                    [[100, 7, 2, "07"], [100, 8, 3, "08"], [120, 9, 4, "09"]],
                    [[120, 9, 4, "09"], [100, 8, 3, "08"]],
                    [[100, 8, 3, "08"]],
                    [true, true, [9, 8, 7], [7, 8, 9]]
                ]),
            ),
            (
                json!([
                    "messagelast",
                    "tx",
                    ["page", "lower", "upper", 1],
                    ["page", [120, 9, 4], [90, 7, 1], 0]
                ]),
                json!([[[90, 7, 1, "07"]], [[100, 8, 3, "08"]]]),
            ),
        ],
    );
}

#[test]
fn thread_draft_equality_changes_and_removal_after_cache_eviction() {
    run_case(
        "ML03",
        vec![
            (
                json!([
                    "messagelast",
                    "tx",
                    ["draft", 7, null],
                    ["draft", 7, "abcd"],
                    ["draft", 7, "abcd"],
                    ["draft", 8, "22"]
                ]),
                json!([[false, null], [true, "abcd"], [false, "abcd"], [true, "22"]]),
            ),
            (
                json!([
                    "messagelast",
                    "tx",
                    ["evict"],
                    ["draft", 7, "abcd"],
                    ["draft", 7, "ef"],
                    ["draft", 8, null]
                ]),
                json!([[false, "abcd"], [true, "ef"], [true, null]]),
            ),
            (
                json!([
                    "messagelast",
                    "tx",
                    ["evict"],
                    ["draft", 7, "ef"],
                    ["draft", 8, null]
                ]),
                json!([[false, "ef"], [false, null]]),
            ),
        ],
    );
}

#[test]
fn timestamp_attribute_rekeys_across_namespace_heads() {
    run_case(
        "ML04",
        vec![
            (
                json!(["messagelast","tx",["put",0,2,100,{"time":75,"incoming":true}],["put",1,3,200,{"time":65}],
             ["top"],["nearest",160],["timer"]]),
                json!([[1, 3, 200], [1, 3], [1, 3, 65]]),
            ),
            (
                json!(["messagelast","tx",["edit",1,7,210,{"time":80},3],["timer"],
            ["edit",0,6,250,{"time":90,"incoming":true},2],["timer"],["top"],["media",0,2],
            ["group",0,[],6],["group",0,[6],6]]),
                json!([[0, 2, 75], [1, 7, 80], [0, 6, 250], null, null, null]),
            ),
            (
                json!([
                    "messagelast",
                    "tx",
                    ["delete", 1, 7],
                    ["timer"],
                    ["delete", 0, 6],
                    ["timer"],
                    ["top"]
                ]),
                json!([[0, 6, 90], null, null]),
            ),
        ],
    );
}

#[test]
fn shared_media_revision_propagates_from_new_reference_and_embedded_edit() {
    run_case(
        "ML05",
        vec![
            (
                json!(["messagelast","tx",["put",0,1,10,{"media":[[21,1]]}],["put",0,2,20,{"media":[[21,2]]}],
             ["put",0,3,30,{}],["put",0,4,40,{"media":[[22,1]]}],["reset"]]),
                json!([]),
            ),
            (
                json!(["messagelast","tx",["media",0,1],["media",0,2],["edit",0,3,30,{"media":[[0,9],[21,3]]},3],
             ["media",0,3],["media",0,1],["media",0,2]]),
                json!([
                    [[21, 2]],
                    [[21, 2]],
                    [[null, 9], [21, 3]],
                    [[21, 3]],
                    [[21, 3]]
                ]),
            ),
            (
                json!([
                    "messagelast",
                    "tx",
                    ["update", [22, 2]],
                    ["media", 0, 4],
                    ["put", 1, 7, 70, {}],
                    ["edit", 1, 7, 80, {}, 7],
                    ["delete", 1, 7],
                    ["members"]
                ]),
                json!([[4], [[22, 2]], []]),
            ),
        ],
    );
}
