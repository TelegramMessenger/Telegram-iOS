use crate::coding::{Cursor, Damage};
use crate::ids::{MediaId, MessageId, MessageIndex, PeerId};

type Read<T> = Result<T, Damage>;

const UNIQUE_ID: u8 = 1;
const GLOBAL_TAGS: u8 = 1 << 1;
const GROUPING_KEY: u8 = 1 << 2;
const GROUP_STABLE_ID: u8 = 1 << 3;
const LOCAL_TAGS: u8 = 1 << 4;
const THREAD: u8 = 1 << 5;

const FORWARDED: u8 = 1;
const SOURCE: u8 = 1 << 1;
const SOURCE_MESSAGE: u8 = 1 << 2;
const SIGNATURE: u8 = 1 << 3;
const PSA_TYPE: u8 = 1 << 4;
const FORWARD_FLAGS: u8 = 1 << 5;

const BYTE_ORDER_MARK: char = '\u{feff}';

pub const KNOWN_FLAGS: u32 = 0xff7;

pub fn single_tags(tags: u32) -> impl Iterator<Item = u32> {
    (0..31).map(|place| 1 << place).filter(move |tag| tags & tag != 0)
}

#[derive(Clone, PartialEq, Eq, Debug, Default)]
pub struct StoredMessage {
    pub index: MessageIndex,
    pub stable_id: u32,
    pub stable_version: u32,
    pub unique_id: Option<i64>,
    pub global_tags: u32,
    pub grouping_key: Option<i64>,
    pub group_stable_id: Option<u32>,
    pub local_tags: u32,
    pub thread: Option<i64>,
    pub flags: u32,
    pub tags: u32,
    pub forward: Option<StoredForward>,
    pub author: Option<PeerId>,
    pub text: String,
    pub attributes: Vec<Vec<u8>>,
    pub embedded_media: Vec<Vec<u8>>,
    pub referenced_media: Vec<MediaId>,
    pub custom_tags: Vec<Vec<u8>>,
}

#[derive(Clone, PartialEq, Eq, Debug, Default)]
pub struct StoredForward {
    pub author: Option<PeerId>,
    pub date: i32,
    pub source: Option<PeerId>,
    pub source_message: Option<MessageId>,
    pub signature: Option<String>,
    pub psa_type: Option<String>,
    pub flags: i32,
}

pub fn decode(index: MessageIndex, data: &[u8]) -> Option<StoredMessage> {
    read(index, &mut Cursor::new(data)).ok()
}

pub fn decode_authors(data: &[u8]) -> Option<(Option<PeerId>, Option<PeerId>)> {
    let message = read_start(MessageIndex::default(), &mut Cursor::new(data)).ok()?;
    Some((message.author, message.forward.and_then(|forward| forward.author)))
}

pub fn encode(message: &StoredMessage) -> Vec<u8> {
    let mut output = vec![0];
    output.extend(message.stable_id.to_le_bytes());
    output.extend(message.stable_version.to_le_bytes());
    output.push(
        flag(UNIQUE_ID, message.unique_id.is_some())
            | flag(GLOBAL_TAGS, message.global_tags != 0)
            | flag(GROUPING_KEY, message.grouping_key.is_some())
            | flag(GROUP_STABLE_ID, message.group_stable_id.is_some())
            | flag(LOCAL_TAGS, message.local_tags != 0)
            | flag(THREAD, message.thread.is_some()),
    );
    output.extend(message.unique_id.iter().flat_map(|id| id.to_le_bytes()));
    write_tags(&mut output, message.global_tags);
    output.extend(message.grouping_key.iter().flat_map(|key| key.to_le_bytes()));
    output.extend(message.group_stable_id.iter().flat_map(|id| id.to_le_bytes()));
    write_tags(&mut output, message.local_tags);
    output.extend(message.thread.iter().flat_map(|thread| thread.to_le_bytes()));
    output.extend(message.flags.to_le_bytes());
    output.extend(message.tags.to_le_bytes());
    match &message.forward {
        Some(forward) => write_forward(&mut output, forward),
        None => output.push(0),
    }
    output.push(message.author.is_some().into());
    output.extend(message.author.iter().flat_map(|author| author.to_i64().to_le_bytes()));
    write_sized(&mut output, message.text.as_bytes());
    write_list(&mut output, &message.attributes);
    write_list(&mut output, &message.embedded_media);
    write_length(&mut output, message.referenced_media.len());
    output.extend(message.referenced_media.iter().flat_map(|id| id.to_bytes()));
    write_list(&mut output, &message.custom_tags);
    output
}

