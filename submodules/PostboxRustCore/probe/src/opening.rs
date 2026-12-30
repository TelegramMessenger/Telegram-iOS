use std::collections::BTreeMap;
use std::path::Path;
use std::rc::Rc;

use postbox_core::chat_list::ChatInclusion;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::{flags, StoredForward, StoredMessage};
use postbox_core::metadata::MediaEncryptionKey;
use postbox_core::postbox::{copy_database, Error, Postbox, Transaction};
use postbox_core::read_states::ReadState;
use postbox_core::seed::Seed;
use postbox_core::unread_counters::{unread_sum, UnreadCount, UnreadTotals};
use postbox_core::value_box::{Options, TableSpec};
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::objects::{value, PEER, PENDING_MEDIA};
use crate::upgrades::{store, Progress};
use crate::{bytes, fixtures, hex, int, key, list, long, main_options, text, unsupported, Fixtures, Probe};

const PREFERENCES: TableSpec = TableSpec::binary(35);
const PENDING_PEER: PeerId = PeerId { namespace: 0, id: 42 };
const TAG: i32 = 1;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Owner,
    NonOwner,
    Temporary,
    Reader,
    Copy,
}

impl Mode {
    pub fn named(name: &str) -> Self {
        match name {
            "owner" => Self::Owner,
            "non-owner" => Self::NonOwner,
            "temporary" => Self::Temporary,
            "reader" => Self::Reader,
            "copy" => Self::Copy,
            _ => unsupported(name),
        }
    }

    pub fn is_main(self) -> bool {
        matches!(self, Self::Owner | Self::Copy)
    }
}

pub fn options(mode: Mode, force_encryption: bool) -> Options {
    let mut options = Options {
        is_temporary: matches!(mode, Mode::Temporary | Mode::Reader),
        is_read_only: mode == Mode::Reader,
        use_caches: false,
        ..main_options(mode == Mode::Owner)
    };
    options.encryption.iter_mut().for_each(|encryption| encryption.force_if_not_set = force_encryption);
    options
}

pub fn open(path: &str, mode: Mode, force_encryption: bool, progress: &mut Progress) -> Option<Postbox> {
    let mut path = path.to_owned();
    if mode == Mode::Copy {
        let mut names = (0..).map(|number| format!("{path}/copy-{number}"));
        let copy = names.find(|copy| !Path::new(copy).exists()).expect("a free name");
        copy_database(&path, &copy).ok()?;
        path = copy;
    }
    let options = options(mode, force_encryption);
    Postbox::open_observed(&path, options, Rc::<Fixtures>::default(), fixtures::seed(), progress).ok()
}

#[derive(Default)]
pub struct Opened {
    clients: BTreeMap<String, Postbox>,
    edge: Option<Postbox>,
}

fn message_id(number: &Value) -> MessageId {
    MessageId { peer: PENDING_PEER, namespace: 0, id: int(number) }
}

fn send_state(message: &StoredMessage) -> Vec<Value> {
    let has = |flag| json!(message.flags & flag != 0);
    vec![json!(message.index.timestamp), has(flags::UNSENT), has(flags::SENDING), has(flags::FAILED)]
}

fn step(tx: &mut Transaction, a: &Value) -> Option<Value> {
    match text(&a[0]) {
        "get" => return Some(json!(tx.preferences_entry(&key(&a[1])).map(|value| hex(&value)))),
        "put" => tx.set_preferences_entry(key(&a[1]), a[2].as_str().map(|_| bytes(&a[2]))),
        "pending" => {
            let mut message = text_message(message_id(&a[1]), int(&a[2]), "startup fixture");
            message.data.flags = flags::UNSENT | flags::SENDING;
            tx.add_messages(vec![message]);
        }
        "message" => return Some(json!(tx.message(message_id(&a[1])).as_ref().map(send_state))),
        name => unsupported(name),
    }
    None
}

fn new_media_key() -> Option<MediaEncryptionKey> {
    Some(MediaEncryptionKey { id: 1, key: [7; 32] })
}

pub fn media_keys(directory: &str) -> Vec<Value> {
    let mut made = 0;
    let mut key = |postbox: &Postbox, creates: bool| {
        let key = postbox.media_encryption_key(|| {
            made += 1;
            creates.then_some(MediaEncryptionKey { id: u32::from(made), key: [made; 32] })
        });
        json!(key.map(|key| json!([key.id, hex(&key.key)])))
    };
    let open = |name| open(&format!("{directory}/{name}"), Mode::Owner, true, &mut Progress::default());
    let first = open("media-keys").expect("the owner opens");
    let mut reads: Vec<_> = [false, false, true, true, false].map(|creates| key(&first, creates)).into();
    drop(first);
    for (name, creates) in [("media-keys", false), ("other-media-keys", true)] {
        reads.push(key(&open(name).expect("the owner opens"), creates));
    }
    reads
}

