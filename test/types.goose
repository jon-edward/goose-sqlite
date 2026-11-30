// round trip of every supported field type, integer range limits,
// u8[..N] overflow, Null<T>
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

struct All {
    a: i8, b: i16, c: i32, d: i64,
    e: u8, f: u16, g: u32, h: u64,
    r: f32, s: f64, t: bool,
    name: u8[], tag: u8[..8], data: sqlite::Blob,
    n1: sqlite::Null<i64>, n2: sqlite::Null<u8[]>, n3: sqlite::Null<f64>, n4: sqlite::Null<sqlite::Blob>,
}

struct Small { v: i8 }
struct Unsigned { v: u32 }
struct Big { v: u64 }
struct Short { tag: u8[..4] }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::create_table<All>(db, "all_types"));

    let x = All {
        a: -128, b: -32768, c: -2147483648, d: -9223372036854775808,
        e: 255, f: 65535, g: 4294967295, h: 9223372036854775807,
        r: 1.5, s: 0.1, t: true,
        name: "goose", tag: "12345678", data: sqlite::blob("\x00\x01\x02"),
        n1: sqlite::some(7), n2: sqlite::none<u8[]>(), n3: sqlite::some(2.5), n4: sqlite::none<sqlite::Blob>(),
    };
    sqlite::check(db, sqlite::insert(db, "all_types", x));
    let y = All {
        a: 127, b: 32767, c: 2147483647, d: 9223372036854775807,
        e: 0, f: 0, g: 0, h: 0,
        r: -0.25, s: 1e300, t: false,
        name: "", tag: "", data: sqlite::blob(""),
        n1: sqlite::none<i64>(), n2: sqlite::some("text"), n3: sqlite::none<f64>(), n4: sqlite::some(sqlite::blob("zz")),
    };
    sqlite::check(db, sqlite::insert(db, "all_types", y));

    var rows: All[>..] = [];
    sqlite::check(db, sqlite::query(db, "select * from all_types order by rowid").all(rows));
    var i = 0;
    for r in rows {
        if i == 0 {
            expect(r.a == -128 && r.b == -32768 && r.c == -2147483648 && r.d == -9223372036854775808, "signed minimums");
            expect(r.e == 255 && r.f == 65535 && r.g == 4294967295 && r.h == 9223372036854775807, "unsigned maximums");
            expect(r.r == 1.5 && r.s == 0.1 && r.t, "floats and bool");
            expect(r.name == "goose" && r.tag == "12345678" && r.data.bytes == "\x00\x01\x02", "text and blob");
            expect(r.n1.has && r.n1.v == 7 && !r.n2.has && r.n3.has && r.n3.v == 2.5 && !r.n4.has, "Null values");
        } else {
            expect(r.a == 127 && r.b == 32767 && r.c == 2147483647 && r.d == 9223372036854775807, "signed maximums");
            expect(r.e == 0 && r.h == 0 && r.r == -0.25 && r.s == 1e300 && !r.t, "zeros");
            expect(r.name == "" && r.tag == "" && r.data.bytes.len == 0, "empty text and blob");
            expect(!r.n1.has && r.n2.has && r.n2.v == "text" && !r.n3.has && r.n4.has && r.n4.v.bytes == "zz", "Null values 2");
        }
        i++;
    }
    expect(i == 2, "two rows");

    // stored types
    var kinds: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select typeof(t), typeof(data), typeof(n2) from all_types where rowid = 1").each() { row =>
        format(kinds, sqlite::text(row, 0), " ", sqlite::text(row, 1), " ", sqlite::text(row, 2));
    });
    expect(kinds == "integer blob null", "storage classes");

    // range limits on read
    var smalls: Small[>..] = [];
    expect(!sqlite::query(db, "select 128 as v").all(smalls), "i8 overflow");
    expect(sqlite::error(db).message == "column \"v\" value 128 does not fit field v (i8)", "i8 overflow message");
    var us: Unsigned[>..] = [];
    expect(!sqlite::query(db, "select -1 as v").all(us), "negative into u32");
    expect(sqlite::query(db, "select 4294967295 as v").all(us), "u32 max");

    // u64 above the i64 maximum cannot be bound
    let big = Big { v: 9223372036854775808 };
    sqlite::check(db, sqlite::exec(db, "create table bigs(v integer)"));
    expect(!sqlite::insert(db, "bigs", big), "u64 above i64 max");
    expect(sqlite::error(db).code == sqlite::MISMATCH, "u64 mapping error");

    // u8[..N] overflow
    var shorts: Short[>..] = [];
    expect(sqlite::query(db, "select 'abcd' as tag").all(shorts), "u8[..4] fits");
    expect(!sqlite::query(db, "select 'abcde' as tag").all(shorts), "u8[..4] overflow");
    expect(sqlite::error(db).message == "column \"tag\" text of 5 bytes does not fit field tag (u8[..4])", "overflow message");

    // create_table SQL
    expect(sqlite::create_table_sql<Short>("s") == "CREATE TABLE IF NOT EXISTS \"s\"(\"tag\" TEXT NOT NULL)", "create_table_sql");
    print("types: ok");
}
