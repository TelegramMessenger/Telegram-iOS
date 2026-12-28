use crate::common::batch;
use serde_json::{json, Value};

fn show(entries: Value) -> Value {
    json!({"op":"show","entries":entries})
}

fn entry(id: u32, geometry: [i32; 4]) -> Value {
    json!({"id":id,"geometry":geometry})
}

fn ranked(id: u32, rank: u32) -> Value {
    json!({"id":id,"geometry":[0,100,100,200],"rank":rank})
}

fn sleep(seconds: f64) -> Value {
    json!({"op":"sleep","seconds":seconds})
}

fn run(seconds: f64) -> Value {
    json!({"op":"run","seconds":seconds})
}

fn step(op: &str) -> Value {
    json!({ "op": op })
}

fn active(value: bool) -> Value {
    json!({"op":"active","value":value})
}

fn metric(message: u32, time: [u64; 2], active: &str, seen: Value, height: Value) -> Value {
    json!({"message":message,"time":time,"active":active,"height":height,"seen":seen,
        "rank":null,"role":null,"surface":null,"stamped":true})
}

fn check(surface: Value, steps: Vec<Value>, expected: Vec<Vec<Value>>) {
    super::require_linked_backend();
    let mut actual = batch(
        "linked-input_metrics",
        &[json!({"surface":surface,"steps":steps})],
    )
    .remove(0);
    for (observed, wanted) in actual["trace"]
        .as_array_mut()
        .unwrap()
        .iter_mut()
        .zip(&expected)
    {
        for (value, bounds) in observed.as_array_mut().unwrap().iter_mut().zip(wanted) {
            let time = value["time"].as_u64().unwrap();
            let engaged = value["active"].as_u64().unwrap();
            value["active"] = json!(if engaged == time {
                "full"
            } else if engaged == 0 {
                "none"
            } else {
                "partial"
            });
            if time >= bounds["time"][0].as_u64().unwrap()
                && time < bounds["time"][1].as_u64().unwrap()
            {
                value["time"] = bounds["time"].clone();
            }
        }
    }
    assert_eq!(actual, json!({"trace":expected,"distinctViews":true}));
}

#[test]
fn geometry_becomes_clipped_union_ratios_and_short_or_shapeless_views_are_not_reported() {
    let ranged = json!({"id":4,"geometry":[0,0,100,50],"ranges":[[60,90],[-50,30],[20,40],[500,600],[90,95]]});
    check(
        json!("feed"),
        vec![
            show(json!([
                entry(1, [0, 100, 200, 400]),
                entry(2, [0, 10, 0, 400]),
                entry(3, [80, 20, 100, 400]),
                ranged.clone(),
                entry(5, [0, 10, 100, 0])
            ])),
            sleep(0.35),
            show(json!([
                entry(1, [100, 200, 200, 400]),
                entry(2, [0, 10, 0, 400]),
                entry(3, [80, 20, 100, 400]),
                ranged,
                entry(5, [0, 10, 100, 0])
            ])),
            step("end"),
            show(json!([entry(6, [0, 10, 100, 100])])),
            step("end"),
            step("end"),
        ],
        vec![
            {
                let mut values = vec![
                    metric(1, [350, 5000], "full", json!(1), json!(0.5)),
                    metric(3, [350, 5000], "full", json!(0), json!(0.25)),
                    metric(4, [350, 5000], "full", json!(0.75), json!(2)),
                ];
                for value in &mut values {
                    value["surface"] = json!("feed");
                }
                values
            },
            vec![],
            vec![],
        ],
    );
}

#[test]
fn a_return_inside_the_grace_period_continues_one_view_and_expiry_sends_it() {
    let post = || show(json!([entry(1, [0, 50, 100, 100])]));
    check(
        json!(null),
        vec![
            post(),
            sleep(0.4),
            show(json!([])),
            sleep(0.25),
            post(),
            step("activity"),
            show(json!([])),
            run(0.7),
            post(),
            run(0.45),
            step("finalize"),
            post(),
            sleep(0.35),
            show(json!([])),
            step("end"),
            run(0.5),
        ],
        vec![
            vec![],
            vec![metric(1, [400, 640], "full", json!(0.5), json!(1))],
            vec![],
            vec![metric(1, [450, 3000], "full", json!(0.5), json!(1))],
            vec![metric(1, [350, 3000], "full", json!(0.5), json!(1))],
            vec![],
        ],
    );
}

#[test]
fn attribution_changes_split_views_and_inactivity_ends_them_until_the_screen_returns() {
    let attributed = |rank: u32, time: [u64; 2]| {
        let mut value = metric(1, time, "full", json!(1), json!(0.5));
        value["rank"] = json!(rank);
        value["role"] = json!("card");
        value
    };
    let both = || show(json!([ranked(1, 2), entry(2, [0, 25, 100, 100])]));
    check(
        json!("chat_list"),
        vec![
            show(json!([ranked(1, 1)])),
            sleep(0.35),
            show(json!([ranked(1, 2)])),
            step("activity"),
            sleep(0.35),
            active(false),
            both(),
            active(false),
            active(true),
            sleep(0.35),
            step("drop"),
        ],
        {
            let listed = |mut value: Value| {
                value["surface"] = json!("chat_list");
                value
            };
            vec![
                vec![listed(attributed(1, [350, 3000]))],
                vec![listed(attributed(2, [350, 3000]))],
                vec![],
                vec![],
                vec![
                    listed(attributed(2, [350, 3000])),
                    listed(metric(2, [350, 3000], "full", json!(0.25), json!(1))),
                ],
            ]
        },
    );
}

#[test]
fn active_time_stops_fifteen_seconds_after_the_last_input() {
    check(
        json!(null),
        vec![
            show(json!([entry(1, [0, 100, 100, 100])])),
            run(15.6),
            step("end"),
        ],
        vec![
            vec![],
            vec![metric(1, [15600, 25000], "partial", json!(1), json!(1))],
        ],
    );
}
