use std::fs::{self, OpenOptions};
use std::io;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

use postbox_core::media_cipher::{has_signature, Keystream, Marker, MediaCipher, HEADER_LENGTH};
use postbox_core::media_files::{
    encrypt_file, migration_watermark, write_encrypted, write_marker, write_migration_watermark, KeyProvider,
    MediaEncryption, MediaReader, Opened, MIGRATED_MARKER_NAME,
};
use postbox_core::media_map::MediaMap;
use postbox_core::metadata::MediaEncryptionKey;
use serde_json::{json, Value};

use crate::keys::file_format;
use crate::system::remove_folder;
use crate::{bytes, hex, list, long, text, unsupported};
use crate::{media_cleanup, media_index, migration, table_formats};

fn count(value: &Value) -> usize {
    value.as_u64().expect("count") as usize
}

fn number(value: &Value) -> u32 {
    value.as_u64().and_then(|value| u32::try_from(value).ok()).expect("32-bit number")
}

pub fn payload(count: usize, seed: u32) -> Vec<u8> {
    let step = |state: &mut u32| {
        *state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        Some((*state >> 24) as u8)
    };
    std::iter::repeat_n((), count).scan(seed, |state, ()| step(state)).collect()
}

pub fn storage(key: Option<MediaEncryptionKey>) -> MediaEncryption {
    let storage = MediaEncryption::default();
    storage.set_key_provider(Some(Arc::new(move || key.clone())));
    storage.set_encrypts_writes(true);
    storage
}

fn write_cipher(storage: &MediaEncryption) -> Arc<MediaCipher> {
    storage.write_cipher().expect("write cipher")
}

fn reader(storage: &MediaEncryption, path: &str) -> MediaReader {
    match storage.open(path) {
        Opened::Reader(reader) => reader,
        Opened::Missing | Opened::Unavailable => panic!("no reader for {path}"),
    }
}

fn all(reader: &MediaReader) -> Value {
    json!(reader.read_all().map(|data| hex(&data)))
}

pub fn observe(storage: &MediaEncryption, path: &str, ranges: Option<&Value>) -> Vec<Value> {
    let reader = match storage.open(path) {
        Opened::Missing => return vec![json!("missing")],
        Opened::Unavailable => return vec![json!("unavailable")],
        Opened::Reader(reader) => reader,
    };
    let part = |range: &Value| hex(&reader.read_padded(long(&range[0]), count(&range[1])));
    let content = ranges.map_or_else(|| all(&reader), |ranges| list(ranges).iter().map(part).collect());
    let format = if reader.is_encrypted() { "encrypted" } else { "plain" };
    let size = fs::metadata(path).map(|metadata| metadata.len()).ok();
    vec![json!(format), json!(reader.content_size()), json!(size), content]
}

pub fn encryption(directory: &str, op: &[Value]) -> Vec<Value> {
    let action = text(&op[1]);
    if action == "migration" {
        return migration::stages(directory, op);
    }
    let folder = format!("{directory}/encryption-probe/files");
    fs::create_dir_all(&folder).expect("folder");
    let path = format!("{folder}/{}", hex(text(&op[2]).as_bytes()));
    let key = MediaEncryptionKey { id: 5, key: std::array::from_fn(|index| index as u8 * 3 + 1) };
    let storage = storage((action != "locked").then_some(key));
    match action {
        "write" => {
            let atomic = op[4].as_bool().expect("atomic");
            vec![json!(write_encrypted(bytes(&op[3]), &path, &write_cipher(&storage), atomic).is_ok())]
        }
        "stream" => {
            let source = format!("{path}.source");
            fs::write(&source, payload(count(&op[3]), number(&op[4]))).expect("source");
            let written = encrypt_file(&source, &path, &write_cipher(&storage)).is_ok();
            fs::remove_file(&source).expect("source");
            vec![json!(written), json!(Path::new(&format!("{path}.mbtmp")).exists())]
        }
        "read" | "locked" => observe(&storage, &path, op.get(3)),
        "export" => {
            let output = format!("{path}.export");
            let exported = storage.decrypt_file(&path, &output).is_ok();
            let content = fs::read(&output).ok().map(|data| hex(&data));
            let _ = fs::remove_file(&output);
            vec![json!(exported), json!(content)]
        }
        name => unsupported(name),
    }
}

