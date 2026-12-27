use super::*;

fn extra(case: &str, calls: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in calls {
        push(&mut rows, case, op, reads, json!([]));
    }
    check(rows);
}

fn forwarded(n: i32, time: i32, group: Option<i64>, media: &[i32]) -> Value {
    json!([
        format!("m{n}"),
        time,
        5000 + n,
        31,
        group,
        1,
        2,
        ["b00b"],
        [101, 102, 88, 54, "é", "notice"],
        media
    ])
}

#[test]
fn regroup_rewrites_forwarded_album_preserving_fields_across_reopen() {
    let fields = json!({"forward":true,"group":7});
    extra(
        "TE01",
        vec![
            (
                json!(["tableextra", ["put", 1, fields], ["put", 2, fields]]),
                json!([]),
            ),
            (json!(["tableextra", ["regroup", [2, 1], 44]]), json!([])),
            (json!(["restart"]), json!([])),
            (
                json!(["tableextra", ["rich", 1], ["rich", 2]]),
                json!([
                    forwarded(1, 10, Some(44), &[]),
                    forwarded(2, 20, Some(44), &[])
                ]),
            ),
        ],
    );
}

#[test]
fn offset_pending_forward_restores_embedded_and_shared_media() {
    extra(
        "TE02",
        vec![
            (
                json!(["tableextra",["put",1,{"media":[90]}],["put",2,{"forward":true,"pending":true,"media":[91,90]}]]),
                json!([]),
            ),
            (json!(["tableextra", ["move", 1, 50]]), json!([])),
            (
                json!(["tableextra", ["rich", 2], ["read", 1]]),
                json!([forwarded(2, 50, None, &[91, 90]), [10, [90], []]]),
            ),
        ],
    );
}

#[test]
fn inclusive_range_deletion_reports_media_on_each_message() {
    extra(
        "TE03",
        vec![
            (
                json!(["tableextra",["put",1,{"media":[80]}],["put",2,{"media":[81,80]}],["put",4,{"media":[82]}],["put",5,{}]]),
                json!([]),
            ),
            (
                json!(["tableextra", ["delete", 2, 4], ["delete", 2, 4]]),
                json!([[81, 80, 82], []]),
            ),
            (
                json!([
                    "tableextra",
                    ["read", 1],
                    ["read", 2],
                    ["read", 4],
                    ["read", 5]
                ]),
                json!([[10, [80], []], null, null, [50, [], []]]),
            ),
        ],
    );
}

#[test]
fn linked_media_from_attributes_and_attachments_deduplicate_and_skip_missing_ids() {
    extra(
        "TE04",
        vec![
            (
                json!(["tableextra",["store",[11,12,13]],["put",1,{"attrs":[11,12,99],"media":[30],"refs":[12,13,98]}]]),
                json!([]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["tableextra", ["read", 1]]),
                json!([[10, [30], [11, 12, 13]]]),
            ),
        ],
    );
}
