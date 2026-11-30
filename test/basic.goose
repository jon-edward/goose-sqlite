// open, close, exec of a script, value_i64, version, with_db
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }
fn no_open_statements(db: sqlite::Db) -> bool { sqlite::sqlite3_next_stmt(db.handle, 0) == 0 }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);

    expect(sqlite::version().len > 0, "version");
    expect(sqlite::exec(db, """
        create table t(x integer, y text);
        insert into t values (1, 'a');
        insert into t values (2, 'b');
        insert into t values (3, 'c');
        """), "exec of a script");
    expect(sqlite::changes(db) == 1, "changes");
    expect(sqlite::last_insert_id(db) == 3, "last_insert_id");

    let n, counted = sqlite::query(db, "select count(*) from t").value_i64();
    expect(counted && n == 3, "value_i64");
    let sum, summed = sqlite::query(db, "select sum(x) * 0.5 from t").value_f64();
    expect(summed && sum == 3.0, "value_f64");
    var name: u8[>..] = [];
    expect(sqlite::query(db, "select y from t where x = ?").arg(2).value_text(name) && name == "b", "value_text");

    let _, none_ok = sqlite::query(db, "select x from t where x > 100").value_i64();
    expect(!none_ok, "value_i64 with no row fails");
    expect(sqlite::error(db).code == sqlite::MISMATCH, "no row is a mapping error");

    expect(!sqlite::exec(db, "select * from missing"), "exec of bad SQL fails");
    expect(sqlite::error(db).code == sqlite::ERROR, "error code");
    expect(sqlite::message(db) == "sqlite: no such table: missing (code 1)", "message text");

    expect(sqlite::query(db, "").exec(), "an empty statement is a no-op");

    var seen = false;
    expect(sqlite::with_db(":memory:") { d =>
        seen = sqlite::exec(d, "create table u(a)");
    }, "with_db");
    expect(seen, "with_db ran the block");

    let bad, opened = sqlite::open("/nonexistent/dir/x.db", sqlite::OPEN_READWRITE);
    expect(!opened, "open of a missing path fails");
    expect(sqlite::error(bad).code == 14, "SQLITE_CANTOPEN");
    expect(sqlite::close(bad), "close after failed open");
    expect(!sqlite::with_db("/nonexistent/dir/x.db") { d => abort("not reached"); }, "with_db on failed open");

    expect(sqlite::close(sqlite::Db { 0 }), "close of handle 0");

    let full, fok = sqlite::open(":memory:", sqlite::OPEN_READWRITE | sqlite::OPEN_CREATE | sqlite::OPEN_FULLMUTEX);
    expect(fok && sqlite::exec(full, "select 1"), "OPEN_FULLMUTEX");
    expect(sqlite::close(full), "close full");
    let nomu, nok = sqlite::open(":memory:", sqlite::OPEN_READWRITE | sqlite::OPEN_CREATE | sqlite::OPEN_NOMUTEX);
    expect(nok && sqlite::exec(nomu, "select 1"), "OPEN_NOMUTEX");
    expect(sqlite::close(nomu), "close nomutex");
    expect(no_open_statements(db), "every statement finalized");
    print("basic: ok");
}
