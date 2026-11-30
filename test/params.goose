// chains of 0, 1 and 20 arguments, a failed bind in the middle of a chain,
// wrong parameter count, bind_struct, an unbound :name
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }
fn no_open_statements(db: sqlite::Db) -> bool { sqlite::sqlite3_next_stmt(db.handle, 0) == 0 }

struct P { id: i64, score: f64 }
struct Unrelated { other: i64 }
struct Item { id: i64, name: u8[], n: i32 = 0 }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::exec(db, "create table t(id integer, score real)"));

    let zero, z = sqlite::query(db, "select 42").value_i64();
    expect(z && zero == 42, "0 arguments");
    let one, o = sqlite::query(db, "select ? + 1").arg(41).value_i64();
    expect(o && one == 42, "1 argument");
    let twenty, tw = sqlite::query(db, "select ?+?+?+?+?+?+?+?+?+?+?+?+?+?+?+?+?+?+?+?")
        .arg(1).arg(2).arg(3).arg(4).arg(5).arg(6).arg(7).arg(8).arg(9).arg(10)
        .arg(11).arg(12).arg(13).arg(14).arg(15).arg(16).arg(17).arg(18).arg(19).arg(20).value_i64();
    expect(tw && twenty == 210, "20 arguments");

    // mixed scalar types
    let i8v: i8 = -3;
    let u32v: u32 = 7;
    let f32v: f32 = 0.5;
    let mixed, m = sqlite::query(db, "select ? + ? + ? + ?").arg(i8v).arg(u32v).arg(f32v).arg(true).value_f64();
    expect(m && mixed == 5.5, "mixed scalar types");

    // a failed bind in the middle: later args do nothing, the final call fails
    let big: u64 = 18446744073709551615;
    expect(!sqlite::query(db, "select ?, ?, ?").arg(1).arg(big).arg(3).exec(), "failed bind");
    expect(sqlite::error(db).message == "parameter 2: u64 value 18446744073709551615 does not fit an INTEGER", "bind message");

    // wrong counts
    expect(!sqlite::query(db, "select ?, ?").arg(1).exec(), "too few args");
    expect(sqlite::error(db).message == "the statement has 2 parameters, the chain bound 1", "too few message");
    expect(!sqlite::query(db, "select ?").arg(1).arg(2).exec(), "too many args");
    expect(sqlite::error(db).code == sqlite::RANGE, "too many is SQLITE_RANGE");

    // a prepare failure flows through the chain
    expect(!sqlite::query(db, "selec 1").arg(1).exec(), "bad SQL");
    expect(sqlite::error(db).code == sqlite::ERROR, "prepare error kept");

    // named parameters from a struct
    let p = P { id: 5, score: 2.5 };
    expect(sqlite::exec_named(db, "insert into t values(:id, :score)", p), "exec_named");
    let s, sok = sqlite::query(db, "select score from t where id = :id").named(p).value_f64();
    expect(sok && s == 2.5, "named");
    let u = Unrelated { other: 1 };
    expect(!sqlite::exec_named(db, "insert into t values(:id, :score)", u), "unbound :name");
    expect(sqlite::error(db).message == "parameter :id matches no field", "unbound message");

    // bind_struct on a prepared statement; fields with no parameter are ignored
    sqlite::check(db, sqlite::exec(db, "create table items(id integer, name text)"));
    let st, pok = sqlite::prepare(db, "insert into items values(:id, :name)");
    sqlite::check(db, pok);
    let it = Item { id: 1, name: "bolt" };
    expect(sqlite::bind_struct(st, it), "bind_struct");
    expect(sqlite::step(st) == sqlite::Step.Done, "step");
    expect(sqlite::reset(st), "reset");
    expect(sqlite::bind(st, 1, 2) && sqlite::bind_named(st, ":name", "nut"), "bind and bind_named");
    expect(sqlite::step(st) == sqlite::Step.Done, "step 2");
    expect(!sqlite::bind_named(st, ":nope", 1), "bind_named of a missing name");
    expect(sqlite::finalize(st), "finalize");
    var items: Item[>..] = [];
    sqlite::check(db, sqlite::query(db, "select * from items order by id").all(items));
    var names: u8[>..] = [];
    for x in items { names.append(x.name); }
    expect(names == "boltnut", "items written");

    expect(no_open_statements(db), "every statement finalized");
    print("params: ok");
}
