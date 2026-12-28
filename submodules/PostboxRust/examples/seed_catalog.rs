#[path = "../tests/seeded/model.rs"]
mod model;
use serde_json::json;

fn main() {
    for domain in 1..=15 {
        for index in 0..1000 {
            let seed = model::seed_at(index);
            println!("{}", json!([domain, seed, model::sequence(domain, seed)]));
        }
    }
}