fn whole(value: &f32) -> Value {
    if value.fract() == 0.0 {
        json!(*value as i64)
    } else {
        json!(value)
    }
}

fn edge_forward(forward: &StoredForward) -> Value {
    json!([
        forward.author.map(PeerId::to_i64),
        forward.source.map(PeerId::to_i64),
        forward.source_message.map(|id| id.id),
        forward.date,
        forward.signature,
        forward.psa_type,
        forward.flags
    ])
}

fn edge_message(tx: &Transaction, message: &StoredMessage) -> Value {
    let media = tx.tables().history.copy(message).media;
    let mut fields = send_state(message);
    fields.extend([
        json!(message.author.map(PeerId::to_i64)),
        json!(message.forward.as_ref().map(edge_forward)),
        media.iter().map(|media| value(media)).collect(),
    ]);
    Value::Array(fields)
}

fn badge(totals: &UnreadTotals) -> Value {
    let (all, unmuted) = (unread_sum(&totals.all, |tag| tag == TAG), unread_sum(&totals.unmuted, |tag| tag == TAG));
    json!([all.messages, all.chats, unmuted.messages, unmuted.chats])
}

fn edge_step(tx: &mut Transaction, a: &Value) -> Option<Value> {
    let peer = || PeerId::from_i64(long(&a[1]));
    let read = |incoming, count| {
        BTreeMap::from([(peer(), BTreeMap::from([(0, ReadState::ids(incoming, 0, 1, count, false))]))])
    };
    match text(&a[0]) {
        "peers" => {
            for id in &list(a)[1..] {
                let peer = PEER.object(&json!([id, id.to_string()]));
                tx.update_peer(PeerId::from_i64(long(id)), |_| Some(peer));
            }
        }
        "pending" => {
            let mut message = text_message(message_id(&a[1]), int(&a[2]), "pending fixture");
            let source = PeerId { id: 52, ..PENDING_PEER };
            message.data.flags = flags::UNSENT | flags::SENDING;
            message.data.author = Some(PeerId { id: 53, ..PENDING_PEER });
            message.data.forward = a[3].as_bool().filter(|is_forwarded| *is_forwarded).map(|_| StoredForward {
                author: Some(PeerId { id: 51, ..PENDING_PEER }),
                source: Some(source),
                source_message: Some(MessageId { peer: source, namespace: 0, id: 900 }),
                date: 7,
                signature: Some("fixture signature".to_owned()),
                psa_type: Some("fixture PSA".to_owned()),
                flags: 1,
            });
            message.media = list(&a[4]).iter().map(|keeps_sending| PENDING_MEDIA.object(keeps_sending)).collect();
            tx.add_messages(vec![message]);
        }
        "message" => return Some(json!(tx.message(message_id(&a[1])).map(|message| edge_message(tx, &message)))),
        "unread-chat" => {
            let message = text_message(MessageId { peer: peer(), namespace: 0, id: 1 }, 10, "badge fixture");
            tx.add_messages(vec![message]);
            tx.set_chat_inclusion(peer(), ChatInclusion::Included { group: int(&a[2]), pin: None, minimum: None });
            tx.reset_read_states(&read(0, int(&a[3])));
        }
        "clear-badge" => {
            tx.tables().unread.set_totals(int(&a[1]), UnreadTotals::default(), &mut Default::default());
        }
        "mark-read" => tx.reset_read_states(&read(1, 0)),
        "badge" => return Some(badge(&tx.tables().unread.totals(int(&a[1])))),
        name => unsupported(name),
    }
    None
}

fn set_stale_badges(tx: &mut Transaction) {
    let tables = tx.tables();
    tables.history.metadata.set_needs_unread_reindex(true);
    for (group, messages) in [(0, 80), (1, 90)] {
        let count = UnreadCount { messages, chats: 8 };
        let counts = BTreeMap::from([(TAG, count)]);
        tables.unread.set_totals(group, UnreadTotals { all: counts.clone(), unmuted: counts }, &mut Default::default());
        tables.unread.set_summary(group, BTreeMap::from([(0, count)]), &mut Default::default());
    }
}

