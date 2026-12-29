use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::Path;
use std::time::{Duration, UNIX_EPOCH};

use postbox_core::cached_media::{CachedEvent, CachedPart, CachedQuery, MakeId};
use postbox_core::media_access::AccessTicket;
use postbox_core::media_cipher::{MediaEncryption, MediaKey};
use postbox_core::media_file::{FileData, RequestId};
use postbox_core::media_folder::{CacheKind, CachedContent};
use postbox_core::media_usage::IndexUpdate;
use postbox_core::storage_box::{MediaReference, StorageBox, StoredItem};
use postbox_core::temp_box::TempBox;
use serde_json::{json, Value};

use crate::content::{new_folder, put, read};
use crate::files::set_time;
use crate::media_box::{kind, MediaProbe};
use crate::{bytes, hex, list, text, unsupported};

pub fn query<'a>(variant: &'a str, extension: Option<&'a str>, is_whole_only: bool) -> CachedQuery<'a> {
    CachedQuery { variant: Some((variant, CacheKind::General)), extension, is_whole_only }
}

type Describe<'a> = &'a dyn Fn(&MediaProbe, &FileData) -> Value;

pub struct Requests<'a> {
    pub probe: MediaProbe,
    describe: Describe<'a>,
    seen: Vec<(RequestId, Vec<Value>)>,
    pub makes: Vec<MakeId>,
    pub stopped: Vec<MakeId>,
}

impl<'a> Requests<'a> {
    pub fn new(probe: MediaProbe, describe: Describe<'a>) -> Self {
        Self { probe, describe, seen: Vec::new(), makes: Vec::new(), stopped: Vec::new() }
    }

    fn collect(&mut self) {
        for event in self.probe.media.take_cached_events() {
            let (request, value) = match event {
                CachedEvent::Make(make, _) => {
                    self.makes.push(make);
                    continue;
                }
                CachedEvent::StopMaking(make) => {
                    self.stopped.push(make);
                    continue;
                }
                CachedEvent::Data(request, data) => (request, (self.describe)(&self.probe, &data)),
                CachedEvent::Done(request) => (request, json!("done")),
                CachedEvent::Failed(request) => (request, json!("failed")),
            };
            if let Some((_, seen)) = self.seen.iter_mut().find(|(id, _)| *id == request) {
                seen.push(value);
            }
        }
    }

    pub fn request(&mut self, id: &str, query: &CachedQuery, is_made_if_missing: bool) -> usize {
        let ticket = self.probe.folder().ticket(id).expect("ticket");
        self.request_with(&ticket, query, is_made_if_missing)
    }

    pub fn request_with(&mut self, ticket: &AccessTicket, query: &CachedQuery, is_made_if_missing: bool) -> usize {
        self.seen.push((self.probe.media.cached(ticket, query, is_made_if_missing), Vec::new()));
        self.collect();
        self.seen.len() - 1
    }

    pub fn receive(&mut self, part: CachedPart) -> bool {
        let make = *self.makes.last().expect("something to make");
        self.receive_for(make, part)
    }

    pub fn receive_for(&mut self, make: MakeId, part: CachedPart) -> bool {
        let is_stored = self.probe.media.receive_cached(make, part).expect("cached storage").is_ok();
        self.collect();
        is_stored
    }

    pub fn cancel(&mut self, index: usize) {
        self.probe.media.cancel_cached(self.seen[index].0);
        self.collect();
    }

    pub fn close(&mut self, id: &str) {
        self.probe.media.close(&BTreeSet::from([id.to_owned()]));
        self.collect();
    }

    pub fn seen(&self, index: usize) -> &[Value] {
        &self.seen[index].1
    }
}

fn state(probe: &MediaProbe, data: &FileData) -> Value {
    json!([data.is_complete, data.size, read(probe.folder().encryption(), &data.path)])
}

fn is_encrypted(probe: &MediaProbe, data: &FileData) -> bool {
    probe.folder().encryption().open(&data.path).is_ok_and(|reader| reader.is_encrypted())
}

