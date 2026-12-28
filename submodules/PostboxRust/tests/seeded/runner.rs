use serde_json::{json, Value};
use std::{
    fs,
    io::{BufRead, BufReader, Write},
    path::Path,
    process::Command,
    time::Duration,
};
use wait_timeout::ChildExt;

pub fn mismatch(expected: &[Value], actual: &[Value]) -> Option<usize> {
    expected
        .iter()
        .zip(actual)
        .position(|(a, b)| a != b)
        .or_else(|| (actual.len() != expected.len()).then_some(expected.len().min(actual.len())))
}

pub fn execute(
    probe: &Path,
    name: &str,
    steps: &[(Value, Value)],
) -> Result<Vec<Value>, (usize, String)> {
    let store = tempfile::tempdir_in(Path::new(env!("CARGO_MANIFEST_DIR")).join(".build")).unwrap();
    let db = store.path().join("db");
    fs::create_dir(&db).unwrap();
    let mut all = Vec::new();
    let mut start = 0;
    for batch in steps.split_inclusive(|(op, _)| op[0] == "restart") {
        let mut requests = Vec::new();
        let mut expected = Vec::new();
        for (index, (op, reads)) in batch.iter().enumerate() {
            let step = start + index + 1;
            writeln!(
                requests,
                "{}",
                json!({"version":1,"case":name,"step":step,"op":op})
            )
            .unwrap();
            expected.push(json!({"version":1,"case":name,"step":step,"status":"ok","reads":reads,"events":[]}));
        }
        let input = store.path().join("input");
        let output = store.path().join("output");
        let errors = store.path().join("errors");
        fs::write(&input, requests).unwrap();
        let mut child = Command::new(probe)
            .arg(&db)
            .arg(if start == 0 { "create" } else { "reopen" })
            .env("LLVM_PROFILE_FILE", "/dev/null")
            .stdin(fs::File::open(input).unwrap())
            .stdout(fs::File::create(&output).unwrap())
            .stderr(fs::File::create(&errors).unwrap())
            .spawn()
            .unwrap();
        let status = child.wait_timeout(Duration::from_secs(35)).unwrap();
        if status.is_none() {
            let _ = child.kill();
            let _ = child.wait();
        }
        let mut actual = vec![];
        for line in BufReader::new(fs::File::open(output).unwrap()).lines() {
            let value = serde_json::from_str(&line.unwrap())
                .map_err(|e| (start + actual.len(), e.to_string()))?;
            actual.push(value);
        }
        if !status.is_some_and(|s| s.success()) {
            return Err((
                start + actual.len(),
                format!(
                    "process {status:?}: {}",
                    fs::read_to_string(errors).unwrap()
                ),
            ));
        }
        if let Some(index) = mismatch(&expected, &actual) {
            return Err((
                start + index,
                format!(
                    "expected {:?}, observed {:?}",
                    expected.get(index),
                    actual.get(index)
                ),
            ));
        }
        all.extend(actual);
        start += batch.len();
    }
    Ok(all)
}
