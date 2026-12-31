#![cfg(unix)]

use std::os::unix::process::parent_id;
use std::path::PathBuf;
use std::{env, fs, process};

use postbox_core::media_index::MediaIndex;

const COUNT: usize = 30_000;

fn folder(process: u32) -> PathBuf {
    env::temp_dir().join(format!("postbox-full-disk-{process}"))
}

#[test]
fn media_to_delete_is_named_on_a_full_disk() {
    let folder = folder(process::id());
    let mut index = MediaIndex::open(folder.to_str().unwrap(), true).unwrap();
    let items: Vec<_> = (0..COUNT).map(|id| (format!("media-{id}").into_bytes(), 10)).collect();
    index.add_unknown(&items, 5).unwrap();
    drop(index);
    let limited = "trap '' XFSZ; ulimit -f 1000; exec \"$0\" --exact --ignored a_limited_index_names_media_to_delete";
    let status = process::Command::new("sh").args(["-c", limited]).arg(env::current_exe().unwrap()).status();
    assert!(status.unwrap().success());
    fs::remove_dir_all(folder).unwrap();
}

#[test]
#[ignore = "needs a limit on the size of files"]
fn a_limited_index_names_media_to_delete() {
    let folder = folder(parent_id());
    let mut index = MediaIndex::open(folder.to_str().unwrap(), true).unwrap();
    assert_eq!(index.remove_types(None, &[5], &[], &[]).unwrap().len(), COUNT);
    assert_eq!(index.total_size(), 10 * COUNT as i64);
    assert_eq!(index.page(None, COUNT).unwrap().0.len(), COUNT);
    index.remove(&[b"media-1".to_vec()]).unwrap();
    assert_eq!(index.total_size(), 10 * (COUNT as i64 - 1));
}
