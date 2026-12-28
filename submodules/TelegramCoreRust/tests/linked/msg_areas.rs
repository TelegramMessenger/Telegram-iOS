use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_areas";

fn cat(parts: &[B]) -> B {
    parts.concat()
}
fn i(x: u32) -> B {
    x.to_le_bytes().to_vec()
}
fn l(x: i64) -> B {
    x.to_le_bytes().to_vec()
}
fn d(x: f64) -> B {
    x.to_le_bytes().to_vec()
}
fn y(data: &[u8]) -> B {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        vec![254, data.len() as u8, (data.len() >> 8) as u8, 0]
    };
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn s(text: &str) -> B {
    y(text.as_bytes())
}
fn t(id: u32, parts: &[B]) -> B {
    cat(&[i(id), parts.concat()])
}
fn tf(id: u32, flags: u32, parts: &[B]) -> B {
    cat(&[i(id), i(flags), parts.concat()])
}

fn geo() -> B {
    tf(0xb2a2f663, 0, &[d(2.5), d(-1.5), l(77)])
}
fn observe(op: &str, bytes: B, forum: bool) -> Value {
    json!({"op":op,"bytes":bytes,"forum":forum})
}

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.iter().zip(&expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}
fn cases_areas() -> Vec<Value> {
    let mut list = vec![];
    let coordinates = |radius: bool| {
        let mut parts = vec![d(1.0), d(2.0), d(3.0), d(4.0), d(5.0)];
        if radius {
            parts.push(d(6.0));
        }
        tf(0xcfc9e002, radius as u32, &parts)
    };
    let address = tf(0xde4c5d93, 7, &[s("AE"), s("st"), s("ci"), s("sr")]);
    for area in [
        tf(0xcad5452d, 1, &[coordinates(true), geo(), address]),
        tf(0xcad5452d, 0, &[coordinates(false), i(0x1117dd5f)]),
        t(
            0xbe82db9c,
            &[
                coordinates(false),
                geo(),
                s("t"),
                s("a"),
                s("p"),
                s("i"),
                s("y"),
            ],
        ),
        t(
            0xbe82db9c,
            &[
                coordinates(false),
                i(0x1117dd5f),
                s("t"),
                s("a"),
                s("p"),
                s("i"),
                s("y"),
            ],
        ),
        tf(
            0x14455871,
            3,
            &[coordinates(false), t(0x1b2286b8, &[s("+")])],
        ),
        tf(0x14455871, 0, &[coordinates(false), t(0x8935fc73, &[l(5)])]),
        tf(0x14455871, 0, &[coordinates(false), i(0x79f5d419)]),
        t(0x37381085, &[coordinates(false), s("u")]),
        t(0x770416af, &[coordinates(false), l(30), i(8)]),
        t(0x49a6549c, &[coordinates(false), s("s"), d(21.5), i(9)]),
        t(0x5787686d, &[coordinates(false), s("g")]),
        t(
            0x2271f2bf,
            &[coordinates(false), t(0xf35aec28, &[l(30), l(1)]), i(1)],
        ),
        t(0xb282217f, &[coordinates(false), l(1), s("r")]),
    ] {
        list.push(observe("area", area, false));
    }
    list
}

#[test]
fn media_areas_map_to_models_and_reserialize_without_the_geo_access_hash() {
    let coords = |radius: bool| {
        let mut parts = vec![d(1.0), d(2.0), d(3.0), d(4.0), d(5.0)];
        if radius {
            parts.push(d(6.0));
        }
        tf(0xcfc9e002, radius as u32, &parts)
    };
    let point = |long: f64, lat: f64| tf(0xb2a2f663, 0, &[d(long), d(lat), l(0)]);
    let base = "coordinates=Coordinates(x=1.0,y=2.0,width=3.0,height=4.0,rotation=5.0)";
    let area = |name: String, api: Vec<B>| json!({"area":name,"api":api});
    let venue = |long: f64, lat: f64| {
        t(
            0xbe82db9c,
            &[
                coords(false),
                point(long, lat),
                s("t"),
                s("a"),
                s("p"),
                s("i"),
                s("y"),
            ],
        )
    };
    let venue_name = |lat: &str, long: &str| {
        format!("venue({base},venue=Venue(latitude={lat},longitude={long},venue=MapVenue(title='t',address='a',provider='p',id='i',type='y')))")
    };
    let mut inputs = cases_areas();
    inputs.push(json!({"op":"venueQuery","query":5,"result":"r","bytes":[]}));
    inputs.push(json!({"op":"venueQuery","query":5,"bytes":[]}));
    check(
        inputs,
        vec![
            area(
                "venue(coordinates=Coordinates(x=1.0,y=2.0,width=3.0,height=4.0,rotation=5.0,cornerRadius=6.0),venue=Venue(latitude=-1.5,longitude=2.5,address=MapGeoAddress(country='AE',state='st',city='ci',street='sr')))".into(),
                vec![tf(0xcad5452d, 1, &[coords(true), point(2.5, -1.5), tf(0xde4c5d93, 7, &[s("AE"), s("st"), s("ci"), s("sr")])])],
            ),
            area(format!("venue({base},venue=Venue(latitude=0.0,longitude=0.0))"), vec![tf(0xcad5452d, 0, &[coords(false), point(0.0, 0.0)])]),
            area(venue_name("-1.5", "2.5"), vec![venue(2.5, -1.5)]),
            area(venue_name("0.0", "0.0"), vec![venue(0.0, 0.0)]),
            area(format!("reaction({base},reaction=builtin('+'),flags=3)"), vec![tf(0x14455871, 3, &[coords(false), t(0x1b2286b8, &[s("+")])])]),
            area(format!("reaction({base},reaction=custom(5),flags=0)"), vec![tf(0x14455871, 0, &[coords(false), t(0x8935fc73, &[l(5)])])]),
            area("-".into(), vec![]),
            area(format!("link({base},url='u')"), vec![t(0x37381085, &[coords(false), s("u")])]),
            area(format!("channelMessage({base},messageId=c30_0_8)"), vec![]),
            area(format!("weather({base},emoji='s',temperature=21.5,color=9)"), vec![t(0x49a6549c, &[coords(false), s("s"), d(21.5), i(9)])]),
            area(format!("starGift({base},slug='g')"), vec![t(0x5787686d, &[coords(false), s("g")])]),
            area("-".into(), vec![]),
            area("-".into(), vec![]),
            json!([t(0xb282217f, &[coords(false), l(5), s("r")])]),
            json!([tf(0xcad5452d, 0, &[coords(false), point(2.5, 1.5)])]),
        ],
    );
}
