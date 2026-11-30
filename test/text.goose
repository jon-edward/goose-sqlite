// empty string, embedded \0 bytes, UTF-8, a 1 MB value, empty and non-empty Blob
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

struct T { s: u8[] }
struct B { b: sqlite::Blob }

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
    print("text: ok");
}