const KEY: MediaEncryptionKey = MediaEncryptionKey { id: 51, key: [18; 32] };
const PREVIOUS_KEY: MediaEncryptionKey = MediaEncryptionKey { id: 50, key: [17; 32] };

fn copy_errors(root: &str) -> Vec<Value> {
    let storage = storage(Some(KEY));
    let cipher = &write_cipher(&storage);
    let path = |name: &str| format!("{root}/{name}");
    let [plain, sealed, missing, blocked] = ["plain", "sealed", "absent/item", "blocked"].map(path);
    let [staging, destination, empty, empty_sealed] = ["staging", "destination", "empty", "empty-sealed"].map(path);
    let data = vec![0xaa, 0xbb, 0xcc];
    fs::write(&plain, &data).expect("plain file");
    fs::write(&empty, []).expect("empty file");
    fs::create_dir(&blocked).expect("folder");
    fs::create_dir(format!("{staging}.mbtmp")).expect("folder");
    fs::write(format!("{blocked}/sentinel"), [1]).expect("file");
    let initial = write_encrypted(data.clone(), &sealed, cipher, true).is_ok();
    let encrypted = [
        write_encrypted(data, &missing, cipher, true),
        encrypt_file(&missing, &destination, cipher),
        encrypt_file(&plain, &staging, cipher),
        encrypt_file(&blocked, &destination, cipher),
        encrypt_file(&plain, &blocked, cipher),
    ];
    let decrypted = [(&missing, &destination), (&sealed, &blocked), (&blocked, &destination)]
        .map(|(source, destination)| storage.decrypt_file(source, destination).is_ok());
    let left = [
        destination.clone(),
        format!("{destination}.mbtmp"),
        format!("{blocked}.mbtmp"),
        staging.clone(),
        format!("{staging}.mbtmp"),
    ]
    .map(|path| Path::new(&path).exists());
    let code = |copied: io::Result<()>| copied.map_or_else(|error| error.raw_os_error(), |()| Some(0));
    let plain_reader = reader(&storage, &plain);
    let copies = [
        code(plain_reader.copy_plain_file(&plain)),
        code(plain_reader.copy_plain_file(&missing)),
        code(reader(&storage, &sealed).copy_plain_file(&destination)),
    ];
    let sentinel = fs::read(format!("{blocked}/sentinel")).ok().map(|data| hex(&data));
    let empty_written = encrypt_file(&empty, &empty_sealed, cipher).is_ok();
    vec![
        json!(initial),
        json!(encrypted.map(|result| result.is_ok())),
        json!(decrypted),
        json!(left),
        json!(copies),
        json!(sentinel),
        json!(empty_written),
        json!(storage.content_size(&empty_sealed)),
    ]
}

fn read_edges(root: &str) -> Vec<Value> {
    let storage = storage(Some(KEY));
    let cipher = write_cipher(&storage);
    let paths = ["plain", "long-plain", "sealed", "interrupted"].map(|name| format!("{root}/{name}"));
    let [plain, long_plain, sealed, interrupted] = &paths;
    let data = vec![0x11, 0x22, 0x33, 0x44];
    fs::write(plain, &data).expect("plain file");
    fs::write(long_plain, [0x65; 86]).expect("long file");
    let written = write_encrypted(data.clone(), sealed, &cipher, true).is_ok();
    fs::write(interrupted, &fs::read(sealed).expect("sealed file")[..20]).expect("interrupted file");
    let (plain_reader, sealed_reader) = (reader(&storage, plain), reader(&storage, sealed));
    let sizes = paths.each_ref().map(|path| storage.content_size(path));
    let padded =
        [&plain_reader, &sealed_reader].map(|reader| [-1, 2, 4].map(|offset| hex(&reader.read_padded(offset, 5))));
    let is_unavailable = matches!(storage.open(interrupted), Opened::Unavailable);
    OpenOptions::new().write(true).open(plain).and_then(|file| file.set_len(2)).expect("plain file");
    let (header, keystream) = cipher.new_header();
    let mut later_version = header;
    later_version[8] = 255;
    let mut unchanged = data;
    let applied = keystream.apply(&mut unchanged, -1);
    vec![
        json!(written),
        json!(sizes),
        json!(padded),
        json!(is_unavailable),
        all(&plain_reader),
        json!(MediaEncryptionKey::new(51, &[]).is_none()),
        json!(has_signature(&[])),
        json!(cipher.keystream(&[]).is_some()),
        json!(cipher.keystream(&later_version).is_some()),
        json!(applied),
        json!(hex(&unchanged)),
    ]
}

