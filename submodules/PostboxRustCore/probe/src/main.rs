#![forbid(unsafe_code)]

mod anchor;
mod audits;
mod chat_checks;
mod chat_openings;
mod chats;
mod complete_history;
mod convert;
mod counter_checks;
mod counters;
mod damaged_rows;
mod download_checks;
mod downloads;
mod drafts;
mod external;
mod fixtures;
mod folders;
mod global;
mod groups;
mod history;
mod history_checks;
mod history_gaps;
mod history_volume;
mod holdback;
mod holes;
mod identity;
mod index_checks;
mod interest;
mod keys;
mod last_chats;
mod last_peers;
mod lists;
mod maintenance;
mod media_access;
mod media_box;
mod media_cleanup;
mod media_contents;
mod media_files;
mod media_index;
mod media_leases;
mod media_leftovers;
mod media_links;
mod media_usage;
mod message_checks;
mod message_gaps;
mod messages;
mod migration;
mod migration_checks;
mod objects;
mod opening;
mod ops;
mod pages;
mod peer_checks;
mod peers;
mod purge_checks;
mod queries;
mod ranges;
mod read_checks;
mod recent_checks;
mod references;
mod reindex;
mod replay;
mod replay_chats;
mod representations;
mod states;
mod storage;
mod stories;
mod system;
mod table_checks;
mod table_formats;
mod tag_checks;
mod tags;
mod thread_checks;
mod threads;
mod timing;
mod transactions;
mod unread;
mod upgrades;
mod viewgaps;
mod watchers;
mod window_checks;
mod windows;

use std::cell::RefCell;
use std::collections::BTreeMap;
use std::io::{self, BufRead, Write};
use std::rc::Rc;

use postbox_core::additional_chats::{AdditionalChat, AdditionalChatRow};
use postbox_core::counters::KINDS;
use postbox_core::host::{AttributeInfo, CachedPeerData, Host, MediaInfo, Object, Peer, Transliteration};
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::key::Key;
use postbox_core::message::StoredMessage;
use postbox_core::postbox::{Error, Postbox, Tables, ViewId};
use postbox_core::preferences::{PreferencesSelection, PreferencesTable, PreferencesView};
use postbox_core::seed::Seed;
use postbox_core::value_box::{CipherKey, Encryption, Options};
use postbox_core::view::View;
use serde_json::{json, Value};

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

#[derive(Default)]
struct Fixtures {
    counter_tags: i32,
    counts_associated_threads: bool,
    contact_tags: Option<i32>,
    uncounted: Option<PeerId>,
    regular_marker: Option<PeerId>,
    has_upgrades: bool,
}

impl Host for Fixtures {
    fn collection_item_index_keys(&self, item: &[u8]) -> Vec<Vec<u8>> {
        lists::item_index_keys(item)
    }

    fn tokens(&self, text: &str, transliteration: Transliteration) -> Vec<Key> {
        fixtures::tokens(text, transliteration)
    }

    fn peer(&self, peer: &[u8]) -> Peer {
        fixtures::peer(peer)
    }

    fn cached_peer_data(&self, data: &[u8]) -> CachedPeerData {
        fixtures::cached_peer_data(data)
    }

    fn notification_reset_timestamp(&self, settings: &[u8]) -> Option<i32> {
        fixtures::reset_timestamp(settings)
    }

    fn attribute(&self, attribute: &[u8]) -> AttributeInfo {
        groups::attribute(attribute)
    }

    fn custom_tags(&self, attributes: &[Object]) -> Vec<Vec<u8>> {
        attributes.iter().filter_map(|attribute| tags::custom_tag(attribute)).collect()
    }

    fn counter_kinds(&self, _: MessageId, attributes: &[Object], media: &[Object]) -> i32 {
        convert::counter_kinds(attributes, media)
    }

    fn mark_counters_read(&self, kinds: i32, attributes: &mut Vec<Object>, _: &mut Vec<Object>) {
        convert::mark_read(kinds, attributes);
    }

    fn kept_counter_kinds(&self, _: PeerId, peer: Option<&[u8]>, thread: Option<i64>) -> i32 {
        if thread.is_none() || peer.is_some_and(fixtures::is_forum) {
            KINDS.iter().sum()
        } else {
            0
        }
    }

