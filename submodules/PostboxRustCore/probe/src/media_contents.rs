use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;
use std::sync::Arc;

use postbox_core::media_box::MediaBox;
use postbox_core::media_contents::{CopyError, MediaContents};
use postbox_core::media_files::{MediaEncryption, CONFIGURED_MARKER_NAME};
use postbox_core::metadata::MediaEncryptionKey;
use serde_json::{json, Value};

use crate::media_files::{payload, storage};
use crate::{bytes, hex, list, long, media_leases, media_leftovers, text, unsupported};

pub struct Media {
    pub contents: MediaContents,
    pub encryption: Arc<MediaEncryption>,
}

impl Media {
    pub fn new(folder: &str, key: MediaEncryptionKey, encrypts: bool) -> Self {
        fs::create_dir_all(folder).expect("folder");
        let encryption = Arc::new(storage(Some(key)));
        encryption.set_encrypts_writes(encrypts);
        let contents = MediaContents::default();
        contents.protect(folder, &encryption);
        Self { contents, encryption }
    }

    pub fn info(&self, path: &str) -> Value {
        let reader = self.contents.reader(path);
        let is_encrypted = reader.as_ref().is_some_and(|reader| reader.is_encrypted());
        json!([reader.map(|reader| reader.content_size()), is_encrypted, self.contents.is_protected(path)])
    }

    pub fn copy(&self, source: &str, destination: &str) -> Option<i32> {
        self.contents.copy(source, destination).err().map(|error| match error {
            CopyError::SourceUnreadable => 260,
            CopyError::Failed(_) => 512,
            CopyError::DestinationExists => 516,
        })
    }

    pub fn part(&self, path: &str, offset: i64, count: i64) -> Value {
        optional(self.contents.reader(path).and_then(|reader| reader.read_part(offset, count)))
    }
}

pub fn optional(data: Option<Vec<u8>>) -> Value {
    json!(data.map(|data| hex(&data)))
}

pub fn raw(path: &str) -> Value {
    optional(fs::read(path).ok())
}

pub fn names(folder: &str) -> Vec<String> {
    let entries = fs::read_dir(folder).expect("folder").map(|entry| entry.expect("entry").file_name());
    let mut names: Vec<_> = entries.map(|name| name.into_string().expect("name")).collect();
    names.sort();
    names
}

pub fn content(directory: &str, op: &[Value]) -> Vec<Value> {
    let encrypts = match text(&op[1]) {
        "plain" => false,
        "protected" => true,
        name => unsupported(name),
    };
    let folder = format!("{directory}/probe-content");
    let media = Media::new(&folder, MediaEncryptionKey { id: 42, key: [9; 32] }, encrypts);
    let (path, destination) = (format!("{folder}/payload"), format!("{directory}/probe-export"));
    let mut output = Vec::new();
    for action in &op[2..] {
        if text(&action[0]) == "lease" {
            output.extend(media_leases::named(directory, &media, &path, text(&action[1])));
            continue;
        }
        output.push(match text(&action[0]) {
            "write" => json!(media.contents.write(bytes(&action[1]), &path).is_ok()),
            "migrate" => json!(media.contents.encrypt_plain_files(&folder)),
            "info" => media.info(&path),
            "read" => optional(media.contents.read(&path)),
            "slice" => {
                let part = media.part(&path, long(&action[1]), long(&action[2]));
                json!([part, part, media.info(&path)[1]])
            }
            "append" => {
                let mut appender = media.contents.appender(&path).expect("appender");
                json!(list(&action[1]).iter().map(|data| appender.append(bytes(data)).ok()).collect::<Vec<_>>())
            }
            "copy" => media.copy(&path, &destination).map_or_else(|| json!("copied"), |code| json!(code)),
            "export" => json!(media.contents.export(&path, &destination).is_ok()),
            "destination" => raw(&destination),
            name => unsupported(name),
        });
    }
    output
}

