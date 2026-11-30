// one prepared Stmt run many times, reset clears bindings
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }
fn no_open_statements(db: sqlite::Db) -> bool { sqlite::sqlite3_next_stmt(db.handle, 0) == 0 }

struct Msg { text: u8[], at: i64 }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::exec(db, "create table log(msg text, at integer)"));
    {
        let s, pok = sqlite::prepare(db, "insert into log(msg, at) values(?, ?)");
        defer sqlite::finalize(s);
        sqlite::check(db, pok);
        for i in 100 {
            sqlite::check(db, sqlite::query(s).arg(str("m", i)).arg(i).exec());
        }
        // a run that fails resets too, and the next run works
        expect(!sqlite::query(s).arg("only one").exec(), "missing argument");
        sqlite::check(db, sqlite::query(s).arg("last").arg(100).exec());
    }
    let n, c = sqlite::query(db, "select count(*) from log").value_i64();
    expect(c && n == 101, "101 rows");

    {
        let s, pok = sqlite::prepare(db, "select ?");
        defer sqlite::finalize(s);
        sqlite::check(db, pok);
        expect(sqlite::bind(s, 1, 7), "bind");
        expect(sqlite::reset(s), "reset");
        expect(sqlite::step(s) == sqlite::Step.Row, "row");
        expect(sqlite::is_null(sqlite::Row { s.handle }, 0), "reset clears bindings");
        let v, vok = sqlite::query(s).arg(9).value_i64();
        expect(vok && v == 9, "reuse with value_i64");
    }
    expect(no_open_statements(db), "every statement finalized");
    print("stmt: ok");
}
