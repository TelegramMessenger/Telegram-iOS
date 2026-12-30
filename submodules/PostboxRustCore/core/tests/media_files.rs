use std::sync::{Arc, Barrier};
use std::{env, fs, process, thread};

use postbox_core::media_files::{MediaEncryption, Opened};
use postbox_core::metadata::MediaEncryptionKey;

#[test]
fn two_writes_of_one_file_at_the_same_time_leave_a_whole_file() {
    let folder = env::temp_dir().join(format!("postbox-two-writes-{}", process::id()));
    fs::create_dir_all(&folder).unwrap();
    let media = MediaEncryption::new(folder.join("configured"));
    let data = vec![7; 60_000];
    for encrypts in [false, true] {
        media.set_key_provider(encrypts.then(|| Arc::new(|| Some(MediaEncryptionKey { id: 1, key: [1; 32] })) as _));
        media.set_encrypts_writes(encrypts);
        for round in 0..200 {
            let path = folder.join(format!("{encrypts}-{round}"));
            let path = path.to_str().unwrap();
            let start = Barrier::new(2);
            let write = || {
                start.wait();
                media.write(data.clone(), path).unwrap();
                let Opened::Reader(reader) = media.open(path) else { panic!("no file") };
                assert_eq!(reader.is_encrypted(), encrypts);
                assert!(reader.read_all().as_ref() == Some(&data));
            };
            thread::scope(|scope| [scope.spawn(write), scope.spawn(write)].map(|thread| thread.join().unwrap()));
        }
    }
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 401);
    fs::remove_dir_all(folder).unwrap();
}

#[test]
fn two_encrypted_copies_at_the_same_time_leave_a_whole_file() {
    let folder = env::temp_dir().join(format!("postbox-two-copies-{}", process::id()));
    fs::create_dir_all(&folder).unwrap();
    let media = MediaEncryption::new(folder.join("configured"));
    media.set_key_provider(Some(Arc::new(|| Some(MediaEncryptionKey { id: 1, key: [1; 32] }))));
    media.set_encrypts_writes(true);
    let source = folder.join("source");
    let source = source.to_str().unwrap();
    let data = vec![7; 3 << 20];
    fs::write(source, &data).unwrap();
    for round in 0..20 {
        let path = folder.join(round.to_string());
        let path = path.to_str().unwrap();
        let start = Barrier::new(2);
        let copy = || {
            start.wait();
            media.copy_in(source, path).unwrap();
        };
        thread::scope(|scope| [scope.spawn(copy), scope.spawn(copy)].map(|thread| thread.join().unwrap()));
        let Opened::Reader(reader) = media.open(path) else { panic!("no file") };
        assert!(reader.read_all().as_ref() == Some(&data));
    }
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 22);
    fs::remove_dir_all(folder).unwrap();
}
