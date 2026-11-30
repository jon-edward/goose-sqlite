// commit, rollback on return, rollback on exception::throw, nested
// savepoints, transaction_if, transaction_immediate
import sqlite from "..";
import exception;

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

fn count(db: sqlite::Db) -> i64 {
    let n, ok = sqlite::query(db, "select count(*) from t").value_i64();
    sqlite::check(db, ok);
    return n;
}

fn add(db: sqlite::Db, v: i64) { sqlite::check(db, sqlite::query(db, "insert into t values(?)").arg(v).exec()); }

fn leaves_early(db: sqlite::Db) -> i64 {
    sqlite::transaction(db) {
        add(db, 100);
        return 7;
    };
    return 0;
}

fn throws(db: sqlite::Db) {
    sqlite::transaction(db) {
        add(db, 200);
        exception::throw(str("boom"));
    };
}

// A shutdown step that a defer runs. With a return in its block, this
// would not compile: a defer may not run a long-distance return.
fn release_lease(db: sqlite::Db) {
    sqlite::transaction_immediate_if(db) { sqlite::exec(db, "delete from leases") };
}

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::exec(db, "create table t(x integer)"));

    expect(sqlite::transaction(db) { add(db, 1); add(db, 2); }, "commit");
    expect(count(db) == 2, "committed rows");
    expect(!sqlite::in_transaction(db), "back in autocommit");

    expect(leaves_early(db) == 7, "return through the block");
    expect(count(db) == 2, "rolled back on return");
    expect(!sqlite::in_transaction(db), "no transaction left open");

    var caught: u8[>..] = [];
    fn run() { throws(db); }
    exception::try<u8[]>(run) { e => caught.append(e); };
    expect(caught == "boom", "throw caught");
    expect(count(db) == 2, "rolled back on throw");

    // nested: the inner savepoint rolls back alone
    expect(sqlite::transaction(db) {
        add(db, 3);
        expect(!sqlite::transaction_if(db) { add(db, 4); false }, "inner rollback");
        expect(sqlite::transaction(db) { add(db, 5); }, "inner commit");
    }, "outer commit");
    expect(count(db) == 4, "nested result");
    let s, sok = sqlite::query(db, "select sum(x) from t").value_i64();
    expect(sok && s == 11, "rows 1, 2, 3, 5");

    expect(!sqlite::transaction_if(db) { add(db, 9); false }, "transaction_if false");
    expect(count(db) == 4, "transaction_if rolled back");
    expect(sqlite::transaction_if(db) { add(db, 9); true }, "transaction_if true");
    expect(count(db) == 5, "transaction_if committed");

    // a failed statement inside keeps its error through the rollback
    expect(!sqlite::transaction_if(db) { sqlite::exec(db, "insert into nope values(1)") }, "failing body");
    expect(sqlite::message(db) == "sqlite: no such table: nope (code 1)", "error survives rollback");

    expect(sqlite::transaction_immediate(db) { add(db, 10); }, "immediate");
    expect(count(db) == 6, "immediate committed");
    expect(sqlite::transaction(db) {
        expect(sqlite::transaction_immediate(db) { add(db, 11); }, "immediate nested");
    }, "outer of immediate");
    expect(count(db) == 7, "immediate nested committed");
    expect(sqlite::transaction_immediate_if(db) { add(db, 12); true }, "immediate_if true");
    expect(count(db) == 8, "immediate_if committed");
    expect(!sqlite::transaction_immediate_if(db) { add(db, 13); false }, "immediate_if false");
    expect(count(db) == 8, "immediate_if rolled back");
    expect(!sqlite::in_transaction(db), "immediate_if left no transaction open");
    expect(sqlite::transaction(db) {
        expect(!sqlite::transaction_immediate_if(db) { add(db, 14); false }, "nested immediate_if false");
        add(db, 15);
    }, "outer of nested immediate_if");
    expect(count(db) == 9, "nested immediate_if: only the outer row");

    sqlite::check(db, sqlite::exec(db, "create table leases(owner text); insert into leases values ('me')"));
    {
        defer release_lease(db);
    }
    let leases, lok = sqlite::query(db, "select count(*) from leases").value_i64();
    expect(lok && leases == 0, "immediate_if from a defer");
    print("tx: ok");
}
