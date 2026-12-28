use serde_json::Value;
use std::collections::HashMap;
use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::{Mutex, OnceLock};

pub fn invoke(suite: &str, input: Value) -> Value {
    batch(suite, &[input]).pop().unwrap()
}

fn swift_probe(suite: &str) -> PathBuf {
    static BINARIES: OnceLock<Mutex<HashMap<String, PathBuf>>> = OnceLock::new();
    let mut binaries = BINARIES.get_or_init(Default::default).lock().unwrap();
    binaries
        .entry(suite.to_owned())
        .or_insert_with(|| {
            let mut cmd = Command::new("python3");
            cmd.current_dir(env!("CARGO_MANIFEST_DIR"))
                .args(["-B", "run.py", "--prepare", suite]);
            if !cfg!(debug_assertions) {
                cmd.arg("--release");
            }
            let output = cmd
                .output()
                .expect("Python 3 required for the Swift reference");
            assert!(
                output.status.success(),
                "{suite}: {} {}",
                String::from_utf8_lossy(&output.stdout),
                String::from_utf8_lossy(&output.stderr)
            );
            PathBuf::from(String::from_utf8(output.stdout).unwrap().trim())
        })
        .clone()
}

pub fn batch(suite: &str, inputs: &[Value]) -> Vec<Value> {
    let mut command = if let Some(candidate) = std::env::var_os("TELEGRAM_CORE_CANDIDATE") {
        let mut cmd = Command::new(candidate);
        cmd.arg(suite);
        cmd
    } else if std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some() {
        let mut cmd = Command::new("python3");
        cmd.arg("-B")
            .arg(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("linked.py"))
            .arg(suite);
        cmd
    } else {
        let binary = swift_probe(suite);
        let mut cmd = Command::new(&binary);
        cmd.current_dir(binary.parent().unwrap()).env(
            "LLVM_PROFILE_FILE",
            binary.with_extension("rust-%p.profraw"),
        );
        cmd
    };
    let mut child = command
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("start behavior adapter");
    let mut stdin = child.stdin.take().unwrap();
    let output = std::thread::scope(|scope| {
        let writer = scope.spawn(move || {
            for input in inputs {
                writeln!(stdin, "{input}")?;
            }
            std::io::Result::Ok(())
        });
        let output = child.wait_with_output().unwrap();
        assert!(
            output.status.success(),
            "{suite}: {} {}",
            output.status,
            String::from_utf8_lossy(&output.stderr)
        );
        writer.join().unwrap().unwrap();
        output
    });
    let stdout = String::from_utf8(output.stdout).unwrap();
    let results: Vec<Value> = stdout
        .lines()
        .map(|line| serde_json::from_str(line).expect("one JSON result per line"))
        .collect();
    assert_eq!(results.len(), inputs.len(), "{suite} response count");
    if let Some(root) = std::env::var_os("TELEGRAM_CORE_OBSERVATIONS") {
        let thread = std::thread::current();
        let name = thread.name().expect("named contract");
        let target = module_path!().split("::").next().unwrap();
        let directory = PathBuf::from(root).join(target);
        std::fs::create_dir_all(&directory).unwrap();
        let mut file = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(directory.join(name.replace("::", ".")))
            .unwrap();
        serde_json::to_writer(&mut file, &(suite, inputs, &results)).unwrap();
        writeln!(file).unwrap();
    }
    results
}
