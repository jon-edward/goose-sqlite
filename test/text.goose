// empty string, embedded \0 bytes, UTF-8, a 1 MB value, empty and non-empty Blob
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

struct T { s: u8[] }
struct B { b: sqlite::Blob }
struct Upload { name: u8[], b: sqlite::BlobRef }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::exec(db, "create table t(s text); create table b(b blob)"));

    var big: u8[>..] = [];
    for i in 1048576 { big.push(('a' + i % 26) as! u8); }
    let samples = ["", "a\x00b", "gåsé 🪿", "x"];
    for s in samples { sqlite::check(db, sqlite::query(db, "insert into t values(?)").arg(s).exec()); }
    sqlite::check(db, sqlite::query(db, "insert into t values(?)").arg(big).exec());

    var got: T[>..] = [];
    sqlite::check(db, sqlite::query(db, "select s from t order by rowid").all(got));
    var i = 0;
    for g in got {
        if i < samples.len { expect(g.s == samples[i], "text round trip"); }
        else { expect(g.s == big, "1 MB round trip"); }
        i++;
    }
    expect(i == 5, "five rows");

    let n, counted = sqlite::query(db, "select length(cast(s as blob)) from t where rowid = 2").value_i64();
    expect(counted && n == 3, "embedded NUL kept");
    var lens: i64[>..] = [];
    sqlite::check(db, sqlite::query(db, "select length(s) from t order by rowid").all(lens));
    expect(lens[0] == 0 && lens[2] == 6, "UTF-8 length in characters");

    sqlite::check(db, sqlite::insert(db, "b", B { b: sqlite::blob("") }));
    sqlite::check(db, sqlite::insert(db, "b", B { b: sqlite::blob("\x00\xff\x10") }));
    var bs: B[>..] = [];
    sqlite::check(db, sqlite::query(db, "select b from b order by rowid").all(bs));
    var j = 0;
    for b in bs {
        if j == 0 { expect(b.b.bytes.len == 0, "empty blob"); }
        else { expect(b.b.bytes == "\x00\xff\x10", "blob bytes"); }
        j++;
    }
    var kind: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select typeof(b) from b where rowid = 1").value_text(kind));
    expect(kind == "blob", "empty blob is a BLOB, not NULL");

    // a blob read with the row accessor
    var raw: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select b from b where rowid = 2").each() { row => sqlite::blob(row, 0, raw); });
    expect(raw == "\x00\xff\x10", "blob accessor");

    // text from a slice of a larger string
    let whole = "--middle--";
    var mid: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select ?").arg(whole[2..8]).value_text(mid));
    expect(mid == "middle", "bound slice");
    // bounded readers: append if it fits, else nothing and a mapping error
    var small: u8[..8] = [];
    small.append("ab");
    var fits = false;
    var overflow = true;
    sqlite::check(db, sqlite::query(db, "select 'cdefgh', 'ijk'").each() { row =>
        fits = sqlite::text(row, 0, small);
        overflow = sqlite::text(row, 1, small);
    });
    expect(fits && small == "abcdefgh", "u8[..8] filled exactly");
    expect(!overflow && small == "abcdefgh", "overflow appends nothing");
    expect(sqlite::error(db).message == "column 1 text of 3 bytes does not fit: 0 of 8 bytes free", "overflow message");
    var raw4: u8[..4] = [];
    var bok = false;
    sqlite::check(db, sqlite::query(db, "select b from b where rowid = 2").each() { row => bok = sqlite::blob(row, 0, raw4); });
    expect(bok && raw4 == "\x00\xff\x10", "bounded blob");

    // BlobRef: a borrowed BLOB parameter
    let bytes = "\x01\x02\x03\x00";
    sqlite::check(db, sqlite::query(db, "insert into b values(?)").arg(sqlite::blob_ref(bytes)).exec());
    sqlite::check(db, sqlite::query(db, "insert into b values(?)").arg(sqlite::blob_ref(bytes[..0])).exec());
    var types: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select typeof(b), length(b) from b where rowid > 2 order by rowid").each() { row =>
        format(types, sqlite::text(row, 0), sqlite::int(row, 1), " ");
    });
    expect(types == "blob4 blob0 ", "BlobRef binds as BLOB, empty too");
    var back: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select b from b where b = ?").arg(sqlite::blob_ref(bytes)).each() { row => sqlite::blob(row, 0, back); });
    expect(back == bytes, "BlobRef round trip");
    let up = Upload { name: "u", b: sqlite::blob_ref(bytes) };
    sqlite::check(db, sqlite::create_table<Upload>(db, "uploads"));
    sqlite::check(db, sqlite::insert(db, "uploads", up));
    var kind2: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select typeof(b) from uploads").value_text(kind2));
    expect(kind2 == "blob", "insert of a BlobRef field");
    print("text: ok");
}
