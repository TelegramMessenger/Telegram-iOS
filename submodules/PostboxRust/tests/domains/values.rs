use super::*;

fn step(rows: &mut Vec<Value>, case: &str, op: Value, reads: Value) {
    push(rows, case, op, reads, json!([]));
}

fn hex(data: &[u8]) -> String {
    data.iter().map(|b| format!("{b:02x}")).collect()
}

fn pack(ns: i64, id: i64) -> i64 {
    if (ns, id) == (7, 0) {
        return 0x7fff_ffff_0000_0000;
    }
    let low = id as u32 as i64;
    let high = id.max(0) >> 32;
    (high << 35) | (ns << 32) | low
}

#[test]
fn peer_id_packed_wire_signed_secret_high_bits_and_legacy_sentinel() {
    let mut rows = vec![];
    for peers in [
        vec![],
        vec![
            [7, 0],
            [3, -1],
            [3, i32::MIN as i64],
            [0, 0],
            [6, 0x00ff_ffff_ffff_ffff],
            [1, 0x1_0000_0000],
            [2, 0xffff_ffff],
            [3, 0x1_8000_0000],
            [7, i32::MAX as i64],
            [0, 0],
            [4, 5],
            [5, 1],
        ],
    ] {
        let packed = peers.iter().map(|p| pack(p[0], p[1])).collect::<Vec<_>>();
        let mut data = (peers.len() as i32).to_le_bytes().to_vec();
        for p in &packed {
            data.extend(p.to_le_bytes());
        }
        let mut sorted = peers.clone();
        sorted.sort();
        let labels = peers
            .iter()
            .map(|p| format!("{}:Id(rawValue: {})", p[0], p[1]))
            .collect::<Vec<_>>();
        let codable = packed.iter().map(|p| json!({"iv":p})).collect::<Vec<_>>();
        step(
            &mut rows,
            "VAL01",
            json!(["values", "peers", peers]),
            json!([
                hex(&data),
                data.len(),
                peers,
                hex(&data[4..]),
                sorted,
                packed,
                labels,
                codable,
                peers
            ]),
        );
        for p in peers {
            step(
                &mut rows,
                "VAL01",
                json!(["values", "story", p, -12]),
                json!([{"p":pack(p[0],p[1]),"i":-12},p,-12]),
            );
        }
    }
    check(rows);
}

#[test]
fn message_id_little_endian_and_keyed_bytes_preserve_duplicates() {
    let mut rows = vec![];
    for ids in [
        vec![],
        vec![
            [3, -2, 0, 10],
            [2, 0x1_0000_0001, 0, 10],
            [0, 456, 1, -3],
            [7, 0, -1, 21],
            [1, 123, i32::MAX as i64, i32::MIN as i64],
            [0, 0, 0, 0],
            [3, -2, 0, 10],
        ],
    ] {
        let mut data = (ids.len() as i32).to_le_bytes().to_vec();
        let mut coded = vec![];
        let mut labels = vec![];
        for &[ns, peer, space, id] in &ids {
            let p = pack(ns, peer).to_le_bytes();
            let n = (space as i32).to_le_bytes();
            let i = (id as i32).to_le_bytes();
            data.extend(p);
            data.extend(n);
            data.extend(i);
            coded.push(format!(
                "017001{}016e00{}016900{}",
                hex(&p),
                hex(&n),
                hex(&i)
            ));
            labels.push(format!("{ns}:Id(rawValue: {peer}):{space}_{id}"));
        }
        let mut sorted = ids.clone();
        sorted.sort_by_key(|v| (v[2], v[3], v[0], v[1]));
        step(
            &mut rows,
            "VAL02",
            json!(["values", "messages", ids]),
            json!([
                hex(&data),
                data.len(),
                ids,
                hex(&data),
                ids,
                sorted,
                coded,
                ids,
                labels
            ]),
        );
    }
    check(rows);
}

