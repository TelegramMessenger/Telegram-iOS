#![forbid(unsafe_code)]

mod cached;
mod content;
mod files;
mod keys;
mod lists;
mod media;
mod media_box;
mod media_scenarios;
mod migration;
mod queries;
mod storage;
mod sweep;

use std::cell::RefCell;
use std::io::{self, BufRead, Write};
use std::rc::Rc;

use postbox_core::host::Host;
use postbox_core::key::Key;
use postbox_core::media_cipher::MediaEncryption;
use postbox_core::postbox::{Error, Postbox, Tables, ViewId};
use postbox_core::preferences::{PreferencesSelection, PreferencesView};
use postbox_core::value_box::{CipherKey, Encryption, Options};
use serde_json::{json, Value};

use crate::media_box::MediaProbe;

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

pub fn bytes(text: &Value) -> Vec<u8> {
    let digits = text.as_str().expect("hex text").as_bytes();
    assert_eq!(digits.len() % 2, 0, "hex text has whole bytes");
    let digit = |value: u8| (value as char).to_digit(16).expect("hex digit") as u8;
    digits.chunks(2).map(|pair| digit(pair[0]) << 4 | digit(pair[1])).collect()
}

pub fn key(text: &Value) -> Key {
    Key::from(bytes(text))
}

struct Fixtures;

impl Host for Fixtures {
    fn collection_item_index_keys(&self, item: &[u8]) -> Vec<Vec<u8>> {
        lists::item_index_keys(item)
    }
}

pub fn text(value: &Value) -> &str {
    value.as_str().expect("text")
}

pub fn long(value: &Value) -> i64 {
    value.as_i64().expect("number")
}

pub fn int(value: &Value) -> i32 {
    i32::try_from(long(value)).expect("32-bit number")
}

pub fn list(value: &Value) -> &[Value] {
    value.as_array().expect("list")
}

#[derive(Clone, Default)]
pub struct Samples(Rc<RefCell<Vec<Value>>>);

impl Samples {
    pub fn push(&self, value: Value) {
        self.0.borrow_mut().push(value);
    }

    pub fn take(&self) -> Vec<Value> {
        self.0.take()
    }
}

#[derive(Default)]
pub struct Watch {
    pub id: Option<ViewId>,
    pub samples: Samples,
}

pub struct Probe {
    directory: String,
    postbox: Postbox,
    watch: Option<ViewId>,
    events: Samples,
    lists: Watch,
    media: Option<MediaProbe>,
}

impl Probe {
    fn open(directory: &str, create: bool) -> Self {
        let options = Options {
            is_temporary: false,
            is_read_only: false,
            use_caches: true,
            remove_on_error: create,
            encryption: Some(Encryption {
                force_if_not_set: true,
                current: CipherKey { key: [1; 32], salt: [2; 16] },
                previous: None,
            }),
        };
        let postbox = Postbox::open(directory, options, Rc::new(Fixtures)).expect("open failed");
        Self {
            directory: directory.to_owned(),
            postbox,
            watch: None,
            events: Samples::default(),
            lists: Watch::default(),
            media: None,
        }
    }

    fn unwatch(&mut self) {
        if let Some(id) = self.watch.take() {
            self.postbox.unwatch(id);
        }
    }

    fn watch(&mut self, keys: &[Value]) -> Result<(), Error> {
        self.unwatch();
        let events = self.events.clone();
        let selection = PreferencesSelection::Keys(keys.iter().map(key).collect());
        let view = |tables: &Tables| PreferencesView::new(&tables.preferences, selection);
        let id = self.postbox.watch(view, move |view| {
            let values = view.values().iter().map(|(key, value)| (hex(key), json!(hex(value)))).collect();
            events.push(Value::Object(values));
        })?;
        self.watch = Some(id);
        Ok(())
    }

