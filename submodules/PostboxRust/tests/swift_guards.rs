use std::{
    env, fs,
    path::PathBuf,
    process::{Command, Stdio},
    time::Duration,
};
use wait_timeout::ChildExt;

fn expect_guard(name: &str, source: &str, line: usize, diagnostic: &str) {
    let root = tempfile::tempdir().unwrap();
    let error = root.path().join("error");
    fs::create_dir(root.path().join("db")).unwrap();
    let profiles = env::var_os("POSTBOX_PROFILES").map(PathBuf::from);
    let mut probe = Command::new(env::var_os("POSTBOX_SWIFT").unwrap());
    probe.env("SWIFT_BACKTRACE", "enable=no");
    if let Some(folder) = &profiles {
        probe.env("LLVM_PROFILE_FILE", folder.join("%p-%m%c.profraw"));
    } else {
        probe.env("LLVM_PROFILE_FILE", "/dev/null");
    }
    if source.starts_with("AdaptedPostbox") || source == "Coding.swift" {
        probe.args(["coding-guard", name]);
    } else {
        probe
            .arg(root.path().join("db"))
            .arg("create")
            .env("POSTBOX_STORE_GUARD", name);
        if matches!(name, "database_busy" | "database_rollback") {
            probe.env("POSTBOX_PROBE_STRICT_TRANSACTIONS", "1");
        }
    }
    let mut child = probe
        .current_dir(root.path())
        .stdin(Stdio::null())
        .stderr(fs::File::create(&error).unwrap())
        .spawn()
        .unwrap();
    let status = child
        .wait_timeout(Duration::from_secs(30))
        .unwrap()
        .unwrap_or_else(|| {
            let _ = child.kill();
            let _ = child.wait();
            panic!("guard timed out: {name}");
        });
    let message = fs::read_to_string(error).unwrap();
    assert!(status.code().is_none(), "{status}: {message}");
    let expected = format!("Postbox/{source}:{line}: {diagnostic}");
    assert!(
        message.lines().any(|text| text == expected),
        "expected {expected}, received {message}"
    );
    if name == "database_empty_reopen" {
        let db = root.path().join("db/database-guard");
        assert_eq!(fs::read(db.join("db_sqlite/sentinel")).unwrap(), [7, 9]);
        assert_eq!(db.join("db_sqlite.empty").metadata().unwrap().len(), 0);
    }
    if name.starts_with("database_moved_") {
        let db = root.path().join("db");
        let before = fs::read(db.join("database-guard-before")).unwrap();
        let after = fs::read(db.join("database-guard-after")).unwrap();
        assert!(!before.is_empty() && !after.is_empty());
        assert_ne!(before, after);
        assert_eq!(
            fs::read(db.join("database-guard-parked/db_sqlite")).unwrap(),
            before
        );
        assert_eq!(
            fs::read(db.join("database-guard/db_sqlite")).unwrap(),
            after
        );
    }
    if name.starts_with("database_rotation_") {
        let directory = root.path().join("db/database-guard");
        let original = fs::read(directory.join("db_sqlite.snapshot")).unwrap();
        assert!(!original.is_empty());
        assert_eq!(
            fs::read(directory.join("db_sqlite.rotated")).unwrap(),
            original
        );
        let current = directory.join("db_sqlite");
        match name {
            "database_rotation_directory" => assert!(current.is_dir()),
            "database_rotation_invalid" => assert_eq!(fs::read(current).unwrap(), vec![0x31; 4096]),
            "database_rotation_locked" => assert!(current.metadata().unwrap().len() > 0),
            _ => unreachable!(),
        }
    }
    if let Some(folder) = profiles {
        fs::write(folder.join(format!("{}.completed", child.id())), expected).unwrap();
    }
}

macro_rules! guards {
    (@text) => { "Fatal error" };
    (@text $text:literal) => { $text };
    ($($name:ident => ($source:literal, $line:literal $(, $text:literal)?),)*) => {
        $(#[test]
        #[ignore = "isolated Swift precondition check"]
        fn $name() {
            expect_guard(stringify!($name), $source, $line, guards!(@text $($text)?));
        })*
    };
}

