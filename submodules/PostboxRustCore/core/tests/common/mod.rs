use std::sync::Arc;
use std::thread::sleep;
use std::time::{Duration, Instant};
use std::{env, fs, process};

use postbox_core::media_box::MediaBox;
use postbox_core::media_contents::MediaContents;

pub const PATIENCE: Duration = Duration::from_secs(20);

pub fn with_media(name: &str, check: impl FnOnce(&str, &Arc<MediaBox>)) {
    let folder = env::temp_dir().join(format!("postbox-{name}-{}", process::id()));
    fs::create_dir_all(&folder).unwrap();
    let path = folder.to_str().unwrap();
    let media = MediaBox::new(path, false, &MediaContents::default());
    check(path, &media);
    for index in [media.index(), media.cache_index()] {
        index.wait(|_| ());
    }
    drop(media);
    let start = Instant::now();
    while let Err(error) = fs::remove_dir_all(&folder) {
        assert!(start.elapsed() < PATIENCE, "{error}");
        sleep(Duration::from_millis(10));
    }
}
