use super::*;

const FILE: [u8; 9] = [255, 11, 208, 0, 146, 35, 230, 19, 141];
const PAYLOAD: [u8; 5] = [0, 160, 81, 252, 20];
const OFFSET: usize = 2;

fn calls(first_transfer: usize, interrupted: bool) -> Vec<[i64; 3]> {
    let offset = OFFSET as i64;
    let count = PAYLOAD.len() as i64;
    let first_transfer = first_transfer as i64;
    let mut calls = Vec::new();
    if first_transfer != 0 {
        calls.push([offset, count, first_transfer]);
    }
    let next_offset = offset + first_transfer;
    let remaining = count - first_transfer;
    if interrupted {
        calls.push([next_offset, remaining, -1]);
    }
    calls.push([next_offset, remaining, remaining]);
    calls
}

#[test]
fn pread_retries_eintr_without_losing_progress() {
    let count = PAYLOAD.len();
    for (first_transfer, name) in [
        (2, ""),
        (0, "positional-pread-eintr"),
        (2, "positional-pread-eintr"),
    ] {
        let reads = fault(
            json!([
                "positionalFault",
                "pread",
                FILE,
                OFFSET,
                count,
                first_transfer
            ]),
            name,
        );
        assert_eq!(
            reads,
            json!([
                count,
                &FILE[OFFSET..OFFSET + count],
                calls(first_transfer, !name.is_empty())
            ]),
            "pread with first transfer {first_transfer} and fault {name:?}"
        );
    }
}

#[test]
fn pwrite_retries_eintr_without_losing_progress() {
    let mut expected = FILE;
    expected[OFFSET..OFFSET + PAYLOAD.len()].copy_from_slice(&PAYLOAD);
    for (first_transfer, name) in [
        (2, ""),
        (0, "positional-pwrite-eintr"),
        (2, "positional-pwrite-eintr"),
    ] {
        let reads = fault(
            json!([
                "positionalFault",
                "pwrite",
                FILE,
                OFFSET,
                PAYLOAD,
                first_transfer
            ]),
            name,
        );
        assert_eq!(
            reads,
            json!([true, expected, calls(first_transfer, !name.is_empty())]),
            "pwrite with first transfer {first_transfer} and fault {name:?}"
        );
    }
}
