use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::OnceLock;

const EMPTY: &str = "0 0 -1 -1";
const STATE: &str = "0 1 -1 -1";
const INITIAL: &str = "initial 2000";
const INDEX: &str = "index 5 7";

fn assert_success(output: &Output, context: &str) {
    assert!(
        output.status.success(),
        "{context}: {}\n{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}

fn executable() -> Command {
    if let Some(candidate) = std::env::var_os("SYNC_CORE_CANDIDATE") {
        let mut command = Command::new(candidate);
        command.arg("Arc");
        return command;
    }
    if let Some(directory) = std::env::var_os("SYNC_CORE_PROBE_BIN") {
        let binary = Path::new(&directory).join("Arc");
        if binary.is_file() {
            return Command::new(binary);
        }
    }
    static BINARY: OnceLock<PathBuf> = OnceLock::new();
    Command::new(BINARY.get_or_init(|| {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let directory = Path::new(env!("CARGO_TARGET_TMPDIR")).join("arc");
        let output = Command::new("python3")
            .arg("-B")
            .arg(root.join("arc.py"))
            .arg(&directory)
            .output()
            .expect("Run the production Swift ARC probe compiler");
        assert_success(&output, "Compile the production Swift ARC probe");
        directory.join("Arc")
    }))
}

#[derive(Default)]
struct Trace {
    steps: Vec<(String, String, Option<u64>)>,
}

impl Trace {
    fn step(&mut self, action: impl Into<String>, source_state_effects_index: impl Into<String>) {
        self.steps
            .push((action.into(), source_state_effects_index.into(), None));
    }

    fn release(&mut self, action: &str, observation: &str, source: u64) {
        self.steps
            .push((action.to_owned(), observation.to_owned(), Some(source)));
    }

    fn check(self) {
        let output = executable()
            .args(self.steps.iter().map(|(action, _, _)| action))
            .output()
            .expect("Run the production Swift ARC probe");
        assert_success(&output, "Run the production Swift ARC probe");
        let stdout = String::from_utf8(output.stdout).expect("UTF-8 ARC observations");
        let lines: Vec<_> = stdout.lines().collect();
        assert_eq!(lines.len(), self.steps.len(), "{stdout}");
        let creator = lines[0].split_once(' ').unwrap().0;
        for (index, ((action, fields, released), line)) in self.steps.iter().zip(lines).enumerate()
        {
            let (thread, observation) = line.split_once(' ').expect("ARC observation fields");
            assert!(thread.parse::<u64>().unwrap() > 0);
            assert_eq!(
                thread != creator,
                action.starts_with("worker:"),
                "step {index} ({action}): {line}"
            );
            let expected = match released {
                Some(id) => format!("{fields} {id}:{thread}"),
                None => fields.clone(),
            };
            assert_eq!(observation, expected, "step {index} ({action}): {line}");
        }
    }
}

#[test]
fn pushed_reset_keeps_source_until_state_teardown_in_both_startup_orders() {
    for index_first in [false, true] {
        let mut trace = Trace::default();
        if index_first {
            trace.step(INDEX, "0 0 -1 1");
            trace.step(INITIAL, STATE);
        } else {
            trace.step(INITIAL, STATE);
            trace.step(INDEX, "0 1 -1 1");
        }

        for id in [1, 13, 42] {
            if id != 1 {
                trace.step(INITIAL, STATE);
            }
            let live = format!("{id} 1 -1 -1");
            let effect = format!("{id} 1 1 -1");
            trace.step(format!("source {id}"), &live);
            trace.step("pushed 1", &live);
            trace.step("drop-source", &live);
            trace.step("step", &effect);
            trace.step("drop-input", &effect);
            trace.step("drop-effects", &live);
            trace.release("drop-state", EMPTY, id);
            trace.step("observe", EMPTY);
        }
        trace.check();
    }
}

#[test]
fn lean_state_created_on_creator_deinitializes_swift_source_on_worker() {
    let mut trace = Trace::default();
    trace.step(INITIAL, STATE);
    trace.step("launch", "0 1 1 -1");
    trace.step("drop-effects", STATE);
    trace.step("source 51", "51 1 -1 -1");
    trace.step("pushed 1", "51 1 -1 -1");
    trace.step("step", "51 1 0 -1");
    trace.step("drop-source", "51 1 0 -1");
    trace.step("drop-input", "51 1 0 -1");
    trace.step("drop-effects", "51 1 -1 -1");
    trace.release("worker:drop-state", EMPTY, 51);
    trace.step("observe", EMPTY);
    trace.check();
}

#[test]
fn worker_restart_deinitializes_the_queued_source_while_the_state_survives() {
    let mut trace = Trace::default();
    trace.step(INITIAL, STATE);
    trace.step("launch", "0 1 1 -1");
    trace.step("drop-effects", STATE);
    trace.step("source 52", "52 1 -1 -1");
    trace.step("pushed 1", "52 1 -1 -1");
    trace.step("step", "52 1 0 -1");
    trace.step("drop-source", "52 1 0 -1");
    trace.step("drop-input", "52 1 0 -1");
    trace.step("drop-effects", "52 1 -1 -1");
    trace.release("worker:launch", "0 1 0 -1", 52);
    trace.step("drop-effects", STATE);
    trace.step("drop-state", EMPTY);
    trace.step("observe", EMPTY);
    trace.check();
}

#[test]
fn creator_reference_outlives_worker_step_and_state_teardown() {
    let mut trace = Trace::default();
    trace.step(INDEX, "0 0 -1 1");
    trace.step(INITIAL, STATE);
    trace.step("source 97", "97 1 -1 -1");
    trace.step("pushed 1", "97 1 -1 -1");
    trace.step("worker:step", "97 1 1 -1");
    trace.step("drop-input", "97 1 1 -1");
    trace.step("drop-effects", "97 1 -1 -1");
    trace.step("worker:drop-state", "97 0 -1 -1");
    trace.release("drop-source", EMPTY, 97);
    trace.step("observe", EMPTY);
    trace.check();
}

#[test]
fn swift_input_reference_outlives_worker_state_teardown() {
    let mut trace = Trace::default();
    trace.step(INITIAL, STATE);
    trace.step("source 99", "99 1 -1 -1");
    trace.step("pushed 1", "99 1 -1 -1");
    trace.step("step", "99 1 1 -1");
    trace.step("drop-source", "99 1 1 -1");
    trace.step("drop-effects", "99 1 -1 -1");
    trace.step("worker:drop-state", "99 0 -1 -1");
    trace.release("drop-input", EMPTY, 99);
    trace.step("observe", EMPTY);
    trace.check();
}