fn markers(root: &str) -> Vec<Value> {
    let marker = format!("{root}/{MIGRATED_MARKER_NAME}");
    let cipher = MediaCipher::new(&KEY);
    let previous = MediaCipher::new(&PREVIOUS_KEY);
    let other_key = MediaCipher::new(&MediaEncryptionKey { id: KEY.id, key: PREVIOUS_KEY.key });
    let watermark = || migration_watermark(root, &cipher, 4000);
    let missing = watermark();
    let written = write_migration_watermark(root, &cipher, 3000).is_ok();
    let values = [
        watermark(),
        migration_watermark(root, &cipher, 2999),
        migration_watermark(root, &previous, 4000),
        migration_watermark(root, &other_key, 4000),
    ];
    let valid = fs::read(&marker).expect("marker");
    let replaced = |bytes: &[u8]| {
        fs::write(&marker, bytes).expect("marker");
        watermark()
    };
    let truncated = replaced(&valid[..8]);
    let mut later = valid.clone();
    later[8] = 255;
    let later_version = replaced(&later);
    let unrelated = replaced(&cipher.marker(Marker::UnreadableScanned, 3000));
    let blocked = format!("{root}/blocked");
    fs::create_dir(&blocked).expect("folder");
    let failures = [&format!("{root}/absent/file"), &blocked].map(|path| write_marker(&valid, path).is_ok());

    let storage = Arc::new(MediaEncryption::default());
    let calls = Arc::new(AtomicUsize::new(0));
    let (changed, counted) = (Arc::downgrade(&storage), calls.clone());
    let second: KeyProvider = Arc::new(move || {
        counted.fetch_add(1, Ordering::Relaxed);
        Some(KEY)
    });
    storage.set_key_provider(Some(Arc::new(move || {
        changed.upgrade()?.set_key_provider(Some(second.clone()));
        Some(PREVIOUS_KEY)
    })));
    let ids = [(); 3].map(|()| storage.cipher().map(|cipher| cipher.key_id()));
    let provided = storage.key_provider().and_then(|provider| provider()).map(|key| key.id);
    vec![
        json!(missing),
        json!(written),
        json!(values),
        json!(truncated),
        json!(later_version),
        json!(unrelated),
        json!(failures),
        json!(Path::new(&format!("{blocked}.mbtmp")).exists()),
        json!([ids[0], ids[1], ids[2], provided]),
        json!(calls.load(Ordering::Relaxed)),
    ]
}

pub fn in_folder(directory: &str, name: &str, run: impl FnOnce(&str) -> Vec<Value>) -> Vec<Value> {
    let folder = format!("{directory}/{name}");
    fs::create_dir(&folder).expect("folder");
    let result = run(&folder);
    remove_folder(&folder);
    result
}

pub fn gaps(directory: &str, op: &[Value]) -> Vec<Value> {
    let run = match text(&op[1]) {
        "copy-errors" => copy_errors,
        "read-edges" => read_edges,
        "markers" => markers,
        "scan" => migration::scans,
        "busy" => migration::busy,
        "staging" => migration::staging,
        "partial-failures" => migration::partial_failures,
        "batches" => migration::batches,
        name => unsupported(name),
    };
    in_folder(directory, "file-gaps", run)
}

pub fn map(directory: &str, op: &[Value]) -> Vec<Value> {
    let path = format!("{directory}/probe.map");
    let mut map = MediaMap::default();
    let mut output = Vec::new();
    for action in &op[2..] {
        let range = || long(&action[1])..long(&action[2]);
        match text(&action[0]) {
            "fill" => map.fill(range()),
            "limit" => map.truncate(long(&action[1])),
            "progress" => map.set_progress(action[1].as_f64().expect("progress") as f32),
            "reset" => map.reset(),
            "contains" => output.push(json!(map.stored_part(range()).map(|part| [part.start, part.end]))),
            "state" => output.push(json!([map.stored_size(), map.truncated_at(), map.progress(), ranges(&map)])),
            "save" => map.write(&path).expect("map"),
            "load" => {
                let loaded = MediaMap::read(&path);
                output.push(json!(loaded.is_ok()));
                map = loaded.unwrap_or(map);
            }
            "damage" => {
                let mut data = fs::read(&path).expect("map");
                data[12] ^= 1;
                fs::write(&path, data).expect("map");
            }
            name => unsupported(name),
        }
    }
    output
}