    fn preferences(&mut self, actions: &[Value]) -> Result<Vec<Value>, Error> {
        let observed = |value: Option<Vec<u8>>| value.map_or(Value::Null, |value| json!(hex(&value)));
        self.postbox.transaction(|transaction| {
            let mut output = Vec::new();
            for action in actions {
                let action = action.as_array().expect("action");
                match action[0].as_str().expect("action name") {
                    "scan" => {
                        let limit = action.get(1).map(|limit| limit.as_str().unwrap().parse::<usize>().unwrap());
                        let mut values = Vec::new();
                        transaction.tables().preferences.enumerate(|value| {
                            values.push(json!(hex(value)));
                            limit.is_none_or(|limit| values.len() < limit)
                        });
                        output.push(Value::Array(values));
                    }
                    "get" => output.push(observed(transaction.preferences_entry(&key(&action[1])))),
                    "replace" => transaction.update_preferences_entry(key(&action[1]), |old| {
                        output.push(observed(old));
                        action.get(2).map(bytes)
                    }),
                    "put" => transaction.set_preferences_entry(key(&action[1]), Some(bytes(&action[2]))),
                    "delete" => transaction.set_preferences_entry(key(&action[1]), None),
                    name => panic!("unknown action {name}"),
                }
            }
            output
        })
    }

    fn interrupt(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let after_commit = op.get(3).and_then(Value::as_str) == Some("afterCommit");
        self.postbox.transaction(|transaction| {
            transaction.set_preferences_entry(key(&op[1]), Some(bytes(&op[2])));
            if after_commit {
                transaction.after_commit(|| std::process::exit(78));
            } else {
                std::process::exit(77);
            }
        })?;
        Ok(Vec::new())
    }