pub fn cursor(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/gap-docs");
    let key = MediaEncryptionKey { id: 92, key: [18; 32] };
    let media = Media::new(&root, key, op[2].as_bool().expect("encrypts"));
    let (path, data) = (format!("{root}/frames"), bytes(&op[3]));
    let contents = &media.contents;
    let mut output = vec![json!(contents.cursor(&path).is_none()), json!(contents.appender(&root).is_none())];
    for data in [data.clone(), vec![0xff]] {
        let mut appender = contents.appender(&path).expect("appender");
        output.push(json!([appender.is_encrypted(), appender.append(data).ok()]));
    }
    let mut cursor = contents.cursor(&path).expect("cursor");
    output.push(json!(cursor.size()));
    for action in list(&op[4]) {
        let action = list(action);
        if let [position, _] = action {
            cursor.seek(SeekFrom::Start(long(position).max(0) as u64)).expect("position");
        }
        let count = action.last().map_or(0, long).max(0);
        let mut buffer = vec![0; count as usize];
        let count = cursor.read(&mut buffer).expect("content");
        output.push(json!([count, hex(&buffer[..count]), cursor.position()]));
    }
    let missing = format!("{root}/absent/target");
    output.push(json!(contents.write(data, &missing).is_ok()));
    output.push(json!(contents.export(&path, &root).is_ok()));
    output.push(json!(media.copy(&path, &missing)));
    output
}

pub fn truncated(root: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::new(root, MediaEncryptionKey { id: 77, key: [9; 32] }, true);
    let (path, destination) = (format!("{root}/source"), format!("{root}/dest"));
    let data = bytes(&op[2]);
    let written = media.contents.write(data.clone(), &path).is_ok();
    let reader = media.contents.reader(&path).expect("reader");
    let mut appender = media.contents.appender(&path).expect("appender");
    fs::write(&destination, [42]).expect("file");
    File::create(&path).expect("file");
    vec![
        json!(written),
        json!(appender.append(data).is_err()),
        json!(reader.read_part(1, 2).is_none()),
        json!(reader.export(&destination).is_ok()),
        raw(&destination),
        json!(names(root).iter().filter(|name| name.ends_with(".tgexport")).count()),
    ]
}

pub fn numbered_key(id: u32, seed: usize) -> MediaEncryptionKey {
    MediaEncryptionKey { id, key: std::array::from_fn(|index| (index * 11 + seed) as u8) }
}

pub fn stored(root: &str, data: Vec<u8>) -> (Media, String) {
    let folder = format!("{root}/box");
    let key = numbered_key(1, 1);
    let media = Media::new(&folder, key, true);
    let path = format!("{folder}/resource");
    media.contents.write(data, &path).expect("resource");
    (media, path)
}

fn recorded_keys(root: &str) -> Vec<Value> {
    let configure = |id, is_owner| {
        let media = MediaBox::new(root, is_owner, &MediaContents::default());
        media.configure_encryption(numbered_key(id, 3), false, |_| ());
        let marker = fs::read(format!("{root}/{CONFIGURED_MARKER_NAME}")).expect("marker");
        json!(marker.try_into().map(u32::from_le_bytes).expect("key id"))
    };
    vec![configure(2, true), configure(9, false), configure(5, true)]
}

fn configured(root: &str) -> Vec<Value> {
    let mut reads = Vec::new();
    for encrypts in [true, false] {
        let folder = format!("{root}/{encrypts}");
        let contents = MediaContents::default();
        let media = MediaBox::new(&folder, true, &contents);
        media.configure_encryption(numbered_key(2, 3), encrypts, |_| ());
        if encrypts {
            reads.push(json!(media.encryption().is_configured()));
        }
        media.store(&media.permit("a").expect("permit"), payload(9000, 7)).expect("resource");
        let path = media.complete_path("a", None).expect("resource");
        reads.extend([json!(hex(&fs::read(&path).expect("resource")[..8])), optional(contents.read(&path))]);
    }
    reads.push(json!(Path::new(&format!("{root}/false/{CONFIGURED_MARKER_NAME}")).exists()));
    reads
}

fn protected_reads(root: &str) -> Vec<Value> {
    let data = payload(200_000, 7);
    let (media, path) = stored(root, data.clone());
    let plain = format!("{root}/plain.bin");
    fs::write(&plain, &data[..1000]).expect("plain file");
    let raw = fs::read(&path).expect("resource");
    let (info, plain_info) = (media.info(&path), media.info(&plain));
    let whole = optional(media.contents.read(&path));
    vec![
        json!(hex(&raw[raw.len() - data.len()..])),
        whole.clone(),
        info[1].clone(),
        info[2].clone(),
        info[0].clone(),
        media.part(&path, 70_001, 333),
        media.part(&path, 199_990, 100),
        whole,
        info[1].clone(),
        optional(media.contents.read(&plain)),
        plain_info[1].clone(),
        plain_info[2].clone(),
        optional(media.contents.read(&format!("{root}/missing"))),
    ]
}