fn read(index: MessageIndex, cursor: &mut Cursor) -> Read<StoredMessage> {
    let message = read_start(index, cursor)?;
    Ok(StoredMessage {
        text: std::str::from_utf8(cursor.sized()?).unwrap_or_default().into(),
        attributes: read_list(cursor)?,
        embedded_media: read_list(cursor)?,
        referenced_media: cursor.numbers()?.iter().map(MediaId::from_bytes).collect(),
        custom_tags: if cursor.rest()?.is_empty() { Vec::new() } else { read_list(cursor)? },
        ..message
    })
}

fn read_start(index: MessageIndex, cursor: &mut Cursor) -> Read<StoredMessage> {
    if cursor.array()? != [0] {
        return Err(Damage::UnknownType);
    }
    let (stable_id, stable_version) = (cursor.u32()?, cursor.u32()?);
    let [parts] = cursor.array()?;
    let has = |part: u8| parts & part != 0;
    Ok(StoredMessage {
        index,
        stable_id,
        stable_version,
        unique_id: has(UNIQUE_ID).then(|| cursor.i64()).transpose()?,
        global_tags: if has(GLOBAL_TAGS) { cursor.u32()? } else { 0 },
        grouping_key: has(GROUPING_KEY).then(|| cursor.i64()).transpose()?,
        group_stable_id: has(GROUP_STABLE_ID).then(|| cursor.u32()).transpose()?,
        local_tags: if has(LOCAL_TAGS) { cursor.u32()? } else { 0 },
        thread: has(THREAD).then(|| cursor.i64()).transpose()?,
        flags: cursor.u32()?,
        tags: cursor.u32()?,
        forward: read_forward(cursor)?,
        author: if cursor.array()? == [1] { Some(PeerId::from_i64(cursor.i64()?)) } else { None },
        ..StoredMessage::default()
    })
}

fn read_forward(cursor: &mut Cursor) -> Read<Option<StoredForward>> {
    let [parts] = cursor.array()?;
    if parts == 0 {
        return Ok(None);
    }
    let has = |part: u8| parts & part != 0;
    let author = cursor.i64()?;
    Ok(Some(StoredForward {
        author: (author != 0).then(|| PeerId::from_i64(author)),
        date: cursor.i32()?,
        source: has(SOURCE).then(|| cursor.i64()).transpose()?.map(PeerId::from_i64),
        source_message: has(SOURCE_MESSAGE).then(|| cursor.array()).transpose()?.as_ref().map(MessageId::from_bytes),
        signature: if has(SIGNATURE) { label(cursor.sized()?) } else { None },
        psa_type: if has(PSA_TYPE) { label(cursor.sized()?) } else { None },
        flags: if has(FORWARD_FLAGS) { cursor.i32()? } else { 0 },
    }))
}

fn write_forward(output: &mut Vec<u8>, forward: &StoredForward) {
    output.push(
        FORWARDED
            | flag(SOURCE, forward.source.is_some())
            | flag(SOURCE_MESSAGE, forward.source_message.is_some())
            | flag(SIGNATURE, forward.signature.is_some())
            | flag(PSA_TYPE, forward.psa_type.is_some())
            | flag(FORWARD_FLAGS, forward.flags != 0),
    );
    output.extend(forward.author.map_or(0, PeerId::to_i64).to_le_bytes());
    output.extend(forward.date.to_le_bytes());
    output.extend(forward.source.iter().flat_map(|source| source.to_i64().to_le_bytes()));
    output.extend(forward.source_message.iter().flat_map(|message| message.to_bytes()));
    for text in [&forward.signature, &forward.psa_type].into_iter().flatten() {
        write_sized(output, text.as_bytes());
    }
    write_tags(output, forward.flags as u32);
}

fn read_list(cursor: &mut Cursor) -> Read<Vec<Vec<u8>>> {
    Ok(cursor.coded_byte_arrays()?.into_iter().map(Vec::from).collect())
}

fn write_list(output: &mut Vec<u8>, items: &[Vec<u8>]) {
    write_length(output, items.len());
    items.iter().for_each(|item| write_sized(output, item));
}

fn label(data: &[u8]) -> Option<String> {
    let text = std::str::from_utf8(data).ok()?;
    Some(text.strip_prefix(BYTE_ORDER_MARK).unwrap_or(text).into())
}

fn flag(flag: u8, is_set: bool) -> u8 {
    if is_set {
        flag
    } else {
        0
    }
}

fn write_tags(output: &mut Vec<u8>, tags: u32) {
    if tags != 0 {
        output.extend(tags.to_le_bytes());
    }
}

fn write_length(output: &mut Vec<u8>, length: usize) {
    output.extend(i32::try_from(length).expect("longer than a record can be").to_le_bytes());
}

fn write_sized(output: &mut Vec<u8>, data: &[u8]) {
    write_length(output, data.len());
    output.extend(data);
}