    fn callbacks(&mut self) -> Result<Vec<Value>, Error> {
        let log = Rc::new(RefCell::new(Vec::new()));
        let record = |text: &'static str| {
            let log = log.clone();
            move || log.borrow_mut().push(json!(text))
        };
        self.postbox.transaction(|transaction| {
            transaction.after_commit(record("first"));
            transaction.after_commit(record("second"));
            record("body")();
        })?;
        record("result")();
        self.postbox.transaction(|_| record("next")())?;
        let result = log.take();
        Ok(result)
    }

    fn media(&mut self) -> &mut MediaProbe {
        let path = format!("{}/media", self.directory);
        self.media.get_or_insert_with(|| MediaProbe::open(&path, true, MediaEncryption::default()))
    }

    fn run(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match op[0].as_str().expect("operation name") {
            "watch" => self.watch(&op[1..]).map(|()| Vec::new()),
            "unwatch" | "restart" => {
                self.unwatch();
                self.media = None;
                Ok(Vec::new())
            }
            "tx" => self.preferences(&op[1..]),
            "interrupt" => self.interrupt(op),
            "callbacks" => self.callbacks(),
            "lists" => self.lists(op),
            "storage" => Ok(storage::run(&self.directory, op)),
            "durability" => Ok(keys::durability(&self.directory, op)),
            "recovery" => Ok(keys::recovery(&self.directory, op)),
            "storegaps" => Ok(keys::gaps(&self.directory, op)),
            "storeaudit" => keys::audit(&self.directory, op).map_err(|error| Error::Begin(error.code)),
            "queries" => Ok(queries::run(&self.directory, op)),
            "sqlnext" => Ok(queries::statements(op)),
            "databasechecks" => Ok(keys::checks(&self.directory, op)),
            "walnext" => Ok(keys::wal(&self.directory, op)),
            "snapshotnext" => Ok(keys::snapshot(&self.directory, op)),
            "partial" => Ok(media::partial(&self.directory, op)),
            "partialnext" => Ok(media::partial_next(&self.directory, op)),
            "encryption" => Ok(media::encryption(&self.directory, op)),
            "fetch" if op[1] == "reentry" => Ok(media::reentry(&self.directory, &bytes(&op[2]))),
            "p2mediaa" if text(&op[1]).starts_with("mig_") => Ok(migration::scenario(&self.directory, text(&op[1]))),
            "filegaps" => Ok(migration::gaps(&self.directory, op)),
            "protected" if op[1] == "migration-recovery" => Ok(migration::recovery(&self.directory)),
            "protected" if op[1] == "migration-groups" => Ok(migration::groups(&self.directory)),
            "fileaudit" if op[1] == "lifetime" => Ok(migration::closed_boxes(&self.directory)),
            "p2mediaa" => Ok(media_scenarios::run(&self.directory, text(&op[1]))
                .unwrap_or_else(|| media::scenario(&self.directory, text(&op[1])))),
            "content" => Ok(content::run(&self.directory, op)),
            "fetch" => Ok(self.media().fetch(&op[1..])),
            "leasenext" => Ok(content::lease_race(&self.directory, op)),
            "medialast" if op[1] == "truncate" => Ok(content::failed_export(&self.directory, op)),
            "medialast" if op[1] == "expired" => Ok(sweep::dropped_key(&self.directory, op)),
            "protected" if op[1] == "content-recovery" => Ok(sweep::recovery(&self.directory)),
            "protected" if op[1] == "leases" => Ok(content::recreated_leases(&self.directory)),
            "mediagaps" if op[1] == "cursor" => Ok(content::cursor(&self.directory, op)),
            "mediaaudit" if op[1] == "copy" => Ok(content::temporary_copy(&self.directory, op)),
            "mediaaudit" => Ok(cached::audit(&self.directory, op)),
            "media" => Ok(self.media().run(op)),
            "cache" => Ok(cached::cache(&self.directory, op)),
            "mediagaps" => Ok(cached::gaps(&self.directory, op)),
            "mediaextra" => Ok(media_box::extra(&self.directory, op)),
            "mediaedge" => Ok(media_box::edge(&self.directory, op)),
            "files" if op[1] == "media" => Ok(media_box::holds(&self.directory, &op[2..])),
            "purge" if ["files", "queue"].contains(&text(&op[1])) => Ok(self.media().purge(op)),
            "files" => Ok(files::run(&self.directory, op)),
            "fileaudit" if op[1] == "stats" => Ok(files::stats(&self.directory)),
            "fileaudit" if op[1] == "access" => Ok(sweep::access()),
            "fileaudit" if op[1] == "journal" => Ok(sweep::launches(&self.directory)),
            "purge" => Ok(sweep::run(&self.directory, op)),
            "p2mediab" if ["scan_", "cleanup_"].iter().any(|prefix| text(&op[1]).starts_with(prefix)) => {
                Ok(files::cleanup(&self.directory, text(&op[1])))
            }
            "p2mediab" if text(&op[1]).starts_with("content_") => Ok(content::scenario(&self.directory, text(&op[1]))),
            "p2mediab" => Ok(media::file_scenario(&self.directory, text(&op[1]))),
            name => unsupported(name),
        }
    }
}

pub fn unsupported(name: &str) -> ! {
    eprintln!("unsupported operation {name}");
    std::process::exit(2);
}

fn main() {
    let arguments: Vec<String> = std::env::args().collect();
    let [_, directory, mode] = arguments.as_slice() else { panic!("usage: postbox-probe <directory> create|reopen") };
    assert!(matches!(mode.as_str(), "create" | "reopen"), "unknown mode {mode}");
    let mut probe = Probe::open(directory, mode == "create");
    let mut output = io::stdout().lock();
    for line in io::stdin().lock().lines() {
        let mut reply: Value = serde_json::from_str(&line.expect("request")).expect("request JSON");
        let request = reply.as_object_mut().expect("request object");
        let op = request.remove("op").expect("operation");
        let reads = match probe.run(op.as_array().expect("operation list")) {
            Ok(reads) => reads,
            Err(Error::Begin(_)) => {
                request.insert("error".into(), json!("transaction.begin.busy"));
                Vec::new()
            }
            Err(error) => panic!("{op}: {error:?}"),
        };
        let status = if request.contains_key("error") { "error" } else { "ok" };
        request.insert("status".into(), json!(status));
        request.insert("reads".into(), Value::Array(reads));
        request.insert("events".into(), Value::Array(probe.events.take()));
        writeln!(output, "{reply}").and_then(|()| output.flush()).expect("reply");
    }
}