guards! {
    duplicate_type => ("Coding.swift", 55, "Fatal error: Encodable type hash collision for FixturePeer"),
    duplicate_hash => ("Coding.swift", 62, "Fatal error: Encodable type hash collision for 731"),
    encode_nil => ("AdaptedPostboxSingleValueEncodingContainer.swift", 17),
    decode_nil => ("AdaptedPostboxSingleValueDecodingContainer.swift", 18),
    encode_bool => ("AdaptedPostboxSingleValueEncodingContainer.swift", 21),
    decode_bool => ("AdaptedPostboxSingleValueDecodingContainer.swift", 22),
    encode_string => ("AdaptedPostboxSingleValueEncodingContainer.swift", 25),
    decode_string => ("AdaptedPostboxSingleValueDecodingContainer.swift", 26),
    encode_double => ("AdaptedPostboxSingleValueEncodingContainer.swift", 29),
    decode_double => ("AdaptedPostboxSingleValueDecodingContainer.swift", 30),
    encode_float => ("AdaptedPostboxSingleValueEncodingContainer.swift", 33),
    decode_float => ("AdaptedPostboxSingleValueDecodingContainer.swift", 34),
    encode_int => ("AdaptedPostboxSingleValueEncodingContainer.swift", 37),
    decode_int => ("AdaptedPostboxSingleValueDecodingContainer.swift", 38),
    encode_int8 => ("AdaptedPostboxSingleValueEncodingContainer.swift", 41),
    decode_int8 => ("AdaptedPostboxSingleValueDecodingContainer.swift", 42),
    encode_int16 => ("AdaptedPostboxSingleValueEncodingContainer.swift", 45),
    decode_int16 => ("AdaptedPostboxSingleValueDecodingContainer.swift", 46),
    encode_int32 => ("AdaptedPostboxSingleValueEncodingContainer.swift", 49),
    decode_int32 => ("AdaptedPostboxSingleValueDecodingContainer.swift", 50),
    encode_int64 => ("AdaptedPostboxSingleValueEncodingContainer.swift", 53),
    decode_int64 => ("AdaptedPostboxSingleValueDecodingContainer.swift", 54),
    encode_uint => ("AdaptedPostboxSingleValueEncodingContainer.swift", 57),
    decode_uint => ("AdaptedPostboxSingleValueDecodingContainer.swift", 58),
    encode_uint8 => ("AdaptedPostboxSingleValueEncodingContainer.swift", 61),
    decode_uint8 => ("AdaptedPostboxSingleValueDecodingContainer.swift", 62),
    encode_uint16 => ("AdaptedPostboxSingleValueEncodingContainer.swift", 65),
    decode_uint16 => ("AdaptedPostboxSingleValueDecodingContainer.swift", 66),
    encode_uint32 => ("AdaptedPostboxSingleValueEncodingContainer.swift", 69),
    decode_uint32 => ("AdaptedPostboxSingleValueDecodingContainer.swift", 70),
    encode_uint64 => ("AdaptedPostboxSingleValueEncodingContainer.swift", 73),
    decode_uint64 => ("AdaptedPostboxSingleValueDecodingContainer.swift", 74),
    encode_generic => ("AdaptedPostboxSingleValueEncodingContainer.swift", 77),
    decode_generic => ("AdaptedPostboxSingleValueDecodingContainer.swift", 78),
    scalar_data => ("AdaptedPostboxSingleValueEncodingContainer.swift", 83),
    raw_encode => ("AdaptedPostboxEncoder.swift", 15),
    scalar_encoder => ("AdaptedPostboxEncoder.swift", 94),
    raw_decode => ("AdaptedPostboxDecoder.swift", 24),
    scalar_decoder => ("AdaptedPostboxDecoder.swift", 181),
    field_array => ("AdaptedPostboxKeyedEncodingContainer.swift", 97),
    field_object => ("AdaptedPostboxKeyedEncodingContainer.swift", 101),
    object_super_encoder => ("AdaptedPostboxKeyedEncodingContainer.swift", 105),
    field_super_encoder => ("AdaptedPostboxKeyedEncodingContainer.swift", 109),
    all_fields => ("AdaptedPostboxKeyedDecodingContainer.swift", 25),
    read_field_array => ("AdaptedPostboxKeyedDecodingContainer.swift", 118),
    read_field_object => ("AdaptedPostboxKeyedDecodingContainer.swift", 122),
    object_super_decoder => ("AdaptedPostboxKeyedDecodingContainer.swift", 126),
    field_super_decoder => ("AdaptedPostboxKeyedDecodingContainer.swift", 130),
    array_nil => ("AdaptedPostboxUnkeyedEncodingContainer.swift", 111),
    array_object => ("AdaptedPostboxUnkeyedEncodingContainer.swift", 164),
    array_array => ("AdaptedPostboxUnkeyedEncodingContainer.swift", 168),
    array_super_encoder => ("AdaptedPostboxUnkeyedEncodingContainer.swift", 172),
    array_data => ("AdaptedPostboxUnkeyedEncodingContainer.swift", 184),
    read_array_nil => ("AdaptedPostboxUnkeyedDecodingContainer.swift", 77),
    read_array_array => ("AdaptedPostboxUnkeyedDecodingContainer.swift", 171),
    read_array_object => ("AdaptedPostboxUnkeyedDecodingContainer.swift", 175),
    array_super_decoder => ("AdaptedPostboxUnkeyedDecodingContainer.swift", 179),
    raw_array => ("AdaptedPostboxDecoder.swift", 40),
    object_as_array => ("AdaptedPostboxDecoder.swift", 125),
    unbounded_integer => ("AdaptedPostboxKeyedEncodingContainer.swift", 79),
    wrong_binary_type => ("AdaptedPostboxUnkeyedDecodingContainer.swift", 89),
    binary_as_object => ("AdaptedPostboxUnkeyedDecodingContainer.swift", 128),
    mixed_array => ("AdaptedPostboxUnkeyedEncodingContainer.swift", 103),
}

include!("guards/collection.rs");

include!("guards/database.rs");

include!("guards/migration.rs");

include!("guards/history.rs");

include!("guards/peer.rs");

include!("guards/read.rs");

include!("guards/story.rs");

include!("guards/chat.rs");

include!("guards/window.rs");

include!("guards/index.rs");

include!("guards/media.rs");

include!("guards/phase1_media.rs");

include!("guards/phase1_storage.rs");

include!("guards/phase1_chat_tx.rs");

include!("guards/phase1_hist_mig.rs");

#[path = "guards/current_bugs.rs"]
mod current_bugs;
