mod common;
use serde_json::{json, Value};

#[test]
fn lost_membership_after_local_ack_can_leave_a_confirmed_counter_below_the_server() {
    let mut scripts = Vec::new();
    let mut expected = Vec::new();
    for id in [6, 12, 29] {
        for repair in ["page", "reset"] {
            let mut commands = vec![String::from("1;30;10,20")];
            let mut frames = Vec::new();
            let mut server = vec![10, 20];
            let mut members = Vec::<u64>::new();
            let mut flight = Vec::<u64>::new();
            let mut excused = Vec::<u64>::new();
            let mut reads = Vec::<u64>::new();
            let mut version = 1;
            macro_rules! step {
                ($command:expr, $accepted:expr, $confirmed:expr, $count:expr) => {{
                    commands.push($command.to_string());
                    frames.push(json!([
                        $accepted,
                        $confirmed,
                        $count,
                        members,
                        server,
                        excused,
                        reads,
                        null,
                        flight,
                        version,
                        [[1, 30]]
                    ]));
                }};
            }
            server.push(id);
            flight.push(id);
            step!(format!("member:{id}:1"), true, true, 2);
            server.pop();
            flight.push(id);
            step!(format!("seen:{id}:1"), true, true, 2);
            flight.pop();
            version += 1;
            step!("push:1", true, false, 2);
            excused.push(id);
            step!("page", true, true, 2);
            server.push(5);
            flight.push(5);
            step!("member:5:1", true, true, 2);
            flight.pop();
            members.push(5);
            version += 1;
            step!("push:1", true, false, 2);
            flight.pop();
            members.push(id);
            version += 1;
            step!("push:0", true, false, 3);
            step!("page", true, true, 3);
            server.push(id);
            step!(format!("member:{id}:0"), true, true, 3);
            reads.push(id);
            members.pop();
            version += 1;
            step!(format!("read:{id}"), true, true, 2);
            reads.clear();
            server.pop();
            version += 1;
            step!(format!("ack:{id}"), true, true, 2);
            server.push(id);
            step!(format!("member:{id}:0"), true, true, 2);
            step!(format!("ack:{id}"), false, true, 2);
            members.clear();
            excused.clear();
            version += 1;
            step!(repair, true, true, 4);
            scripts.push(commands.join(";"));
            expected.push(frames);
        }
    }
    let args: Vec<_> = scripts.iter().map(String::as_str).collect();
    for ((script, frames), output) in scripts
        .iter()
        .zip(expected)
        .zip(common::run("CounterWorld", &args))
    {
        let values: Vec<Value> = serde_json::from_str(&output).unwrap();
        assert_eq!(values.len(), frames.len(), "{script}");
        for (i, (actual, want)) in values.iter().zip(&frames).enumerate() {
            assert_eq!(actual, want, "{script} at event {i}");
        }
        assert_eq!(values[11][1], true);
        assert_eq!(values[11][2], 2);
        assert_eq!(values[11][4].as_array().unwrap().len(), 4);
        assert_eq!(values[13][2], values[13][4].as_array().unwrap().len());
    }
}