    fn counts_threads(&self, peer: &[u8], associated: Option<&[u8]>) -> bool {
        fixtures::is_forum(peer) || self.counts_associated_threads && associated.is_some_and(fixtures::is_forum)
    }

    fn threads_are_peers(&self, peer: &[u8], _: Option<&[u8]>) -> bool {
        fixtures::peer(peer).id.to_i64() == fixtures::PEER_THREADS
    }

    fn shows_as_regular_chat(&self, cached_data: &[u8]) -> bool {
        self.regular_marker.is_some_and(|marker| fixtures::cached_peer_data(cached_data).peers.contains(&marker))
    }

    fn message_timeout(&self, cached_data: &[u8]) -> Option<i32> {
        let peers = fixtures::cached_peer_data(cached_data).peers;
        peers.first().filter(|_| self.has_upgrades).map(|peer| peer.id as i32)
    }

    fn is_upgrade_message(&self, message: &StoredMessage) -> bool {
        self.has_upgrades && message.text == "upgrade"
    }

    fn additional_chat(&self, item: &[u8]) -> AdditionalChat {
        folders::additional_chat(item)
    }

    fn counter_tags(&self, _: &[u8], is_contact: bool) -> i32 {
        self.contact_tags.filter(|_| is_contact).unwrap_or(self.counter_tags)
    }

    fn counts_by_default(&self, _: &PreferencesTable, peer: &[u8]) -> bool {
        self.uncounted != Some(fixtures::peer(peer).id)
    }

    fn is_silenced(&self, settings: &[u8], _: bool) -> bool {
        fixtures::is_silenced(settings)
    }

