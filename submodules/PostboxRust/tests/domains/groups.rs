use super::*;

struct Groups(&'static str, Vec<Value>);

impl Groups {
    fn tx(&mut self, actions: Value, expected: Value) {
        let mut op = vec![json!("groups")];
        op.extend(actions.as_array().unwrap().iter().cloned());
        push(&mut self.1, self.0, Value::Array(op), expected, json!([]));
    }

    fn restart(&mut self) {
        push(
            &mut self.1,
            self.0,
            json!(["restart"]),
            json!([]),
            json!([]),
        );
    }
}

#[test]
fn forwarding_album_and_failure_have_distinct_boundaries() {
    let mut g = Groups("groups-boundaries", vec![]);
    let f = json!([81, 82, [82, 0, 10], 80, "署名", "notice", 1]);
    let other = json!([null, null, null, 81, null, null, 0]);
    g.tx(
        json!([
            ["peers",[80,81,82,83,84]],
            ["add",[
                {"id":[80,0,1],"time":90,"author":83,"flags":2,"forward":f,"album":10},
                {"id":[80,0,2],"time":91,"author":83,"flags":2,"forward":f,"album":10},
                {"id":[80,0,3],"time":91,"author":83,"flags":2,"forward":other,"album":11},
                {"id":[80,0,4],"time":91,"author":84,"flags":2,"forward":f,"album":11},
                {"id":[80,0,5],"time":91,"author":84,"flags":2},
                {"id":[80,0,6],"time":91,"author":84,"forward":f}
            ]],
            ["groups",[80,0,1]],["groups",[80,0,2]],["groups",[80,0,3]],
            ["groups",[80,0,4]],["groups",[80,0,5]],["groups",[80,0,6]],["groups",[80,0,7]]
        ]),
        json!([
            [],
            [[1, 2], [1], [1, 2, 3]],
            [[1, 2], [2, 3], [1, 2, 3]],
            [[3, 4], [2, 3], [1, 2, 3]],
            [[3, 4], [4], [4, 5]],
            [[5], null, [4, 5]],
            [[6], [6], null],
            [null, null, null]
        ]),
    );
    g.restart();
    g.tx(
        json!([
            ["get",[80,0,2]],["get",[80,0,3]],["sameForward",[80,0,1],[80,0,2]],
            ["sameForward",[80,0,2],[80,0,3]],["pending"],
            ["edit",[80,0,3],{"id":[80,0,3],"time":91,"author":83,"forward":f,"album":11}],
            ["groups",[80,0,2]],["get",[80,0,3]],["pending"]
        ]),
        json!([
            [[80, 0, 2], 91, "", 83, null, 10, 2, f],
            [[80, 0, 3], 91, "", 83, null, 11, 2, other],
            true,
            false,
            [[80, 0, 1], [80, 0, 2], [80, 0, 3], [80, 0, 4], [80, 0, 5]],
            [[1, 2], [2, 3], [1, 2]],
            [[80, 0, 3], 91, "", 83, null, 11, 0, f],
            [[80, 0, 1], [80, 0, 2], [80, 0, 4], [80, 0, 5]]
        ]),
    );
    check(g.1);
}

#[test]
fn each_forward_field_participates_in_equality() {
    let mut g = Groups("groups-forward-fields", vec![]);
    let f = json!([2, 3, [3, 1, 8], 100, "A", "psa", 1]);
    let mut actions = vec![
        json!(["peers", [1, 2, 3, 4]]),
        json!(["add",[
            {"id":[1,0,1],"time":100,"forward":f},
            {"id":[1,0,2],"time":100,"forward":f}
        ]]),
        json!(["sameForward", [1, 0, 1], [1, 0, 2]]),
    ];
    let mut reads = vec![json!([]), json!(true)];
    for (field, replacement) in [
        json!(4),
        json!(4),
        json!([3, 1, 9]),
        json!(101),
        json!("B"),
        json!("news"),
        json!(0),
        json!(null),
    ]
    .into_iter()
    .enumerate()
    {
        let mut updated = f.clone();
        updated[if field == 7 { 1 } else { field }] = replacement;
        actions.push(json!(["edit",[1,0,2],{"id":[1,0,2],"time":100,"forward":updated}]));
        actions.push(json!(["sameForward", [1, 0, 1], [1, 0, 2]]));
        actions.push(json!(["get", [1, 0, 2]]));
        reads.push(json!(false));
        reads.push(json!([[1, 0, 2], 100, "", null, null, null, 0, updated]));
    }
    g.tx(Value::Array(actions), Value::Array(reads));
    check(g.1);
}

#[test]
fn peer_scoped_unique_ids_follow_namespace_changes_and_deletes() {
    let mut g = Groups("groups-unique", vec![]);
    let uid = -8_123_456_789_i64;
    g.tx(
        json!([
            ["add",[{"id":[10,1,1],"time":100,"uid":uid,"flags":1}]],
            ["add",[{"id":[11,0,3],"time":101,"uid":uid}]],
            ["pending"],["unique",10,uid],["unique",11,uid],
            ["edit",[10,1,1],{"id":[10,0,12],"time":110,"uid":uid,"text":"confirmed"}],
            ["get",[10,1,1]],["get",[10,0,12]],["pending"],["unique",10,uid]
        ]),
        json!([
            [[uid, [10, 1, 1]]],
            [[uid, [11, 0, 3]]],
            [[10, 1, 1]],
            [10, 1, 1],
            [11, 0, 3],
            null,
            [[10, 0, 12], 110, "confirmed", null, uid, null, 0, null],
            [],
            [10, 0, 12]
        ]),
    );
    g.restart();
    g.tx(
        json!([
            ["unique",10,uid],["unique",11,uid],
            ["edit",[10,0,12],{"id":[10,0,13],"time":111,"uid":55,"flags":2}],
            ["unique",10,uid],["unique",10,55],["failed",10],
            ["edit",[10,0,13],{"id":[10,1,14],"time":112,"flags":2}],
            ["failed",10],["unique",10,55],
            ["delete",[[10,1,14],[11,0,3]]],["failed",10],["unique",11,uid],["pending"]
        ]),
        json!([
            [10, 0, 12],
            [11, 0, 3],
            null,
            [10, 0, 13],
            [[10, 0, 13]],
            [[10, 1, 14]],
            null,
            [],
            null,
            []
        ]),
    );
    check(g.1);
}

#[test]
fn related_messages_resolve_one_level_and_preserve_missing_targets() {
    let mut g = Groups("groups-related", vec![]);
    let refs = json!([[20, 0, 1], [21, 1, 4], [22, 0, 8], [20, 0, 1]]);
    let root = json!({"id":[20,0,2],"time":101,"text":"root","thread":23,"author":24,"refs":refs,"album":8});
    g.tx(
        json!([
            ["peers",[20,21,23,24]],["add",[root]],["refs",[20,0,2]],
            ["add",[
                {"id":[20,0,1],"time":90,"text":"local","refs":[[20,0,2]]},
                {"id":[21,1,4],"time":92,"text":"external"}
            ]],
            ["refs",[20,0,2]]
        ]),
        json!([
            [],
            [[20, 21, 23], refs, []],
            [],
            [
                [20, 21, 23],
                refs,
                [
                    [[20, 0, 1], "local", [[20, 0, 2]], 0],
                    [[21, 1, 4], "external", [], 0]
                ]
            ]
        ]),
    );
    g.restart();
    g.tx(
        json!([
            ["delete",[[20,0,1]]],
            ["edit",[21,1,4],{"id":[21,1,4],"time":102,"text":"changed"}],
            ["refs",[20,0,2]],
            ["copy",[20,0,2],42,9,[20,1,33],"copy",123,4087],
            ["get",[20,0,2]]
        ]),
        json!([
            [[20, 21, 23], refs, [[[21, 1, 4], "changed", [], 0]]],
            [
                42,
                9,
                [[20, 1, 33], 123, "copy", null, null, 8, 4087, null],
                0,
                0,
                0,
                false
            ],
            [[20, 0, 2], 101, "root", 24, null, 8, 0, null]
        ]),
    );
    check(g.1);
}

#[test]
fn pending_timestamp_offset_respects_lower_bound_exclusions_and_namespace() {
    let mut g = Groups("groups-offset", vec![]);
    let f = json!([null, null, null, 9, "sender", null, 1]);
    let mut messages = vec![];
    for (ns, id, flags) in [
        (1, 1, 1),
        (1, 2, 1),
        (1, 3, 1),
        (1, 4, 2),
        (1, 5, 0),
        (2, 6, 1),
    ] {
        messages.push(json!({"id":[30,ns,id],"time":id+10,"flags":flags,"forward":f}));
    }
    g.tx(
        json!([
            ["add", messages],
            ["offset", [30, 1, 1], [[30, 1, 2]], 99],
            ["pending"],
            ["get", [30, 1, 1]],
            ["get", [30, 1, 2]],
            ["get", [30, 1, 3]],
            ["get", [30, 1, 4]],
            ["get", [30, 1, 5]],
            ["get", [30, 2, 6]]
        ]),
        json!([
            [],
            [[30, 1, 1], [30, 1, 2], [30, 1, 3], [30, 1, 4], [30, 2, 6]],
            [[30, 1, 1], 11, "", null, null, null, 1, f],
            [[30, 1, 2], 12, "", null, null, null, 1, f],
            [[30, 1, 3], 99, "", null, null, null, 1, f],
            [[30, 1, 4], 14, "", null, null, null, 2, f],
            [[30, 1, 5], 15, "", null, null, null, 0, f],
            [[30, 2, 6], 16, "", null, null, null, 1, f]
        ]),
    );
    check(g.1);
}

#[test]
fn album_split_and_rejoin_follow_timestamp_order() {
    let mut g = Groups("groups-order", vec![]);
    g.tx(
        json!([
            ["add",[{"id":[50,0,8],"time":11,"album":13},{"id":[50,0,4],"time":13,"album":13},
                {"id":[50,0,1],"time":13,"album":13}]],
            ["groups",[50,0,1]],
            ["add",[{"id":[50,0,5],"time":12}]],
            ["groups",[50,0,8]],["groups",[50,0,1]],
            ["delete",[[50,0,5]]],["groups",[50,0,4]]
        ]),
        json!([
            [],
            [[8, 1, 4], null, null],
            [],
            [[8], null, null],
            [[1, 4], null, null],
            [[8, 1, 4], null, null]
        ]),
    );
    check(g.1);
}

#[test]
fn message_order_and_neighbors_cover_equal_timestamps_and_bounds() {
    let mut g = Groups("groups-index-bounds", vec![]);
    g.tx(
        json!([
            [
                "ordering",
                [
                    [9, 0, 2, 7],
                    [8, 0, 2, 7],
                    [8, 1, 1, 6],
                    [8, 0, 1, 7],
                    [9, 1, 2, 7]
                ]
            ],
            ["neighbors", [3, 1, 2], 8],
            ["neighbors", [0, 1, 0], 8],
            ["neighbors", [0, 0, 0], 8],
            ["neighbors", [0, 0, 0], 0],
            ["neighbors", [5, 0, 2147483647], 8]
        ]),
        json!([
            [
                [[8, 0, 1], [8, 0, 2], [9, 0, 2], [8, 1, 1], [9, 1, 2]],
                [
                    [8, 1, 1, 6],
                    [8, 0, 1, 7],
                    [8, 0, 2, 7],
                    [9, 0, 2, 7],
                    [9, 1, 2, 7]
                ]
            ],
            [[3, 1, 1, 8], [3, 1, 3, 8], [2, 1, 2, 8], [4, 1, 2, 8]],
            [
                [0, 0, 2147483646, 8],
                [0, 1, 1, 8],
                [0, 0, 2147483646, 8],
                [1, 1, 0, 8]
            ],
            [
                [0, 126, 2147483646, 7],
                [0, 0, 1, 8],
                [0, 126, 2147483646, 7],
                [1, 0, 0, 8]
            ],
            [[0, 0, 0, 0], [0, 0, 1, 0], [0, 0, 0, 0], [1, 0, 0, 0]],
            [
                [5, 0, 2147483646, 8],
                [5, 0, 2147483647, 8],
                [4, 0, 2147483647, 8],
                [6, 0, 2147483647, 8]
            ]
        ]),
    );
    check(g.1);
}
