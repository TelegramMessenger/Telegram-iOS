use serde_json::{json, Value};

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_timeline", &[input])
        .into_iter()
        .next()
        .expect("no output")
}

#[test]
fn a_record_logs_each_first_milestone_and_every_change_with_milliseconds_since_start() {
    let actual = run(json!({
        "label": "7",
        "start": 1000.0,
        "steps": [
            ["answered", 1000.1],
            ["mark", 1000.0104, "postboxOpened"],
            ["mark", 1002.0, "postboxOpened"],
            ["queued", 1000.25],
            ["answered", 1000.5],
            ["answered", 1000.75],
            ["state", 1001.0, "connecting"],
            ["state", 1001.5, "connecting"],
            ["state", 1001.75, "online"],
            ["updating", 1002.0, true],
            ["updating", 1002.25, true],
            ["updating", 1002.5, false],
            ["chain", 1003.0, "sessionReset"],
            ["kept"]
        ]
    }));
    assert_eq!(
        actual["results"],
        json!([
            null,
            "7 postboxOpened +10 p=1000000",
            null,
            "7 poll 1 queued +250 p=1000000",
            "7 poll 1 answered +500 p=1000000",
            null,
            "7 state connecting +1000 p=1000000",
            null,
            "7 state online +1750 p=1000000",
            "7 chatListUpdating on +2000 p=1000000",
            null,
            "7 chatListUpdating off +2500 p=1000000",
            "7 chainStart sessionReset +3000 p=1000000",
            [
                [[1000.25, 1000.5]],
                ["connecting", "online"],
                [true, false],
                ["sessionReset"],
                1000000
            ]
        ])
    );
}

#[test]
fn the_summary_counts_requests_and_polls_made_before_the_title_cleared() {
    let actual = run(json!({
        "label": "acc",
        "start": 2000.0,
        "steps": [
            ["summary"],
            ["request", 0, "ignored"],
            ["count"],
            ["request", 0, "b.two"],
            ["request", 0, "a.one"],
            ["request", 0, "c.three"],
            ["request", 0, "c.three"],
            ["path", 0, "old"],
            ["queued", 2000.001],
            ["queued", 2000.002],
            ["mark", 2000.9996, "idle"],
            ["mark", 2000.3, "connected"],
            ["mark", 2000.4, "titleCleared"],
            ["request", 0, "d.after"],
            ["queued", 2000.5],
            ["summary"]
        ]
    }));
    assert_eq!(
        actual["results"],
        json!([
    "acc summary path=- polls=0 requestsBeforeTitle=- methods= marks= p=2000000",
    "acc poll 1 queued +1 p=2000000",
    "acc poll 2 queued +2 p=2000000",
    "acc idle +1000 p=2000000",
    "acc connected +300 p=2000000",
    "acc titleCleared +400 p=2000000",
    "acc poll 3 queued +500 p=2000000",
    "acc summary path=old polls=2 requestsBeforeTitle=4 methods=c.three:2,a.one:1,b.two:1 marks=connected:+300,titleCleared:+400,idle:+1000 p=2000000"
])
    );
}

#[test]
fn a_record_keeps_the_latest_thirty_two_entries_and_numbers_every_poll() {
    let mut steps = Vec::new();
    for i in 0..34 {
        steps.push(json!(["queued", 3000 + i]));
        steps.push(json!(["updating", 3000 + i, i % 2 == 0]));
    }
    steps.push(json!(["kept"]));
    let actual = run(json!({"label": "k", "start": 3000.0, "steps": steps}));
    let results = actual["results"].as_array().expect("results");
    assert_eq!(results[66], json!("k poll 34 queued +33000 p=3000000"));
    let kept = &results[68];
    let polls: Vec<Value> = (2..34).map(|i| json!([3000 + i, null])).collect();
    let updating: Vec<bool> = (2..34).map(|i| i % 2 == 0).collect();
    assert_eq!(*kept, json!([polls, [], updating, [], 3000000]));
}

#[test]
fn an_account_timeline_is_shared_per_process_and_marks_app_steps() {
    let actual = run(json!({"account": 880000123}));
    let shape =
        |head: &str, marks: Value, polls: Value, states: Value, updating: Value, chains: Value| {
            json!({
                "label": "880000123",
                "head": format!("880000123 summary {head}"),
                "marks": marks,
                "polls": polls,
                "states": states,
                "updating": updating,
                "chains": chains
            })
        };
    let fresh = "path=- polls=0 requestsBeforeTitle=- methods=";
    let counted = "path=core polls=1 requestsBeforeTitle=1 methods=updates.getDifference:1";
    let empty = || json!([]);
    assert_eq!(
        actual,
        json!({
            "marked": [
                shape(fresh, json!(["primaryReady"]), empty(), empty(), empty(), empty()),
                shape(fresh, json!(["accountsPublished", "primaryReady"]), empty(), empty(), empty(), empty())
            ],
            "same": [true, false],
            "applies": [true, false],
            "before": shape(
                counted,
                json!(["accountsPublished", "idle", "primaryReady"]),
                json!([true]),
                json!(["connecting"]),
                json!([true]),
                json!(["launch"])
            ),
            "after": shape(
                counted,
                json!(["accountsPublished", "idle", "primaryReady", "titleCleared"]),
                json!([true, false]),
                json!(["connecting", "online"]),
                json!([true]),
                json!(["launch"])
            ),
            "processStarted": true,
            "label": true
        })
    );
}
