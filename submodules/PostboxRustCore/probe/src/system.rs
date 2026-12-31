use std::fs::FileTimes;
use std::io::{self, Read};
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant, SystemTime};
use std::{fs, thread};

#[cfg(unix)]
mod files {
    use std::fs::{self, Permissions};
    use std::os::unix::fs::PermissionsExt;
    use std::path::Path;

    pub fn mode(path: impl AsRef<Path>) -> u32 {
        fs::metadata(path).expect("metadata").permissions().mode() & 0o777
    }

    pub fn set_mode(path: impl AsRef<Path>, mode: u32) {
        fs::set_permissions(path, Permissions::from_mode(mode)).expect("permissions");
    }
}

#[cfg(windows)]
mod files {
    use std::path::Path;

    pub fn mode(_: impl AsRef<Path>) -> u32 {
        0
    }

    pub fn set_mode(_: impl AsRef<Path>, _: u32) {}
}

pub use files::{mode, set_mode};
pub use postbox_core::files::{file_name, symlink};

const PATIENCE: Duration = Duration::from_secs(5);

pub fn set_time(path: impl AsRef<Path>, time: SystemTime) {
    postbox_core::files::open_for_times(path.as_ref())
        .and_then(|file| file.set_times(FileTimes::new().set_accessed(time).set_modified(time)))
        .expect("time");
}

pub fn remove_folder(path: impl AsRef<Path>) {
    let start = Instant::now();
    while let Err(error) = fs::remove_dir_all(&path) {
        assert!(start.elapsed() < PATIENCE, "folder: {error}");
        thread::sleep(Duration::from_millis(10));
    }
}

pub const WAIT: &str = "wait";

pub struct OtherProcess(Child);

impl OtherProcess {
    pub fn start() -> Self {
        let program = std::env::current_exe().expect("program");
        Self(Command::new(program).arg(WAIT).stdin(Stdio::piped()).spawn().expect("process"))
    }

    pub fn id(&self) -> u32 {
        self.0.id()
    }
}

impl Drop for OtherProcess {
    fn drop(&mut self) {
        self.0.kill().and_then(|()| self.0.wait()).expect("end of the process");
    }
}

pub fn wait_for_the_end() {
    io::stdin().read_to_end(&mut Vec::new()).expect("input");
}
