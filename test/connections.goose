// A saved error belongs to one connection: a call on another connection
// neither clears it nor shows it.
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

struct Age { age: i32 }

fn main() {
    let a, aok = sqlite::open_memory();
    defer sqlite::close(a);
    sqlite::check(a, aok);
    let b, bok = sqlite::open_memory();
    defer sqlite::close(b);
    sqlite::check(b, bok);

    // a mapping error on a
    var ages: Age[>..] = [];
    expect(!sqlite::query(a, "select 'x' as age").all(ages), "mapping error on a");
    expect(sqlite::error(a).code == sqlite::MISMATCH, "a has it");
    expect(sqlite::error(b).code == sqlite::OK, "b does not see it");

    // a successful call on b keeps a's error
    sqlite::check(b, sqlite::exec(b, "create table t(x)"));
    expect(sqlite::error(a).message == "column \"age\" is TEXT, field age is i32", "kept after a call on b");

    // a mapping error on b replaces nothing on a until a is used again
    expect(!sqlite::query(b, "select null as age").all(ages), "mapping error on b");
    expect(sqlite::error(b).message == "column \"age\" is NULL, field age is i32", "b has its own");
    expect(sqlite::error(a).code == sqlite::OK, "one slot: b's error replaced a's");

    // a chain made on a, interleaved with a call on b, reports on a
    let q = sqlite::query(a, "select ?");
    sqlite::check(b, sqlite::exec(b, "select 1"));
    let big: u64 = 18446744073709551615;
    expect(!q.arg(big).exec(), "bind failure in the chain");
    expect(sqlite::error(a).message == "parameter 1: u64 value 18446744073709551615 does not fit an INTEGER", "chain error on a");
    expect(sqlite::error(b).code == sqlite::OK, "not on b");

    // a call on a clears a's error
    sqlite::check(a, sqlite::exec(a, "select 1"));
    expect(sqlite::error(a).code == sqlite::OK, "cleared by the next call on a");
    print("connections: ok");
}
