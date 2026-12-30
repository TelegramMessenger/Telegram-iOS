use std::collections::HashSet;
use std::fs;
use std::path::Path;
use std::sync::mpsc::{channel, Receiver};
use std::sync::{Mutex, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use postbox_core::media_access::{MediaAccess, MediaPermit};
use postbox_core::purge_journal::PurgeJournal;
use postbox_core::temporary_files::TemporaryFiles;
use postbox_sqlite::process::start_time;
use serde_json::{json, Value};

use crate::media_contents::raw;
use crate::system::OtherProcess;
use crate::{bytes, list, text, unsupported};

const ID: &str = "resource";
const PATIENCE: Duration = Duration::from_secs(5);

fn arrives(event: &Receiver<()>, time: Duration) -> bool {
    event.recv_timeout(time).is_ok()
}

fn blocked(operation: impl FnOnce(&dyn Fn()) + Send, waiter: impl FnOnce() + Send) -> Value {
    let (entered, has_entered) = channel();
    let (release, is_released) = channel();
    let (finish, has_finished) = channel();
    thread::scope(|scope| {
        scope.spawn(move || {
            operation(&|| {
                entered.send(()).expect("observer");
                arrives(&is_released, PATIENCE);
            });
        });
        if !arrives(&has_entered, PATIENCE) {
            return json!([null, null]);
        }
        scope.spawn(move || {
            waiter();
            finish.send(()).expect("observer");
        });
        let is_early = arrives(&has_finished, Duration::from_millis(40));
        release.send(()).expect("operation");
        json!([is_early, (!is_early).then(|| arrives(&has_finished, PATIENCE))])
    })
}

pub fn access(_: &str) -> Vec<Value> {
    let access = MediaAccess::default();
    let track = [access.track(ID), access.track(ID)];
    let permit = access.permit(ID).expect("permit");
    let is_valid = access.is_valid(&permit);
    let generations = Mutex::default();
    let writer = blocked(
        |hold| _ = access.write(&permit, &["partial", "complete"], hold),
        || {
            let suspended = access.invalidate([ID]);
            access.wait_for_writers(&suspended);
            *generations.lock().expect("generations") = suspended;
        },
    );
    let after = access.is_valid(&permit);
    let generation = generations.into_inner().expect("generations")[ID];
    let paths = Mutex::new(Vec::new());
    let remove = |recorded: HashSet<String>| {
        let mut recorded: Vec<_> = recorded.into_iter().collect();
        recorded.sort();
        *paths.lock().expect("paths") = recorded;
    };
    let purge = blocked(
        |hold| {
            access.purge(ID, generation, |recorded| {
                remove(recorded);
                hold();
            });
        },
        || access.resume(ID),
    );
    let permit = access.permit(ID).expect("permit");
    vec![
        json!(track),
        json!(is_valid),
        writer,
        json!(after),
        purge,
        json!(paths.into_inner().unwrap_or_else(PoisonError::into_inner)),
        json!(access.is_valid(&permit)),
        json!(MediaAccess::default().write(&permit, &[], || ()).is_some()),
    ]
}

fn waits_for_a_write(_: &str) -> Vec<Value> {
    let access = MediaAccess::default();
    let permit = access.permit("private").expect("permit");
    let waited = blocked(|hold| _ = access.write(&permit, &[], hold), || access.suspend(["private"]));
    let runs = |permit: &MediaPermit| access.write(permit, &[], || ()).is_some();
    let before_resume = runs(&permit);
    access.resume("private");
    let after_resume = runs(&permit);
    let fresh = access.permit("private").is_some_and(|permit| runs(&permit));
    let stale_runs = usize::from(before_resume) + usize::from(after_resume);
    let (is_early, is_done) = (waited[0] == true, waited[1] == true);
    vec![
        json!(!is_early),
        json!(is_done),
        json!(is_done),
        json!(before_resume),
        json!(after_resume),
        json!(fresh),
        json!(stale_runs),
    ]
}

fn ignores_other_writes(_: &str) -> Vec<Value> {
    let access = MediaAccess::default();
    let slow = access.permit("slow").expect("permit");
    let performed = Mutex::new(None);
    let waited = blocked(
        |hold| _ = access.write(&slow, &[], hold),
        || {
            let permit = access.permit("other").expect("permit");
            *performed.lock().expect("result") = Some(access.write(&permit, &[], || ()).is_some());
            access.suspend(["third"]);
            access.resume("third");
        },
    );
    vec![outcome(waited[0] == true), json!(performed.into_inner().expect("result"))]
}

fn outcome(is_success: bool) -> Value {
    json!(if is_success { "success" } else { "timedOut" })
}

fn suspends_inside_its_own_write(_: &str) -> Vec<Value> {
    let access = MediaAccess::default();
    let permit = access.permit("private").expect("permit");
    let suspend = || access.write(&permit, &[], || access.suspend(["private"]));
    let finished = access.write(&permit, &[], suspend).flatten().is_some();
    vec![outcome(finished), json!(access.permit("private").map(|_| "lease"))]
}

fn ignores_later_writes(_: &str) -> Vec<Value> {
    let access = MediaAccess::default();
    let generations = access.invalidate(["private"]);
    access.resume("private");
    let events = Mutex::new(Vec::new());
    let log = |event: &'static str| events.lock().expect("events").push(event);
    let permit = access.permit("private").expect("permit");
    let (entered, has_entered) = channel();
    let (release, is_released) = channel::<()>();
    let has_waited = thread::scope(|scope| {
        scope.spawn(|| {
            let is_released = is_released;
            access.write(&permit, &[], || {
                log("writer");
                entered.send(()).expect("observer");
                arrives(&is_released, PATIENCE);
            });
            log("released");
        });
        assert!(arrives(&has_entered, PATIENCE), "writer");
        let (finish, has_finished) = channel();
        scope.spawn(|| {
            let finish = finish;
            access.wait_for_writers(&generations);
            log("wait returned");
            finish.send(()).expect("observer");
        });
        let has_waited = arrives(&has_finished, Duration::from_secs(1));
        log("release");
        release.send(()).expect("writer");
        has_waited
    });
    vec![json!(has_waited), json!(events.into_inner().expect("events"))]
}

pub fn checks(name: &str) -> Option<fn(&str) -> Vec<Value>> {
    match name {
        "susp_waits_active_write" => Some(waits_for_a_write),
        "susp_unrelated_no_wait_slow" => Some(ignores_other_writes),
        "susp_inside_own_write_no_deadlock" => Some(suspends_inside_its_own_write),
        "susp_purge_no_wait_post_resume" => Some(ignores_later_writes),
        _ => None,
    }
}

pub fn journal(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/journal");
    let path = format!("{root}/pending");
    fs::create_dir_all(&root).expect("folder");
    let journal = PurgeJournal::new(root.clone());
    let mut owner = None;
    let mut output = Vec::new();
    for action in &op[2..] {
        let names = || list(&action[1]).iter().map(text).collect::<Vec<_>>();
        match text(&action[0]) {
            "fixture" => fs::write(&path, bytes(&action[1])).expect("journal"),
            "add" => owner.get_or_insert_with(|| PurgeJournal::new(root.clone())).add(names()),
            "close" => owner = None,
            "abandoned" => output.push(json!(journal.abandoned())),
            "remove" => {
                let includes_abandoned = action[2].as_bool().expect("abandoned");
                journal.remove(includes_abandoned, |name| names().contains(&name));
            }
            "exists" => output.push(json!(Path::new(&path).exists())),
            name => unsupported(name),
        }
    }
    output
}

pub fn leftovers(root: &str) -> Vec<Value> {
    let folder = format!("{root}/journal");
    let path = format!("{folder}/pending");
    let journal = PurgeJournal::new(folder.clone());
    journal.add([]);
    let is_created = Path::new(&folder).exists();
    let process = OtherProcess::start();
    let line = json!(["parent-resource", process.id(), start_time(process.id()), "parent-fixture"]);
    fs::create_dir_all(&folder).expect("folder");
    fs::write(&path, line.to_string()).expect("journal");
    let abandoned = journal.abandoned();
    let prior = format!("{root}/temp/audit/temp-1");
    fs::create_dir_all(&prior).expect("folder");
    let files = TemporaryFiles::new(root, "audit", 2);
    let current = files.folder().path().to_owned();
    let deadline = Instant::now() + Duration::from_secs(1);
    while Path::new(&prior).exists() && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(5));
    }
    let exists = [&path, &prior, &current].map(|path| Path::new(path).exists());
    vec![json!(is_created), json!(abandoned), json!(exists[0]), json!(exists[1]), json!(exists[2])]
}

pub fn temporary(root: &str, op: &[Value]) -> Vec<Value> {
    let files = TemporaryFiles::new(root, "tests", 1);
    let folder = files.folder();
    let source = format!("{}/source", folder.path());
    fs::write(&source, [0, 1, 255]).expect("file");
    let relative = |path: &str| path.strip_prefix(root).map(|path| path.trim_start_matches('/').to_owned());
    let base = Path::new(folder.path()).parent().and_then(Path::to_str).and_then(relative);
    let observe = |name: &Value| {
        let name = text(name);
        let (file, extra) = (files.file(name), files.file(name));
        let (link, other) = (files.link(&source, name), files.link(&source, name));
        let paths = [file.path(), extra.path(), link.path(), other.path()].map(relative);
        drop(link);
        json!([relative(file.path()), base, paths, raw(other.path())])
    };
    op[2..].iter().map(observe).collect()
}