    fn media(&self, media: &[u8]) -> MediaInfo {
        upgrades::old_media(media).unwrap_or_else(|| fixtures::media(media))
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

pub type Sampled = (ViewId, Samples);

impl From<Sampled> for Watch {
    fn from((id, samples): Sampled) -> Self {
        Self { id: Some(id), samples }
    }
}

impl Watch {
    pub fn stop(&mut self, postbox: &mut Postbox) {
        if let Some(id) = self.id.take() {
            postbox.unwatch(id);
        }
    }
}

pub struct Probe {
    directory: String,
    postbox: Postbox,
    chats: chats::Chats,
    watch: Option<ViewId>,
    events: Samples,
    opened: opening::Opened,
    own_databases: u32,
    counters: Watch,
    clients: external::Clients,
    drafts: BTreeMap<String, Watch>,
    folders: Watch,
    holes: Watch,
    last_chats: last_chats::LastChats,
    chat_checks: BTreeMap<String, chat_checks::ChatChecks>,
    replayed: Watch,
    additional_chats: Option<Vec<AdditionalChatRow>>,
    pages: pages::Pages,
    reindex: Option<Postbox>,
    lists: Watch,
    media: Option<media_box::Media>,
    media_indexes: media_index::Indexes,
    ops: ops::Watches,
    peers: Watch,
    stories: Watch,
    timing: BTreeMap<String, Watch>,
    unread: Option<unread::Unread>,
    view_gaps: viewgaps::ViewGaps,
    last_messages: Option<Postbox>,
    watchers: watchers::Watchers,
}

fn main_options(create: bool) -> Options {
    Options {
        is_temporary: false,
        is_read_only: false,
        use_caches: true,
        remove_on_error: create,
        encryption: Some(Encryption {
            force_if_not_set: true,
            current: CipherKey { key: [1; 32], salt: [2; 16] },
            previous: None,
        }),
    }
}

fn open_own(directory: &str, name: &str, host: Fixtures, seed: Seed) -> Result<Postbox, Error> {
    let options = Options { encryption: None, is_temporary: true, ..main_options(true) };
    Postbox::open(&format!("{directory}/{name}"), options, Rc::new(host), seed)
}

fn open_kept(directory: &str, name: &str, seed: Seed) -> Result<Postbox, Error> {
    let options = Options { encryption: None, ..main_options(false) };
    Postbox::open(&format!("{directory}/{name}"), options, Rc::<Fixtures>::default(), seed)
}

pub fn sample<V: View>(
    postbox: &mut Postbox,
    view: impl FnOnce(&Tables) -> V,
    snapshot: impl Fn(&V) -> Value + 'static,
) -> Result<Sampled, Error> {
    let samples = Samples::default();
    let taken = samples.clone();
    Ok((postbox.watch(view, move |view| taken.push(snapshot(view)))?, samples))
}

impl Probe {
    fn open_client(&self, folder: &str) -> Result<Postbox, Error> {
        let directory = format!("{}/{folder}", self.directory);
        let encryption =
            main_options(false).encryption.map(|options| Encryption { force_if_not_set: false, ..options });
        let options = Options { is_temporary: true, encryption, ..main_options(false) };
        Postbox::open(&directory, options, Rc::<Fixtures>::default(), fixtures::seed())
    }

    fn open(directory: &str, create: bool) -> Self {
        let mut postbox = Postbox::open(directory, main_options(create), Rc::<Fixtures>::default(), fixtures::seed())
            .expect("open failed");
        postbox.prepare(true, 0).expect("prepare failed");
        Self {
            directory: directory.to_owned(),
            postbox,
            chats: chats::Chats::default(),
            watch: None,
            events: Samples::default(),
            opened: opening::Opened::default(),
            own_databases: 0,
            counters: Watch::default(),
            clients: external::Clients::default(),
            drafts: BTreeMap::new(),
            folders: Watch::default(),
            holes: Watch::default(),
            last_chats: last_chats::LastChats::default(),
            chat_checks: BTreeMap::new(),
            replayed: Watch::default(),
            additional_chats: None,
            pages: pages::Pages::default(),
            reindex: None,
            lists: Watch::default(),
            media: None,
            media_indexes: media_index::Indexes::default(),
            ops: ops::Watches::default(),
            peers: Watch::default(),
            stories: Watch::default(),
            timing: BTreeMap::new(),
            unread: None,
            view_gaps: viewgaps::ViewGaps::default(),
            last_messages: None,
            watchers: watchers::Watchers::default(),
        }
    }

    fn sample<V: View>(
        &mut self,
        view: impl FnOnce(&Tables) -> V,
        snapshot: impl Fn(&V) -> Value + 'static,
    ) -> Result<Sampled, Error> {
        sample(&mut self.postbox, view, snapshot)
    }

    fn media(&mut self) -> &media_box::Media {
        self.media.get_or_insert_with(|| media_box::Media::open(&self.directory, "media", true))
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

    fn run(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match op[0].as_str().expect("operation name") {
            "watch" => self.watch(&op[1..]).map(|()| Vec::new()),
            "unwatch" | "restart" => {
                self.media = None;
                self.unwatch();
                Ok(Vec::new())
            }
            "tx" => self.preferences(&op[1..]),
            "interrupt" => self.interrupt(op),
            "callbacks" => self.callbacks(),
            "anchor" => self.anchor(op),
            "anchor-seed" => self.first_complete_history(op),
            "index" => self.complete_history(op),
            "rulegaps" => self.history_rules(op),
            "spaces" => self.history_spaces(op),
            "chats" => self.chats(op),
            "badgegaps" => self.group_summaries(op),
            "chatgaps" | "chataudit" => self.check_chats(op),
            "replay" => self.replay(op),
            "replaychats" => self.replay_chats(op),
            "chatlast" => self.last_chats(op),
            "pages" => self.pages(op),
            "folders" => self.folders(op),
            "global" => self.global(op),
            "groups" => self.groups(op),
            "history" => self.history(op),
            "historyaudit" => self.history_audit(op),
            "historygaps" => self.history_gaps(op),
            "holdback" => self.holdback(op),
            "holes" => self.holes(op),
            "interestedge" => self.interest(op),
            "lists" => self.lists(op),
            "maintenance" => self.maintenance(op),
            "messageaudit" => self.message_audit(op),
            "messagelast" => self.last_messages(op),
            "messagegaps" => self.message_gaps(op),
            "messages" => self.messages(op),
            "misc" if op[1] == "state" => self.account_states(op),
            "open" => self.opened(op),
            "openedge" => self.open_edges(op),
            "ops" => self.ops(op),
            "peers" => self.peers(op),
            "p2histd" => self.history_checks(op),
            "p2indexc" => match text(&op[1]) {
                name if name.starts_with("im-") || name.starts_with("tths-") => self.index_checks(name),
                name if name.starts_with("mc") => self.counter_checks(name),
                name if name.starts_with("rst-") || name.starts_with("nmc-") => self.read_checks(name),
                name => unsupported(name),
            },
            "peeraudit" => self.peer_audit(op),
            "peergaps" => self.peer_gaps(op),
            "postgaps" => self.chat_openings(op),
            "opaudit" => self.audited_operations(op),
            "ranges" => self.ranges(op),
            "reindex" => self.reindex(op),
            "references" => self.references(op),
            "states" => self.states(op),
            "stories" => self.stories(op),
            "tags" => self.tags(op),
            "tableextra" => self.media_links(op),
            "countlast" => self.last_counters(op),
            "peerlast" => self.last_peers(op),
            "taggaps" => self.tag_gaps(op),
            "taglast" => self.tag_counts(op),
            "tagextra" => self.tag_pages(op),
            "tagaudit" => self.tagaudit(op),
            "listgaps" if op[1] == "namespace" => self.sorted_items(op),
            "listgaps" => self.listgaps(op),
            "p1chattx" | "p1histmig" => damaged_rows::history(&self.directory, op),
            "storygaps" if op[1] == "tables" => Ok(damaged_rows::story_rows(&self.directory, op)),
            "external" => self.external(op),
            "drafts" => self.drafts(op),
            "convert" => self.convert(op),
            "counters" => self.counters(op),
            "threads" => self.threads(op),
            "threadgaps" => self.thread_gaps(op),
            "identity" => self.identity(op),
            "timing" => self.timing(op),
            "txextra" => self.transactions(op),
            "unread" => self.unread(op),
            "upgrades" | "legacy" | "codeaudit" => Ok(self.upgrades(op)),
            "p3mig" => self.migrations(op),
            "viewgaps" => self.viewgaps(op),
            "watchers" => self.watchers(op),
            "windows" => self.windows(op),
            "encryption" => Ok(media_files::encryption(&self.directory, op)),
            "fileaudit" => {
                let run = match text(&op[1]) {
                    "access" => media_access::access,
                    "lifetime" => migration::lifetime,
                    "journal" => media_access::leftovers,
                    "recursion" => media_cleanup::cancelled_scan,
                    "stats" => media_index::message_sizes,
                    name => unsupported(name),
                };
                Ok(media_files::in_folder(&self.directory, "file-audit", run))
            }
            "filegaps" => Ok(media_files::gaps(&self.directory, op)),
            "files" => Ok(match text(&op[1]) {
                "storage" => self.media_indexes.files(&self.directory, &op[2..]),
                "scan" => media_cleanup::scan_cache(&self.directory, op),
                "timestamps" => media_cleanup::times(&op[2..]),
                "media" => media_box::requests(&self.directory, op),
                "temp" => media_files::in_folder(&self.directory, "files", |root| media_access::temporary(root, op)),
                name => unsupported(name),
            }),
            "retention" => Ok(match text(&op[1]) {
                "store" => self.media_indexes.retention(&self.directory, &op[2..]),
                "legacy" => media_index::forget_peer_sizes(&self.directory),
                _ => media_cleanup::retention(&self.directory, op),
            }),
            "p2mediab" => {
                let name = text(&op[1]);
                match name {
                    "content_media_key_creation" => return Ok(opening::media_keys(&self.directory)),
                    "sql_exists_layouts" | "sql_exists_interleaved" => return Ok(queries::existence(name)),
                    _ => {}
                }
                if let Some(reads) = keys::rotation::check(&self.directory, name) {
                    return Ok(reads);
                }
                Ok(match media_contents::checks(name) {
                    Some(run) => media_files::in_folder(&self.directory, name, run),
                    None => match download_checks::checks(name) {
                        Some(run) => run(&media_box::Media::open(&self.directory, name, false)),
                        None => media_cleanup::checks(&self.directory, name),
                    },
                })
            }
            "content" if op[1] == "storage" => {
                let directory = self.directory.clone();
                Ok(media_box::transfers(&directory, self.media(), op))
            }
            "mediaaudit" => {
                let run = match text(&op[1]) {
                    "suffix" => media_box::suffixes,
                    "migration" => migration::scheduled,
                    "append" | "protected-append" => representations::appended,
                    "index" => media_usage::updated,
                    "lease" => media_leases::refused_and_purged,
                    "copy" => media_leases::temporary_copy,
                    "unavailable" => download_checks::unavailable,
                    name => unsupported(name),
                };
                Ok(media_files::in_folder(&self.directory, "media-audit", |root| run(root, op)))
            }
            "mediaedge" if op[1] == "cache" => Ok(download_checks::cache_edges(&self.directory, op)),
            "mediachecks" => {
                let run = match text(&op[1]) {
                    "blocked-partial" => representations::blocked_partial,
                    "vanished-migration-file" => migration::vanished,
                    "lookup-vanish" | "lookup-block" => migration::lookup,
                    name => unsupported(name),
                };
                Ok(media_files::in_folder(&self.directory, "media-checks", |root| run(root, op)))
            }
            "mediaextra" => Ok(match text(&op[1]) {
                "preview" => representations::protected(&self.directory, op),
                "status" => download_checks::statuses(&self.directory, op),
                "window" => download_checks::parts(&self.directory, op),
                name => unsupported(name),
            }),
            "cache" => Ok(representations::cache(&self.directory, op)),
            "fetch" if op[1][0] == "preview" => Ok(self.media().previews(&op[1..])),
            "fetch" => Ok(downloads::fetched(self.media(), op)),
            "partial" => Ok(downloads::partial(&self.directory, op)),
            "content" => Ok(media_contents::content(&self.directory, op)),
            "mediagaps" => match text(&op[1]) {
                "cursor" => Ok(media_contents::cursor(&self.directory, op)),
                "context" => Ok(download_checks::retried(&self.directory, op)),
                "transfer" => Ok(download_checks::transferred(&self.directory, op)),
                "cache" => Ok(representations::shared(&self.directory, op)),
                "discard" => Ok(representations::discarded(&self.directory, op)),
                "release" => Ok(representations::released(&self.directory, op)),
                name => unsupported(name),
            },
            "purge" => Ok(match text(&op[1]) {
                "scan" => media_leftovers::unreadable(&self.directory, op),
                "journal" => media_access::journal(&self.directory, op),
                "queue" => self.media().queue(op),
                "files" => self.media().change_files(op),
                "scheduled" => self.media().scheduled(),
                "scratch" => media_leftovers::scratch(&self.directory, op),
                name => unsupported(name),
            }),
            "leasenext" => {
                Ok(media_files::in_folder(&self.directory, "leasenext", |root| media_leases::interleaved(root, op)))
            }
            "protected" => {
                let run = match text(&op[1]) {
                    "leases" => media_leases::recovery,
                    "content-recovery" => media_leftovers::recovery,
                    "migration-recovery" => migration::recovery,
                    "migration-groups" => migration::groups,
                    name => unsupported(name),
                };
                Ok(media_files::in_folder(&self.directory, "protected", run))
            }
            "medialast" => {
                let run = match text(&op[1]) {
                    "truncate" => media_contents::truncated,
                    "expired" => media_leftovers::expired,
                    "interrupted" => media_leftovers::interrupted,
                    name => unsupported(name),
                };
                Ok(media_files::in_folder(&self.directory, "media-last", |root| run(root, op)))
            }
            "media" if op[1] == "map" => Ok(media_files::map(&self.directory, op)),
            "media" => Ok(self.media().run(op)),
            "p1media" | "p2mediaa" => {
                let name = text(&op[1]);
                if name == "migration_edge_cases" {
                    let run = |root: &str| migration_checks::edge_cases(root, op);
                    return Ok(media_files::in_folder(&self.directory, name, run));
                }
                if let Some(run) = migration_checks::checks(name) {
                    return Ok(media_files::in_folder(&self.directory, name, run));
                }
                if name == "enc_cleanup_keeps_marker_journal" {
                    return Ok(media_files::in_folder(&self.directory, name, media_cleanup::scan_beside_state));
                }
                if name == "mediabox_lifecycle" {
                    return Ok(media_files::in_folder(&self.directory, name, media_usage::cancelled));
                }
                let access = media_access::checks(name).map(|run| run(&self.directory));
                let checked = access.or_else(|| media_box::checks(&self.directory, name));
                Ok(checked.unwrap_or_else(|| media_files::cipher(&self.directory, op)))
            }
            "p3fmt" => Ok(media_files::formats(&self.directory, op)),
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
    if arguments.get(1).is_some_and(|argument| argument == system::WAIT) {
        return system::wait_for_the_end();
    }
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
        writeln!(output, "{}", reply.to_string().replace('\u{f03a}', ":"))
            .and_then(|()| output.flush())
            .expect("reply");
    }
}