fn ranges(map: &MediaMap) -> Vec<[i64; 2]> {
    map.ranges().iter().map(|range| [range.start, range.end]).collect()
}

fn reference_keystreams() -> Vec<Value> {
    let key = std::array::from_fn(|index| index as u8);
    let mut low_wraps = [0xff; 16];
    low_wraps[..8].fill(0x11);
    let data = payload(5000, 7);
    let applied = |keystream: &Keystream, start: usize, count: usize| {
        let mut part = data[start..start + count].to_vec();
        let applied = keystream.apply(&mut part, start as i64);
        (json!([applied, hex(&part)]), part)
    };
    let observed = |iv| {
        let keystream = Keystream::new(key, iv);
        let places = [(0, 5000), (1, 17), (15, 1), (16, 16), (31, 100), (4095, 905), (63, 1)];
        let samples = places.map(|(start, count)| applied(&keystream, start, count).0);
        let (whole, encrypted) = applied(&keystream, 0, data.len());
        let mut position = 0;
        let pieces = [3, 13, 16, 1, 700, 4267].map(|count| {
            position += count;
            applied(&keystream, position - count, count).0
        });
        let mut decrypted = encrypted[1234..4321].to_vec();
        let is_decrypted = keystream.apply(&mut decrypted, 1234);
        json!([samples, whole, pieces, [is_decrypted, hex(&decrypted)]])
    };
    [std::array::from_fn(|index| index as u8 * 13), low_wraps, [0xff; 16]].map(observed).to_vec()
}

fn header_layout() -> Vec<Value> {
    let cipher = |id, seed: usize| {
        let key = std::array::from_fn(|index| (index * 7 + seed) as u8);
        MediaCipher::new(&MediaEncryptionKey { id, key })
    };
    let own = cipher(0x0102_0304, 1);
    let ((header, _), (other_header, _)) = (own.new_header(), own.new_header());
    let damaged = [8, 12, 20, 40, 63].map(|index| {
        let mut damaged = header;
        damaged[index] ^= 1;
        own.keystream(&damaged).is_some()
    });
    vec![
        json!(header.len()),
        json!(hex(&header[..8])),
        json!(header[8]),
        json!(header[9]),
        json!(&header[10..12]),
        json!(&header[12..16]),
        json!(own.keystream(&header).is_some()),
        json!([hex(&header[16..32]), hex(&other_header[16..32])]),
        json!(cipher(0x0102_0304, 2).keystream(&header).is_some()),
        json!(cipher(7, 1).keystream(&header).is_some()),
        json!(damaged),
    ]
}

fn oversized_map(root: &str) -> Vec<Value> {
    let path = format!("{root}/sparse.meta");
    let count = 0x0800_0000_u32;
    fs::write(&path, [0x7bac_1487, 0, count].map(u32::to_le_bytes).concat()).expect("map");
    let length = 12 + 8 + u64::from(count) * 16;
    OpenOptions::new().write(true).open(&path).and_then(|file| file.set_len(length)).expect("map");
    vec![json!(MediaMap::read(&path).map_or("generic", |_| "ok"))]
}

pub fn cipher(directory: &str, op: &[Value]) -> Vec<Value> {
    match text(&op[1]) {
        "enc_keystream_ref" => reference_keystreams(),
        "enc_header_layout" => header_layout(),
        "cleanup_cancel" => media_cleanup::cancelled_eviction(directory),
        "filemap_einval" => in_folder(directory, "file-map", oversized_map),
        name => unsupported(name),
    }
}

fn key_and_cipher(op: &[Value]) -> (MediaEncryption, MediaCipher) {
    let key = MediaEncryptionKey::new(number(&op[2]), &bytes(&op[3])).expect("32 bytes");
    let cipher = MediaCipher::new(&key);
    (storage(Some(key)), cipher)
}

fn both_ways(root: &str, op: &[Value]) -> Vec<Value> {
    let (storage, cipher) = key_and_cipher(op);
    let plain = bytes(&op[5]);
    let mut encrypted = plain.clone();
    let applied = cipher.keystream(&bytes(&op[4])).map(|keystream| keystream.apply(&mut encrypted, 0));
    let [given, own] = ["given", "own"].map(|name| format!("{root}/{name}"));
    fs::write(&given, bytes(&op[6])).expect("file");
    let given = reader(&storage, &given);
    let written = write_encrypted(plain, &own, &cipher, true).is_ok();
    let raw = fs::read(&own).expect("file");
    vec![
        json!(hex(&encrypted)),
        json!(given.is_encrypted()),
        json!(given.content_size()),
        json!(hex(&given.read_all().unwrap_or_default())),
        json!(hex(&given.read_padded(long(&op[7]), count(&op[8])))),
        json!(hex(&raw[..HEADER_LENGTH])),
        json!(raw.len()),
        all(&reader(&storage, &own)),
        json!(applied),
        json!(written),
    ]
}