#[test]
fn media_id_signed_order_fixed_width_and_keyed_bytes() {
    let mut rows = vec![];
    for ids in [
        vec![],
        vec![
            [1, i64::MAX],
            [-1, 8],
            [0, -3],
            [1, i64::MIN],
            [2, 0],
            [1, i64::MAX],
            [i32::MIN as i64, 1],
        ],
    ] {
        let mut data = (ids.len() as i32).to_le_bytes().to_vec();
        let mut coded = vec![];
        let mut labels = vec![];
        for &[ns, id] in &ids {
            let n = (ns as i32).to_le_bytes();
            let i = id.to_le_bytes();
            data.extend(n);
            data.extend(i);
            coded.push(format!("016e00{}016901{}", hex(&n), hex(&i)));
            labels.push(format!("{ns}:{id}"));
        }
        let mut sorted = ids.clone();
        sorted.sort();
        step(
            &mut rows,
            "VAL03",
            json!(["values", "media", ids]),
            json!([hex(&data), data.len(), ids, sorted, coded, ids, labels]),
        );
    }
    check(rows);
}

#[test]
fn identity_semantic_media_equality_and_thread_field_sensitivity() {
    let mut rows = vec![];
    let samples = [
        vec![],
        vec![[1, 1]],
        vec![[1, 2]],
        vec![[1, 1], [2, 2]],
        vec![[2, 2], [1, 1]],
        vec![[1, 9], [2, 2]],
        vec![[3, 1], [2, 2]],
    ];
    for a in &samples {
        for b in &samples {
            let mut x = a.clone();
            let mut y = b.clone();
            x.sort();
            y.sort();
            let semantic = a.iter().map(|p| p[0]).eq(b.iter().map(|p| p[0]));
            step(
                &mut rows,
                "VAL04",
                json!(["values", "equal", a, b]),
                json!([
                    a.first() == b.first(),
                    a == b,
                    x == y,
                    x == y,
                    a == b,
                    semantic,
                    x == y
                ]),
            );
        }
    }
    let base = json!(["Topic", null, 17, false]);
    for topic in [
        base.clone(),
        json!(["topic", null, 17, false]),
        json!(["Topic", 0, 17, false]),
        json!(["Topic", null, 18, false]),
        json!(["Topic", null, 17, true]),
    ] {
        step(
            &mut rows,
            "VAL04",
            json!(["values", "thread", base, topic]),
            json!([true, base == topic, base == topic]),
        );
    }
    check(rows);
}

#[test]
fn flag_conversion_and_tag_iteration_exclude_reserved_bits() {
    let mut rows = vec![];
    for raw in (0..32)
        .map(|shift| 1_u32 << shift)
        .chain([0, 3, 0x80000001, 0xdeadbeef, u32::MAX])
    {
        let flags = raw & 0xff7;
        let bits = (0..31)
            .map(|shift| 1_u32 << shift)
            .filter(|bit| raw & bit != 0)
            .collect::<Vec<_>>();
        step(
            &mut rows,
            "VAL05",
            json!(["values", "flags", raw]),
            json!([bits.len() == 1, bits, bits, bits, flags, flags]),
        );
    }
    check(rows);
}

#[test]
fn partial_message_ids_increment_per_peer_and_namespace_across_delete_and_restart() {
    let mut rows = vec![];
    for (p, ns, first, uid) in [
        ([2, 0x1_0000_0001], 1, 1, 1201),
        ([2, 0x1_0000_0001], 2, 1, 1203),
        ([1, 11], 1, 1, 1205),
        ([2, 0x1_0000_0001], 1, 3, 1207),
    ] {
        let stable = uid + 200;
        let identity = |id: i32| json!([null, 0, 0, 0, 0, pack(p[0], p[1]), ns, true, true, id]);
        let saved = json!([
            [p[0], p[1], ns, first + 1],
            uid + 1,
            stable + 1,
            43,
            "second",
            512,
            4,
            ["aabb"],
            [[uid + 1, 2]],
            [false]
        ]);
        step(
            &mut rows,
            "VAL06",
            json!([
                "values",
                "allocate",
                p,
                ns,
                ["new", uid, stable, "first"],
                ["new", uid + 1, stable + 1, "second"],
                ["delete", first],
                ["read", first],
                ["read", first + 1]
            ]),
            json!([identity(first), identity(first + 1), null, saved]),
        );
        step(&mut rows, "VAL06", json!(["restart"]), json!([]));
        step(
            &mut rows,
            "VAL06",
            json!([
                "values",
                "allocate",
                p,
                ns,
                ["read", first],
                ["read", first + 1]
            ]),
            json!([null, saved]),
        );
    }
    check(rows);
}
