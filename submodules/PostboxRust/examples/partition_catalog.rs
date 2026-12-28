#[path = "../tests/seeded/partitions.rs"]
mod partitions;

fn main() {
    for case in partitions::cases() {
        println!("{}", serde_json::to_string(&case).unwrap());
    }
}