pub fn cache(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/cache-probe");
    let mut temp = TempBox::new(Path::new(&format!("{directory}/cache-temp")), "tests", 1);
    let relative = |path: &Path| json!(path.strip_prefix(&root).expect("a path in the box"));
    let describe = |probe: &MediaProbe, data: &FileData| {
        let content = read(probe.folder().encryption(), &data.path);
        json!([relative(&data.path), data.is_complete, data.offset, data.size, content])
    };
    let mut requests = Requests::new(MediaProbe::open(&root, false, MediaEncryption::default()), &describe);
    let mut temporary = |content: &Value| {
        let file = temp.file("representation").expect("temporary file");
        put(file.path.clone(), &bytes(content))
    };
    match text(&op[1]) {
        "store" => {
            let content = bytes(&op[5]);
            let content = CachedContent::Bytes(&content);
            requests.probe.store_cached(text(&op[2]), text(&op[3]), kind(&op[4]), content).expect("cached file");
            Vec::new()
        }
        "store-temp" => {
            let source = temporary(&op[5]);
            let content = CachedContent::File(&source);
            let path = requests.probe.store_cached(text(&op[2]), text(&op[3]), kind(&op[4]), content);
            vec![relative(&path.expect("cached file")), json!(source.exists())]
        }
        "fetch-temp" => {
            let query = CachedQuery {
                variant: Some((text(&op[3]), kind(&op[4]))),
                extension: op[6].as_str(),
                is_whole_only: true,
            };
            let request = requests.request(text(&op[2]), &query, true);
            if !requests.makes.is_empty() {
                requests.receive(CachedPart::File(&temporary(&op[5])));
            }
            finished(&requests, request)
        }
        "read" => {
            let query = CachedQuery {
                variant: Some((text(&op[3]), kind(&op[4]))),
                extension: op[5].as_str(),
                is_whole_only: true,
            };
            let request = requests.request(text(&op[2]), &query, false);
            list(&requests.seen(request)[0]).to_vec()
        }
        "custom" => {
            let (owner, variant) = match op[3].as_str() {
                Some(owner) => (owner, Some((text(&op[2]), kind(&op[4])))),
                None => (text(&op[2]), None),
            };
            let query = CachedQuery { variant, extension: op[5].as_str(), is_whole_only: op[6] == true };
            let request = requests.request(owner, &query, !op[7].is_null());
            if !requests.makes.is_empty() {
                for part in list(&op[7]) {
                    let content = part.get(1).map(bytes).unwrap_or_default();
                    requests.receive(match text(&part[0]) {
                        "data" => CachedPart::Bytes(&content),
                        "reset" => CachedPart::Reset,
                        "done" => CachedPart::End,
                        name => unsupported(&format!("cache custom {name}")),
                    });
                }
            }
            finished(&requests, request)
        }
        "cache-index" => {
            let storage = &mut requests.probe.media.cached_storage;
            let mut names = item_names(storage);
            names.sort();
            let names: Vec<_> = names.iter().map(|name| relative(Path::new(name))).collect();
            vec![json!(names), json!(storage.total_size())]
        }
        name => usage(&mut requests.probe, name),
    }
}

fn stats(storage: &mut StorageBox) -> Value {
    let stats = storage.stats().expect("stats").total;
    let sizes = stats.iter().filter(|(_, stats)| stats.size != 0).map(|(kind, stats)| (kind.to_string(), stats.size));
    json!(sizes.collect::<BTreeMap<_, _>>())
}

fn update_index(probe: &mut MediaProbe) {
    let folder = probe.folder().clone();
    let mut update = IndexUpdate::new(&folder, 5);
    while update.step(&folder, &mut probe.media.storage).expect("storage") {}
}

fn stored(size: i64, id: &[u8], content_type: u8) -> StoredItem {
    StoredItem { reference: MediaReference::NONE, id: id.to_vec(), content_type, size }
}

