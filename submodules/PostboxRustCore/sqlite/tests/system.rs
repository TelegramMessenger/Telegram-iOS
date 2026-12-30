use postbox_sqlite::crypto::{aes256_ctr, fill_random, hmac_sha256, md5};
use postbox_sqlite::process::start_time;
use postbox_sqlite::volume::is_local;

fn bytes<const LENGTH: usize>(text: &str) -> [u8; LENGTH] {
    std::array::from_fn(|index| u8::from_str_radix(&text[2 * index..2 * index + 2], 16).unwrap())
}

#[test]
fn hashes_match_the_published_ones() {
    assert_eq!(md5(b"abc"), bytes("900150983cd24fb0d6963f7d28e17f72"));
    assert_eq!(md5(b""), bytes("d41d8cd98f00b204e9800998ecf8427e"));
    let expected = bytes("5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843");
    assert_eq!(hmac_sha256(b"Jefe", b"what do ya want for nothing?"), expected);
    let expected = bytes("b613679a0814d9ec772f95d778c35fc5ff1697c493715653c6c712144292c5ad");
    assert_eq!(hmac_sha256(b"", b""), expected);
}

#[test]
fn counter_mode_matches_the_published_vectors() {
    let key = bytes("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4");
    let counter = bytes("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff");
    let plain: [u8; 64] = bytes(
        "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51\
         30c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710",
    );
    let expected: [u8; 64] = bytes(
        "601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5\
         2b0930daa23de94ce87017ba2d84988ddfc9c58db67aada613c2dd08457941a6",
    );
    for skip in 0..16 {
        let mut data = plain[skip..].to_vec();
        assert!(aes256_ctr(&key, &counter, skip, &mut data));
        assert_eq!(data, expected[skip..]);
    }
}

#[test]
fn the_counter_carries_over_all_its_bytes_and_large_data_is_one_stream() {
    let key = [7; 32];
    let mut whole = vec![0; 300_001];
    assert!(aes256_ctr(&key, &[0xff; 16], 5, &mut whole));
    let mut second = vec![0; whole.len() - 11];
    assert!(aes256_ctr(&key, &[0; 16], 0, &mut second));
    assert_eq!(whole[11..], second);
}

#[test]
fn random_bytes_differ() {
    let mut parts = [[0; 32]; 2];
    assert!(parts.iter_mut().all(|part| fill_random(part)));
    assert_ne!(parts[0], parts[1]);
}

#[test]
fn a_process_keeps_its_start_time() {
    let own = start_time(std::process::id());
    assert!(own.is_some());
    assert_eq!(own, start_time(std::process::id()));
    assert_eq!(start_time(u32::MAX - 3), None);
}

#[test]
fn a_missing_folder_is_not_local() {
    let folder = std::env::temp_dir();
    assert!(is_local(folder.to_str().unwrap()));
    assert!(!is_local(folder.join("missing-folder-of-this-test").to_str().unwrap()));
}

#[cfg(windows)]
#[test]
fn a_file_with_holes_takes_only_the_space_of_its_parts() {
    use postbox_sqlite::volume::{allow_holes, file_information};
    use std::os::windows::fs::FileExt;

    let path = std::env::temp_dir().join(format!("postbox-holes-{}", std::process::id()));
    let file = std::fs::File::create(&path).unwrap();
    allow_holes(&file);
    file.seek_write(&[1; 4096], 1 << 32).unwrap();
    file.sync_all().unwrap();
    assert!(file_information(&file).unwrap().allocated < 1 << 20);
    drop(file);
    std::fs::remove_file(path).unwrap();
}