fn tampering(root: &str, op: &[Value]) -> Vec<Value> {
    let (storage, cipher) = key_and_cipher(op);
    let file = bytes(&op[4]);
    let path = format!("{root}/file");
    let write = |index: usize, flipped: u8| {
        let mut copy = file.clone();
        copy[index] ^= flipped;
        fs::write(&path, &copy).expect("file");
        copy
    };
    let headers = [0, 8, 9, 10, 12, 16, 24, 32, 63].map(|index| {
        let copy = write(index, 1);
        let opened = match storage.open(&path) {
            Opened::Missing => json!(["missing"]),
            Opened::Unavailable => json!(["unavailable"]),
            Opened::Reader(reader) => json!(["reader", reader.is_encrypted()]),
        };
        json!([cipher.keystream(&copy[..HEADER_LENGTH]).is_some(), opened])
    });
    let first_byte = |flipped| {
        write(HEADER_LENGTH, flipped);
        reader(&storage, &path).read_all().and_then(|data| data.first().copied())
    };
    let contents = [first_byte(0), first_byte(1)];
    let watermark = long(&op[5]);
    let migrated = cipher.marker(Marker::Migrated, watermark);
    let scanned = cipher.marker(Marker::UnreadableScanned, watermark);
    let read = |marker, mut bytes: [u8; 56], index: usize, flipped: u8| {
        bytes[index] ^= flipped;
        json!(cipher.watermark(marker, &bytes))
    };
    vec![
        json!(headers),
        json!(contents),
        json!(hex(&migrated)),
        json!(hex(&scanned)),
        read(Marker::Migrated, migrated, 0, 0),
        read(Marker::Migrated, migrated, 16, 1),
        read(Marker::Migrated, migrated, 55, 1),
        read(Marker::UnreadableScanned, scanned, 0, 0),
        read(Marker::UnreadableScanned, scanned, 24, 0x80),
        read(Marker::Migrated, scanned, 0, 0),
    ]
}

fn map_formats(root: &str, op: &[Value]) -> Vec<Value> {
    let path = format!("{root}/map");
    let written = |map: &MediaMap| {
        let _ = fs::remove_file(&path);
        map.write(&path).expect("map");
        json!(hex(&fs::read(&path).expect("map")))
    };
    let state =
        |map: &MediaMap| [json!(map.stored_size()), json!(map.truncated_at().unwrap_or(-1)), json!(ranges(map))];
    let read = |data: &Value| {
        fs::write(&path, bytes(data)).expect("map");
        MediaMap::read(&path)
    };
    let mut map = MediaMap::default();
    [0..100, 200..350, 1000..2048].into_iter().for_each(|range| map.fill(range));
    map.truncate(4096);
    let mut output = vec![written(&map)];
    output.extend(state(&MediaMap::read(&path).expect("map")));
    let mut endless = MediaMap::default();
    endless.fill(16..64);
    output.push(written(&endless));
    output.extend(state(&read(&op[2]).expect("map")));
    output.extend(state(&read(&op[3]).expect("map")));
    output.push(json!(read(&op[4]).is_err()));
    output
}

pub fn formats(directory: &str, op: &[Value]) -> Vec<Value> {
    let name = text(&op[1]);
    if let Some(format) = table_formats::of(name) {
        return in_folder(directory, "table-formats", |folder| format.run(folder));
    }
    if let Some(check) = file_format::check(name) {
        return in_folder(directory, "file-formats", check);
    }
    let run: fn(&str, &[Value]) -> Vec<Value> = match name {
        "mediabox_cipher_interop" => both_ways,
        "mediabox_cipher_tamper_and_markers" => tampering,
        "mediabox_filemap_formats" => map_formats,
        "storagebox_schema_and_rows" => |root, _| media_index::tables(root),
        name => unsupported(name),
    };
    in_folder(directory, "media-formats", |root| run(root, op))
}
