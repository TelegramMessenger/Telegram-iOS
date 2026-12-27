use super::*;

fn scenario(id: &str, history: &str, initial: &str, bound: &str, followup: &str, boundary: &str) {
    let directions = match history {
        "incoming" => [1, 1, 1, 1, 1, 1],
        "outgoing" => [0, 0, 0, 0, 0, 0],
        "alternating" => [1, 0, 1, 0, 1, 0],
        "clustered" => [0, 1, 1, 1, 0, 0],
        "reversed" => [0, 1, 0, 1, 0, 1],
        _ => unreachable!(),
    };
    let indices = [(100, 1), (110, 2), (110, 3), (120, 5), (130, 6), (140, 7)];
    let messages: Vec<_> = indices
        .iter()
        .zip(directions)
        .map(|(&(time, key), incoming)| [key, time, incoming])
        .collect();
    let start = if initial == "partial" {
        indices[1]
    } else {
        (0, 0)
    };
    let target = match bound {
        "first" => indices[0],
        "tie_start" => indices[1],
        "tie_end" => indices[2],
        "gap" => (115, 4),
        "last" => indices[5],
        "past" => (150, 8),
        _ => unreachable!(),
    };
    let matching = |from, through, direction| {
        indices
            .iter()
            .zip(directions)
            .filter_map(|(&index, flag)| {
                (from < index && index <= through && flag == direction).then_some(index.1)
            })
            .collect::<Vec<_>>()
    };
    let remaining = |cursor| {
        let top = indices[5];
        let missing = if initial == "stale" && cursor < top {
            3
        } else {
            0
        };
        matching(cursor, top, 1).len() as i32 + missing
    };
    let mut rows = Vec::new();
    let mut step = |op, reads| push(&mut rows, id, op, reads, json!([]));
    step(
        json!(["unread", ["peer", 51, false], ["messages", 51, messages]]),
        json!([]),
    );
    step(
        json!([
            "unread",
            ["indices", 51, start.1, start.0, remaining(start), false],
            ["ack", 51]
        ]),
        json!([]),
    );

    let mut incoming = start;
    let mut outgoing = (0, 0);
    let mut baseline = remaining(start);
    let mut actions = vec![json!("unread")];
    let mut reads = Vec::new();
    for (through, marked) in [
        (target, false),
        (
            if followup == "finish" {
                (160, 9)
            } else {
                target
            },
            followup == "remark",
        ),
    ] {
        actions.push(json!(["ack", 51]));
        actions.push(json!(["out", 51, through.1, through.0]));
        reads.push(json!(matching(outgoing, through, 0)));
        outgoing = outgoing.max(through);
        actions.push(json!(["read", 51, 0, through.1, through.0]));
        reads.push(json!(matching(incoming, through, 1)));
        let sync = (through > incoming || marked).then_some("push");
        incoming = incoming.max(through);
        if marked {
            actions.push(json!(["mark", 51, true]));
        }
        let count = remaining(incoming);
        actions.push(json!(["state", 51]));
        reads.push(json!([
            [[0, incoming.1, incoming.0, outgoing.1, outgoing.0, count, marked]],
            sync
        ]));
        actions.push(json!(["delta", 51]));
        reads.push(json!((count != baseline).then_some(count - baseline)));
        if boundary == "separate" {
            step(Value::Array(actions), Value::Array(reads));
            actions = vec![json!("unread")];
            reads = Vec::new();
            baseline = count;
        }
    }
    if boundary == "atomic" {
        step(Value::Array(actions), Value::Array(reads));
    }
    step(
        json!(["unread", ["ack", 51], ["state", 51], ["delta", 51]]),
        json!([
            [
                [[
                    0,
                    incoming.1,
                    incoming.0,
                    outgoing.1,
                    outgoing.0,
                    remaining(incoming),
                    followup == "remark"
                ]],
                null
            ],
            null
        ]),
    );
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/unread_matrix.rs"));