fn usage(probe: &mut MediaProbe, name: &str) -> Vec<Value> {
    let folder = probe.folder().clone();
    let root = folder.path();
    match name {
        "seed-usage" => {
            probe.store("known", &[1, 2, 3, 4]).expect("file");
            probe.store("left", &[0xaa, 0xbb]).expect("file");
            probe.store_range("draft", 0, &[0x10, 0x20, 0x30]);
            let cached: [(&str, &str, _, &[u8]); 3] = [
                ("known", "thumb", CacheKind::General, &[0, 0x11, 0x22]),
                ("known", "wave", CacheKind::ShortLived, &[0x33, 0x44]),
                ("left", "thumb", CacheKind::General, &[0xaa, 0xbb, 0xcc, 0xdd]),
            ];
            for (id, variant, kind, content) in cached {
                probe.store_cached(id, variant, kind, CachedContent::Bytes(content)).expect("cached file");
            }
            for path in [folder.files("known").complete, folder.files("draft").partial] {
                set_time(&path, UNIX_EPOCH + Duration::from_secs(1_700_000_100));
            }
            let animations = new_folder(root, "animation-cache/nested");
            put(animations.join("known:frame"), &[0; 5]);
            put(animations.join("left:frame"), &[0; 6]);
            put(root.join("scratch.mbtmp"), &[0xbe, 0xef]);
            let items = [stored(4, b"known", 9), stored(7, b"ghost", 9)];
            probe.media.storage.add_all(&items).expect("storage");
            Vec::new()
        }
        "resource-usage" => {
            let size = |id| json!(folder.resource_size(id));
            let known = json!(folder.resource_size("known").unwrap_or(0));
            let missing = json!(folder.resource_size("missing").unwrap_or(0));
            let mut reads = vec![known.clone(), known, missing, json!([size("draft"), size("draft"), size("draft")])];
            reads.extend(["known", "draft", "missing"].map(|id| json!(folder.last_used(id).unwrap_or(0))));
            reads.extend(["known", "left", "missing"].map(size));
            reads
        }
        "all-usage" => {
            let mut files = folder.resource_files();
            files.sort_by(|first, second| first.name.cmp(&second.name));
            files.iter().map(|file| json!([file.id, file.name, file.size])).collect()
        }
        "other-usage" => {
            let known = BTreeSet::from(["known".to_owned()]);
            let all = folder.other_files(&BTreeSet::new(), &BTreeSet::new());
            let mut other = folder.other_files(&known, &known);
            other.paths.sort();
            let paths: Vec<_> = other.paths.iter().map(|path| json!([path, root.join(path).is_dir()])).collect();
            vec![json!(all.size), json!(other.size), json!(all.cached_size), json!(other.cached_size), json!(paths)]
        }
        "index" => {
            update_index(probe);
            let mut names = item_names(&mut probe.media.storage);
            names.sort();
            vec![json!(names), stats(&mut probe.media.storage)]
        }
        name => unsupported(&format!("cache {name}")),
    }
}

fn item_names(storage: &mut StorageBox) -> Vec<String> {
    let items = storage.all().expect("items");
    items.iter().map(|(id, _)| String::from_utf8_lossy(id).into_owned()).collect()
}

pub fn audit(directory: &str, op: &[Value]) -> Vec<Value> {
    let mut probe = MediaProbe::open(&format!("{directory}/media-audit"), false, MediaEncryption::default());
    let folder = probe.folder().clone();
    let files = folder.files("audit");
    match text(&op[1]) {
        "index" => {
            let mut stale: Vec<_> = (0..1000).map(|index| stored(1, format!("gone-{index}").as_bytes(), 5)).collect();
            stale.push(stored(1, &[0xff], 5));
            probe.media.storage.add_all(&stale).expect("storage");
            probe.store("audit", &bytes(&op[2])).expect("file");
            let before = probe.media.storage.page(None, 2000).expect("storage").0.len();
            update_index(&mut probe);
            let after = probe.media.storage.page(None, 2000).expect("storage").0;
            let after: Vec<_> = after.iter().map(|id| hex(id)).collect();
            vec![json!(before), json!(after), stats(&mut probe.media.storage)["5"].clone()]
        }
        "links" => {
            probe.store("audit", &bytes(&op[2])).expect("file");
            fs::hard_link(files.complete, files.partial).expect("link");
            let is_known = |name: &str| ["audit", "audit_partial"].contains(&name);
            let known = folder.resource_files().into_iter().filter(|file| is_known(&file.name)).map(|file| file.size);
            let mut other = folder.other_files(&BTreeSet::new(), &BTreeSet::new()).paths;
            other.retain(|name| is_known(name));
            other.sort();
            vec![known.collect(), json!(other)]
        }
        name => unsupported(&format!("mediaaudit {name}")),
    }
}