fn copies(root: &str) -> Vec<Value> {
    let data = payload(50_000, 7);
    let (media, stored) = stored(root, data.clone());
    let path = |name: &str| format!("{root}/{name}");
    let copy = |source: &str, destination: &str| {
        json!(media.copy(source, destination).map(|code| json!(["NSCocoaErrorDomain", code])))
    };
    let [copied, folder, folder_copy, plain, plain_copy, replaced, replaced_copy] =
        ["copy.bin", "folder", "folder-copy", "plain", "plain-copy", "replaced", "replaced-copy"].map(path);
    assert!(copy(&stored, &copied).is_null(), "copy");
    let mut output = vec![raw(&copied), copy(&stored, &copied), raw(&copied)];
    output.push(copy(&path("missing"), &path("never")));
    output.push(json!(Path::new(&path("never")).exists()));
    fs::create_dir(&folder).expect("folder");
    fs::write(format!("{folder}/inner"), [1, 2, 3]).expect("file");
    assert!(copy(&folder, &folder_copy).is_null(), "folder copy");
    output.push(raw(&format!("{folder_copy}/inner")));
    fs::write(&plain, &data[..10]).expect("file");
    assert!(copy(&plain, &plain_copy).is_null(), "plain copy");
    output.extend([raw(&plain_copy), copy(&plain, &plain_copy)]);
    fs::write(&replaced, &data[..20]).expect("file");
    let opened = media.contents.reader(&replaced).expect("reader");
    output.push(json!(fs::rename(&stored, &replaced).map_or(-1, |()| 0)));
    output.push(json!(opened.copy_plain_file(&replaced_copy).map_or(-1, |()| 0)));
    output.push(raw(&replaced_copy));
    output
}

fn exports(root: &str) -> Vec<Value> {
    let (media, stored) = stored(root, payload(30_000, 7));
    let folder = format!("{root}/exports");
    let destination = format!("{folder}/photo.jpg");
    fs::create_dir(&folder).expect("folder");
    fs::write(&destination, "old").expect("file");
    let exported = media.contents.export(&stored, &destination).is_ok();
    let before = names(&folder);
    let missing = media.contents.export(&format!("{root}/missing"), &format!("{folder}/other")).is_ok();
    vec![json!(exported), raw(&destination), json!(before), json!(missing), json!(names(&folder))]
}

fn appended(root: &str) -> Vec<Value> {
    let folder = format!("{root}/frames");
    let key = numbered_key(6, 7);
    let media = Media::new(&folder, key, true);
    let path = format!("{folder}/animation-data");
    File::create(&path).expect("file");
    let [first, second, third] = [(3000, 11), (17, 12), (70_000, 13)].map(|(count, seed)| payload(count, seed));
    let appender = || media.contents.appender(&path).expect("appender");
    let (mut early, mut offsets) = (appender(), Vec::new());
    offsets.extend([&first, &second].map(|data| early.append(data.clone()).ok()));
    let mut late = appender();
    offsets.push(late.append(third).ok());
    let plain = format!("{root}/plain-data");
    let mut plain_appender = media.contents.appender(&plain).expect("appender");
    let plain_offset = plain_appender.append(first).ok();
    let keyless = MediaContents::default().appender(&path).map(|appender| appender.is_encrypted());
    vec![
        json!(early.is_encrypted()),
        json!(late.is_encrypted()),
        json!(offsets),
        raw(&path),
        media.info(&path)[0].clone(),
        media.part(&path, 3000, 17),
        media.part(&path, 3017, 70_000),
        media.part(&path, 0, 3000),
        json!(plain_appender.is_encrypted()),
        json!(plain_offset),
        raw(&plain),
        json!(keyless),
    ]
}

pub fn checks(name: &str) -> Option<fn(&str) -> Vec<Value>> {
    match name {
        "content_reads_decrypt" => Some(protected_reads),
        "content_copy_semantics" => Some(copies),
        "content_export_atomic" => Some(exports),
        "content_append_writer" => Some(appended),
        "content_protected_dirs" => Some(media_leftovers::protected_folders),
        "content_owner_marker_key_id" => Some(recorded_keys),
        "content_configure_enabled" => Some(configured),
        name => media_leases::checks(name),
    }
}