fn badge_state(tx: &mut Transaction) -> Vec<Value> {
    let tables = tx.tables();
    let group = |group| {
        let summary = tables.unread.summary(group).get(&0).copied().unwrap_or_default();
        json!([badge(&tables.unread.totals(group)), [summary.messages, summary.chats]])
    };
    vec![json!(tables.history.metadata.needs_unread_reindex()), group(0), group(1)]
}

impl Probe {
    fn stored(&self, name: &Value) -> String {
        format!("{}/open-fixtures/stores/{}", self.directory, text(name))
    }

    fn connect(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let path = self.stored(&op[2]);
        let mode = Mode::named(text(&op[4]));
        let mut progress = Progress::default();
        let Some(mut postbox) = open(&path, mode, true, &mut progress) else {
            return Ok(vec![json!("error"), progress.values().iter().map(whole).collect(), Value::Null]);
        };
        let creates_key = mode == Mode::Owner && op[6] == json!(true);
        let has_media_key = postbox.media_encryption_key(|| new_media_key().filter(|_| creates_key)).is_some();
        postbox.prepare(mode.is_main(), int(&op[5]))?;
        self.opened.clients.insert(text(&op[3]).to_owned(), postbox);
        Ok(vec![json!("open"), progress.values().iter().map(whole).collect(), json!(has_media_key)])
    }

    pub fn opened(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let database = || format!("{}/db", self.stored(&op[2]));
        match text(&op[1]) {
            "plain" => {
                let options = Options { encryption: None, ..options(Mode::Owner, true) };
                let (store, metadata) = store(&database(), options).expect("fixture store");
                metadata.set_user_version(25);
                store.set(PREFERENCES, &key(&json!("44")), &bytes(&json!("00ff10")));
            }
            "seed" => {
                let (store, metadata) = store(&database(), options(Mode::Owner, true)).expect("fixture store");
                if !op[3].is_null() {
                    metadata.set_user_version(int(&op[3]));
                }
                metadata.set_master_client_id(1234);
                for row in list(&op[4]) {
                    store.set(PREFERENCES, &key(&row[0]), &bytes(&row[1]));
                }
            }
            "inspect" => {
                let (store, metadata) = store(&database(), options(Mode::Reader, true)).expect("fixture store");
                let value = |name| json!(store.get(PREFERENCES, &key(name)).map(|value| hex(&value)));
                return Ok(vec![
                    json!(metadata.user_version()),
                    json!(metadata.master_client_id()),
                    json!(metadata.message_counters_converted()),
                    json!(metadata.media_encryption_key().is_some()),
                    list(&op[3]).iter().map(value).collect(),
                ]);
            }
            "files" => {
                let path = self.stored(&op[2]);
                let exists = |suffix| json!(Path::new(&format!("{path}{suffix}")).exists());
                return Ok(["", "/db", "/db/db_sqlite"].map(exists).to_vec());
            }
            "connect" => return self.connect(op),
            "disconnect" => op[2..].iter().for_each(|name| {
                self.opened.clients.remove(text(name));
            }),
            "tx" => {
                let client = self.opened.clients.get_mut(text(&op[2])).expect("open client");
                return client.transaction(|tx| op[3..].iter().filter_map(|a| step(tx, a)).collect());
            }
            name => unsupported(name),
        }
        Ok(Vec::new())
    }

    fn open_edge(&self, is_temporary: bool, use_caches: bool) -> Result<Postbox, Error> {
        let options = Options { is_temporary, use_caches, ..main_options(!is_temporary) };
        let seed = Seed { chat_namespaces: [0].into(), ..Seed::default() };
        let host = Fixtures { counter_tags: TAG, ..Fixtures::default() };
        Postbox::open(&format!("{}/openedge", self.directory), options, Rc::new(host), seed)
    }

    pub fn open_edges(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "connect" => {
                let is_set = |flag: &Value| flag.as_bool().expect("flag");
                let mut postbox = self.open_edge(is_set(&op[3]), is_set(&op[4]))?;
                postbox.prepare(true, int(&op[2]))?;
                self.opened.edge = Some(postbox);
            }
            "disconnect" => self.opened.edge = None,
            "reindex-fixture" => self.open_edge(true, false)?.transaction(set_stale_badges)?,
            "reindex-state" => return self.open_edge(true, false)?.transaction(badge_state),
            "tx" => {
                let postbox = self.opened.edge.as_mut().expect("open client");
                return postbox.transaction(|tx| op[2..].iter().filter_map(|a| edge_step(tx, a)).collect());
            }
            name => unsupported(name),
        }
        Ok(Vec::new())
    }
}
