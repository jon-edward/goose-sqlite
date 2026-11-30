// SQLITE_CONSTRAINT_UNIQUE code, message text, ensure inside exception::try
import sqlite from "..";
import exception;
import os;

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::exec(db, "create table u(email text unique)"));
    sqlite::check(db, sqlite::query(db, "insert into u values(?)").arg("a@x").exec());

    expect(!sqlite::query(db, "insert into u values(?)").arg("a@x").exec(), "duplicate");
    let e = sqlite::error(db);
    expect(e.code == sqlite::CONSTRAINT, "primary code");
    expect(e.extended == 2067, "SQLITE_CONSTRAINT_UNIQUE");
    expect(e.message == "UNIQUE constraint failed: u.email", "message");
    expect(sqlite::message(db) == "sqlite: UNIQUE constraint failed: u.email (code 2067)", "message()");

    // the next call replaces the error
    sqlite::check(db, sqlite::exec(db, "select 1"));
    expect(sqlite::error(db).code == sqlite::OK, "error cleared by a success");
    expect(!sqlite::is_busy(db), "not busy");

    var code: i32 = 0;
    var text: u8[>..] = [];
    fn body() {
        sqlite::ensure(db, sqlite::exec(db, "select 1"));
        sqlite::ensure(db, sqlite::query(db, "insert into u values(?)").arg("a@x").exec());
        abort("not reached");
    }
    exception::try<sqlite::Error>(body) { err => code = err.extended; text.append(err.message); };
    expect(code == 2067 && text == "UNIQUE constraint failed: u.email", "ensure throws error(db)");

    // a busy database: a second connection cannot write during a write transaction
    let path = "errors_test.db";
    delete_file(path);
    defer delete_file(path);
    {
        let a, aok = sqlite::open(path);
        defer sqlite::close(a);
        sqlite::check(a, aok);
        let b, bok = sqlite::open(path);
        defer sqlite::close(b);
        sqlite::check(b, bok);
        sqlite::check(a, sqlite::exec(a, "create table if not exists k(v)"));
        sqlite::check(b, sqlite::busy_timeout(b, 0));
        expect(sqlite::transaction_immediate(a) {
            expect(!sqlite::exec(b, "insert into k values(1)"), "second writer blocked");
            expect(sqlite::error(b).code == sqlite::BUSY, "SQLITE_BUSY");
            expect(sqlite::is_busy(b), "is_busy");
            expect(!sqlite::is_busy(a), "the writer is not busy");
        }, "writer commits");
        sqlite::check(a, sqlite::exec(a, "drop table k"));
    }
    print("errors: ok");
}
