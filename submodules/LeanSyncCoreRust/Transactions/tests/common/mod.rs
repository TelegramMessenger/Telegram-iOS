use serde_json::Value;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::{fs, io::Write};

pub struct Store(PathBuf);

impl Store {
    pub fn new() -> Self {
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../.build/stores");
        fs::create_dir_all(&root).unwrap();
        let path = root.join(format!(
            "{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).unwrap();
        Self(path)
    }

    pub fn run(&self, groups: Value) -> Value {
        let binary = std::env::var_os("TRANSACTION_PROBE")
            .map(PathBuf::from)
            .unwrap_or_else(|| {
                PathBuf::from(env!("CARGO_MANIFEST_DIR"))
                    .join("../.build/linked/debug/PostboxProbe")
            });
        let mode = if self.0.join("db").exists() {
            "reopen"
        } else {
            "create"
        };
        let mut child = Command::new(binary)
            .arg(&self.0)
            .arg(mode)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        child
            .stdin
            .take()
            .unwrap()
            .write_all(groups.to_string().as_bytes())
            .unwrap();
        let output = child.wait_with_output().unwrap();
        assert!(
            output.status.success(),
            "{mode} {:?} {groups}",
            output.status
        );
        let mut response: Value = serde_json::from_slice(&output.stdout).unwrap();
        assert_eq!(
            response.as_array().unwrap().len(),
            groups.as_array().unwrap().len()
        );
        if let Some(dir) = std::env::var_os("TRANSACTION_RECEIPTS") {
            let thread = std::thread::current();
            let test = thread.name().unwrap();
            let mut file = fs::OpenOptions::new()
                .append(true)
                .create(true)
                .open(PathBuf::from(dir).join(format!("{test}.jsonl")))
                .unwrap();
            writeln!(file,"{}",serde_json::json!({"mode": mode,"store": self.0.file_name().unwrap().to_str().unwrap(),"groups": groups,"observations": response})).unwrap();
        }
        for (ordinal, receipt) in response.as_array_mut().unwrap().iter_mut().enumerate() {
            let events = receipt.as_object_mut().unwrap().remove("events").unwrap();
            assert_eq!(
                events,
                serde_json::json!([
                    [ordinal, "begin"],
                    [ordinal, "end"],
                    [ordinal, "first"],
                    [ordinal, "second"],
                    [ordinal, "result"]
                ])
            );
        }
        response
    }
}

impl Drop for Store {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
    }
}
