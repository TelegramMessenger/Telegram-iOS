use std::collections::BTreeSet;
use std::fs;
use std::process::{id, Command};
use std::sync::mpsc::channel;

use postbox_core::media_box::Lifetime;
use postbox_core::representations::Part;
use serde_json::{json, Value};

use crate::media_box::{is_present, journal_path, read_text, relaunch_until_gone, simulate_crash, Media, PATIENCE};
use crate::media_box::{ORDINARY, SECRET};
use crate::media_contents::names;
use crate::representations::representation;
use crate::text;

fn seed(media: &Media, id: &str, is_tracked: bool) -> Vec<String> {
    if is_tracked {
        media.files.track(id);
    }
    media.store(id, id.into());
    media.files.complete_path(id, Some("jpg")).expect("link");
    for (name, lifetime) in [("thumbnail", Lifetime::General), ("blur", Lifetime::Short)] {
        media.represent(id, name, lifetime, name.into());
    }
    media.cached(representation(id, "thumbnail"), Some("png"));
    media.play(representation(id, "preview"), None, false, Some(vec![Part::Data("preview".into())]));
    media.settle();
    for suffix in ["_partial", "_partial.meta"] {
        fs::write(media.path(&format!("{id}{suffix}")), id).expect("file");
    }
    let names = [
        id.to_owned(),
        format!("{id}.jpg"),
        format!("{id}_partial"),
        format!("{id}_partial.meta"),
        format!("cache/{id}:thumbnail"),
        format!("cache/{id}:thumbnail.png"),
        format!("cache/{id}_partial:preview"),
        format!("short-cache/{id}:blur"),
    ];
    let paths = names.map(|name| media.path(&name));
    assert_eq!(left(&paths), paths.len(), "seeded files");
    paths.into()
}

fn left(paths: &[String]) -> usize {
    paths.iter().filter(|path| is_present(path)).count()
}

fn journal(media: &Media) -> Vec<Vec<Value>> {
    let entries = read_text(&journal_path(media)).unwrap_or_default();
    entries.lines().map(|line| serde_json::from_str(line).expect("entry")).collect()
}

fn journal_names(media: &Media) -> Value {
    let entries = journal(media);
    json!(entries.iter().map(|entry| text(&entry[0])).collect::<BTreeSet<_>>())
}

fn change_journal(media: &Media, change: impl Fn(&mut Vec<Value>)) {
    let mut entries = journal(media);
    entries.iter_mut().for_each(change);
    let lines: Vec<_> = entries.into_iter().map(|entry| format!("{}\n", json!(entry))).collect();
    fs::write(journal_path(media), lines.concat()).expect("journal");
}

fn removes_tracked_files(media: &Media) -> Vec<Value> {
    let [secret, ordinary] = [SECRET, ORDINARY].map(|id| seed(media, id, true));
    media.purge(SECRET, false);
    let counts = [secret.len(), ordinary.len(), left(&secret), left(&ordinary)];
    let is_written = media.store(SECRET, b"stale".to_vec()) || is_present(&media.path(SECRET));
    counts.iter().map(|count| json!(count)).chain([json!(is_written)]).collect()
}

fn finds_untracked_files(media: &Media) -> Vec<Value> {
    let [secret, ordinary] = [SECRET, ORDINARY].map(|id| seed(media, id, false));
    media.purge(SECRET, true);
    [secret.len(), ordinary.len(), left(&secret), left(&ordinary)].map(|count| json!(count)).into()
}

fn removes_known_files_first(media: &Media) -> Vec<Value> {
    let paths = seed(media, SECRET, true);
    let count = paths.len();
    let (counted, seen) = channel();
    media.while_blocked(|| {
        media.files.purge([SECRET], true, || ());
        media.files.later(move |_| _ = counted.send(left(&paths)));
    });
    vec![json!(count), json!(seen.recv_timeout(PATIENCE).expect("count"))]
}

fn finishes_an_interrupted_purge(media: &Media) -> Vec<Value> {
    let paths = seed(media, SECRET, false);
    let mut is_kept = false;
    let mut count = 0;
    media.while_blocked(|| {
        media.files.purge([SECRET], false, || ());
        is_kept = is_present(&media.path(SECRET));
        simulate_crash(media);
        relaunch_until_gone(media, &paths);
        count = left(&paths);
    });
    vec![json!(paths.len()), json!(is_kept), json!(count)]
}

fn tracks_a_file_again(media: &Media) -> Vec<Value> {
    let paths = seed(media, SECRET, true);
    let mut output = vec![journal_names(media)];
    media.purge(SECRET, false);
    output.push(journal_names(media));
    media.files.track(SECRET);
    media.files.resume(SECRET);
    media.store(SECRET, b"again".to_vec());
    media.files.complete_path(SECRET, Some("jpg")).expect("link");
    output.push(journal_names(media));
    simulate_crash(media);
    relaunch_until_gone(media, &paths[..2]);
    output.extend(paths[..2].iter().map(|path| json!(is_present(path))));
    output
}

fn leaves_files_of_a_running_instance(media: &Media) -> Vec<Value> {
    let paths = seed(media, SECRET, true);
    drop(Media::reopen(&media.root, true));
    vec![json!(paths.len()), json!(left(&paths))]
}

fn hides_its_journal(media: &Media) -> Vec<Value> {
    seed(media, SECRET, true);
    let visible: Vec<_> = names(&media.path("")).into_iter().filter(|name| !name.starts_with('.')).collect();
    vec![json!(visible), journal_names(media)]
}

fn finishes_entries_of_reused_process_ids(media: &Media) -> Vec<Value> {
    let paths = [SECRET, ORDINARY].map(|id| seed(media, id, true)).concat();
    let mut sleeper = Command::new("/bin/sleep").arg("30").spawn().expect("process");
    let other = sleeper.id();
    change_journal(media, |entry| entry[1] = json!(if entry[0] == SECRET { other } else { 1 }));
    relaunch_until_gone(media, &paths);
    sleeper.kill().and_then(|()| sleeper.wait()).expect("end of the process");
    vec![json!(paths.len()), json!(left(&paths))]
}

fn finishes_entries_of_a_dead_instance(media: &Media) -> Vec<Value> {
    let paths = seed(media, SECRET, true);
    change_journal(media, |entry| {
        assert_eq!(entry[1], id(), "process of the entry");
        entry.pop();
        entry.push(json!("another-instance"));
    });
    relaunch_until_gone(media, &paths);
    vec![json!(paths.len()), json!(left(&paths))]
}

pub fn checks(name: &str) -> Option<fn(&Media) -> Vec<Value>> {
    Some(match name {
        "susp_purge_tracked_no_scan" => removes_tracked_files,
        "susp_purge_scan_untracked" => finds_untracked_files,
        "susp_first_phase_before_scan" => removes_known_files_first,
        "susp_relaunch_interrupted_purge" => finishes_an_interrupted_purge,
        "susp_second_lock_cycle_journal" => tracks_a_file_again,
        "susp_launch_leaves_live_alone" => leaves_files_of_a_running_instance,
        "susp_journal_hidden_in_root" => hides_its_journal,
        "susp_relaunch_reused_pid" => finishes_entries_of_reused_process_ids,
        "susp_relaunch_dead_instance_same_pid" => finishes_entries_of_a_dead_instance,
        _ => return None,
    })
}
