use std::path::Path;
use std::process::Command;

pub fn run(name: &str, inputs: &[&str]) -> Vec<String> {
    assert!(!inputs.is_empty());
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let mut cmd = if let Some(executable) = std::env::var_os("SYNC_CORE_CANDIDATE") {
        let mut command = Command::new(executable);
        command.arg(name);
        command
    } else if let Some(directory) = std::env::var_os("SYNC_CORE_PROBE_BIN") {
        Command::new(Path::new(&directory).join(name))
    } else if name == "Host" {
        static BINARY: std::sync::OnceLock<std::path::PathBuf> = std::sync::OnceLock::new();
        Command::new(BINARY.get_or_init(|| {
            let directory = Path::new(env!("CARGO_TARGET_TMPDIR")).join("host");
            let status = Command::new("python3")
                .arg("-B")
                .arg(root.join("host.py"))
                .arg(&directory)
                .status()
                .expect("Build the production SyncCore host");
            assert!(status.success());
            directory.join("Host")
        }))
    } else {
        let mut command = Command::new("lean");
        command.current_dir(root.join("../TelegramCore/SyncCore"));
        if std::env::var_os("LEAN_PATH").is_none() {
            command.env(
                "LEAN_PATH",
                root.join(".build/reference/.lake/build/lib/lean"),
            );
        }
        command
            .arg("--run")
            .arg(root.join("Probes").join(format!("{name}.lean")));
        command
    };
    let output = cmd
        .args(inputs)
        .output()
        .expect("Run the selected SyncCore adapter");
    let stdout = String::from_utf8(output.stdout).expect("UTF-8 observations");
    assert!(
        output.status.success(),
        "{name}: {}\n{stdout}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
    let lines: Vec<_> = stdout.lines().map(str::to_owned).collect();
    assert_eq!(
        lines.len(),
        inputs.len(),
        "{name}: one line per input required: {stdout}"
    );
    lines
}