fn finished(requests: &Requests, request: usize) -> Vec<Value> {
    let (last, values) = requests.seen(request).split_last().expect("an end");
    assert_eq!(*last, "done", "the request ends");
    vec![json!(requests.makes.len()), json!(values)]
}

pub fn preview(probe: MediaProbe, id: &str, data: &[u8]) -> Vec<Value> {
    let describe = |probe: &MediaProbe, data: &FileData| {
        let content = read(probe.folder().encryption(), &data.path);
        json!([data.is_complete, data.size, is_encrypted(probe, data), content])
    };
    let mut requests = Requests::new(probe, &describe);
    let first = requests.request(id, &query("preview", None, false), true);
    for part in [CachedPart::Bytes(&data[..2]), CachedPart::Bytes(&data[2..]), CachedPart::End] {
        assert!(requests.receive(part), "a part is stored");
    }
    let hit = requests.request(id, &query("preview", Some("jpg"), true), false);
    [first, hit].iter().flat_map(|index| requests.seen(*index)).filter(|value| **value != "done").cloned().collect()
}

fn shared(probe: MediaProbe, directory: &str, data: &[u8], method: &str) -> Vec<Value> {
    let (id, plain) = ("gap", query("v", None, false));
    let mut requests = Requests::new(probe, &state);
    let first = requests.request(id, &plain, true);
    requests.receive(CachedPart::Bytes(&data[..2]));
    let second = requests.request(id, &plain, true);
    requests.cancel(first);
    let is_kept = requests.probe.media.is_making(id);
    if method != "cancel" {
        let source = put(Path::new(directory).join("gap-source"), data);
        requests.receive(CachedPart::File(&source));
    }
    requests.cancel(second);
    let mut reads = vec![json!(requests.makes.len()), json!([requests.seen(first), requests.seen(second)])];
    reads.extend([json!(is_kept), json!(requests.probe.media.is_making(id))]);
    if method != "cancel" {
        let describe = |probe: &MediaProbe, data: &FileData| {
            let path = data.path.to_str().expect("text");
            let content = read(probe.folder().encryption(), &data.path);
            json!([data.is_complete, path[path.len() - 4..], is_encrypted(probe, data), content])
        };
        let mut hits = Requests::new(requests.probe, &describe);
        let hits = [Some("png"), None].map(|extension| {
            let hit = hits.request(id, &query("v", extension, extension.is_none()), false);
            hits.seen(hit)[0].clone()
        });
        reads.push(json!([hits[0][0], hits[0][1], hits[0][2], hits[1][3]]));
    }
    reads
}

pub fn gaps(directory: &str, op: &[Value]) -> Vec<Value> {
    let data = bytes(&op[3]);
    let encryption = MediaEncryption::new(|| Some(MediaKey { id: 92, key: [18; 32] }), op[2] == true);
    let probe = MediaProbe::open(&format!("{directory}/gap-media"), false, encryption);
    match text(&op[1]) {
        "cache" => shared(probe, directory, &data, text(&op[4])),
        "discard" => discard(probe, directory, &data),
        name => unsupported(&format!("mediagaps {name}")),
    }
}

fn discard(probe: MediaProbe, directory: &str, data: &[u8]) -> Vec<Value> {
    let id = "gap";
    let mut requests = Requests::new(probe, &|_, data| json!(data.size));
    let request = requests.request(id, &query("v", None, false), true);
    let make = requests.makes[0];
    let sources = ["discard.bin", "input.bin"].map(|name| put(Path::new(directory).join(name), data));
    requests.probe.folder().suspend(&BTreeSet::from([id.to_owned()]));
    for part in [CachedPart::File(&sources[0]), CachedPart::File(&sources[1]), CachedPart::Bytes(data)] {
        requests.receive_for(make, part);
    }
    requests.close(id);
    let cache = requests.probe.folder().cached(id, "v", CacheKind::General);
    let seen: Vec<_> = requests.seen(request).iter().filter(|value| value.is_number()).collect();
    vec![json!(seen), json!([sources[0].exists(), cache.exists()])]
}
