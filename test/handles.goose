// close_and_clear and finalize_and_clear zero the handle, so a second
// call on the same variable does nothing.
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

fn main() {
    var db, ok = sqlite::open_memory();
    defer sqlite::close_and_clear(db);    // after the explicit close below: a no-op
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::exec(db, "create table t(x)"));

    var s, pok = sqlite::prepare(db, "insert into t values(1)");
    sqlite::check(db, pok);
    expect(sqlite::step(s) == sqlite::Step.Done, "step");
    expect(sqlite::finalize_and_clear(s), "finalize_and_clear");
    expect(s.handle == 0, "statement handle cleared");
    expect(sqlite::finalize_and_clear(s), "second finalize is a no-op");

    // a statement whose last step failed: finalize reports it, the handle is cleared anyway
    sqlite::check(db, sqlite::exec(db, "create table u(x unique); insert into u values(1)"));
    var bad, bok = sqlite::prepare(db, "insert into u values(1)");
    sqlite::check(db, bok);
    expect(sqlite::step(bad) == sqlite::Step.Failed, "constraint failure");
    expect(!sqlite::finalize_and_clear(bad), "finalize reports the failure");
    expect(bad.handle == 0, "cleared after a failed finalize");

    expect(sqlite::sqlite3_next_stmt(db.handle, 0) == 0, "no statement left");
    expect(sqlite::close_and_clear(db), "close_and_clear");
    expect(db.handle == 0, "connection handle cleared");
    expect(sqlite::close_and_clear(db), "second close is a no-op");
    print("handles: ok");
}
