use super::*;
use std::io::{BufRead, BufReader, Write};
use std::process::Stdio;
use std::sync::mpsc;

fn exercise(id: &str, delete_first: bool) {
    let mut rows = vec![];
    let mut tx = |actions: Value, reads| {
        let mut op = vec![json!("references"), json!("tx")];
        op.extend(actions.as_array().unwrap().iter().cloned());
        push(&mut rows, id, Value::Array(op), reads, json!([]));
    };
    tx(json!([["add", 10, "warm", []]]), json!([]));
    tx(
        json!([["get", 10], ["media", 77]]),
        json!([[10, "warm", []], null]),
    );
    tx(
        json!([["add", 20, "foreign", [[77, "original"]]]]),
        json!([]),
    );
    if !delete_first {
        tx(
            json!([["get", 20], ["media", 77], ["media", 78]]),
            json!([[20, "foreign", [[77, "original"]]], [77, "original"], null]),
        );
    }
    let deletion = if delete_first { 3 } else { 4 };
    tx(json!([["delete", 20]]), json!([[[77, "original"]]]));
    tx(
        json!([["get", 20], ["media", 77], ["missing", [77, 78]]]),
        json!([null, null, [77, 78]]),
    );
    tx(
        json!([
            ["add", 21, "neighbor", [[78, "local"]]],
            ["add", 22, "reuse", [[77, "new"]]]
        ]),
        json!([]),
    );
    let lookup = json!([
        ["media", 77],
        ["media", 78],
        ["get", 20],
        ["get", 22],
        ["get", 10]
    ]);
    let result = json!([
        [77, "new"],
        [78, "local"],
        null,
        [22, "reuse", [[77, "new"]]],
        [10, "warm", []]
    ]);
    tx(lookup.clone(), result.clone());
    push(&mut rows, id, json!(["restart"]), json!([]), json!([]));
    let mut op = vec![json!("references"), json!("tx")];
    op.extend(lookup.as_array().unwrap().iter().cloned());
    push(&mut rows, id, Value::Array(op), result, json!([]));
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut cmd = Command::new(&exe);
        let profiles = env::var_os("POSTBOX_PROFILES").map(std::path::PathBuf::from);
        if let Some(folder) = &profiles {
            cmd.env("LLVM_PROFILE_FILE", folder.join("%p-%m.profraw"));
        }
        let mut reader = cmd
            .arg(root.path().join("db"))
            .arg("create")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let mut requests = reader.stdin.take().unwrap();
        let output = reader.stdout.take().unwrap();
        let (send, receive) = mpsc::channel();
        let drain = std::thread::spawn(move || {
            for line in BufReader::new(output).lines() {
                send.send(line.unwrap()).unwrap();
            }
        });
        let mut observed = vec![];
        let last = rows.len() - 1;
        for (i, row) in rows[..last].iter().enumerate() {
            if i == 2 {
                observed.extend(run_batch(&exe, root.path(), std::slice::from_ref(row)));
            } else {
                let mut request = row.clone();
                request.as_object_mut().unwrap().remove("expect").unwrap();
                writeln!(requests, "{request}").unwrap();
                let line = receive
                    .recv_timeout(Duration::from_secs(35))
                    .unwrap_or_else(|e| {
                        let _ = reader.kill();
                        let _ = reader.wait();
                        panic!("{id} step {}: {e}", i + 1);
                    });
                observed.push(serde_json::from_str(&line).unwrap());
            }
        }
        drop(requests);
        let status = reader
            .wait_timeout(Duration::from_secs(35))
            .unwrap()
            .unwrap_or_else(|| {
                let _ = reader.kill();
                let _ = reader.wait();
                panic!("{id} reader did not stop");
            });
        assert!(status.success());
        drain.join().unwrap();
        assert!(receive.try_recv().is_err());
        if let Some(folder) = profiles {
            fs::write(
                folder.join(format!("{}.completed", reader.id())),
                format!("{}:1", rows[0]["case"]),
            )
            .unwrap();
        }
        observed.extend(run_batch(&exe, root.path(), &rows[last..]));
        compare(&want, &observed).unwrap();
        let mut faults = vec![
            (deletion, 0, json!([])),
            (deletion + 1, 1, json!([77, "original"])),
            (deletion + 3, 0, Value::Null),
            (last, 0, json!([77, "original"])),
        ];
        if !delete_first {
            faults.push((3, 1, Value::Null));
        }
        for (step, field, value) in faults {
            let mut faulty = observed.clone();
            faulty[step]["reads"][field] = value;
            assert!(compare(&want, &faulty)
                .unwrap_err()
                .starts_with(&format!("\"{id}\"/{} ", step + 1)));
        }
    }
}

#[test]
fn warm_reader_finds_first_foreign_media_by_id() {
    exercise("D04-MEDIA-LOOKUP", false);
}

#[test]
fn warm_reader_deletes_first_foreign_media_before_lookup_and_reuses_id() {
    exercise("D04-MEDIA-DELETE", true);
}
