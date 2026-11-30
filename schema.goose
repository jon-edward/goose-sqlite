// Transactions, and table helpers generated from a struct's fields.
namespace sqlite;

// Runs and frees one SQL text, keeping any saved error. For cleanup code
// that must not replace the error that made it run.
fn exec_quiet(db: Db, sql: const u8[:]) -> bool {
    var p: u8[>..] = [];
    cstring(p, sql);
    var err: u64 = 0;
    let rc = sqlite3_exec(db.handle, p[0], 0, 0, err);
    if err != 0 { sqlite3_free(err); }
    return rc == OK;
}

fn rollback_savepoint(db: Db) {
    save_error(db.handle);
    exec_quiet(db, "ROLLBACK TO goose_tx; RELEASE goose_tx");
}

// F(); commit, or roll back on any early exit: a return in the block, an
// exception::throw through it, or a failed commit. Nests: an inner call
// is a savepoint inside the outer transaction.
fn transaction<F>(db: Db) -> bool {
    guard exec(db, "SAVEPOINT goose_tx") else { return false; }
    var done = false;
    defer { if !done { rollback_savepoint(db); } }
    F();
    done = exec(db, "RELEASE goose_tx");
    return done;
}

// As transaction, but starts with BEGIN IMMEDIATE when not already in a
// transaction, so the write lock is taken at once.
fn transaction_immediate<F>(db: Db) -> bool {
    guard sqlite3_get_autocommit(db.handle) != 0 else { return transaction(db, F); }
    guard exec(db, "BEGIN IMMEDIATE") else { return false; }
    var done = false;
    defer {
        if !done {
            save_error(db.handle);
            exec_quiet(db, "ROLLBACK");
        }
    }
    F();
    done = exec(db, "COMMIT");
    return done;
}

// F() -> bool: true commits, false rolls back and returns false.
fn transaction_if<F>(db: Db) -> bool {
    guard exec(db, "SAVEPOINT goose_tx") else { return false; }
    var done = false;
    defer { if !done { rollback_savepoint(db); } }
    let commit: bool = F();
    guard commit else { return false; }
    done = exec(db, "RELEASE goose_tx");
    return done;
}

// As transaction_if, with BEGIN IMMEDIATE as in transaction_immediate.
// Use this form in code a defer reaches: a return in a block is a
// long-distance return, which a defer body may not run (§6.6).
fn transaction_immediate_if<F>(db: Db) -> bool {
    guard sqlite3_get_autocommit(db.handle) != 0 else { return transaction_if(db, F); }
    guard exec(db, "BEGIN IMMEDIATE") else { return false; }
    var done = false;
    defer {
        if !done {
            save_error(db.handle);
            exec_quiet(db, "ROLLBACK");
        }
    }
    let commit: bool = F();
    guard commit else { return false; }
    done = exec(db, "COMMIT");
    return done;
}

// CREATE TABLE IF NOT EXISTS, one column per field of T (see README.md
// for the types). A field named id of type i64 or Null<i64> becomes
// INTEGER PRIMARY KEY. A table that exists is left as it is.
fn create_table<T>(db: Db, table: const u8[:]) -> bool {
    let sql = create_table_sql<T>(table);
    return exec(db, sql);
}

// The SQL create_table<T> runs.
fn create_table_sql<T>(table: const u8[:]) -> u8[>..] {
    var sql: u8[>..] = [];
    sql.append("CREATE TABLE IF NOT EXISTS ");
    sqlite_adapt::quote_ident(sql, table);
    sql.push('(');
    sqlite_adapt::column_defs<T>(sql);
    sql.push(')');
    return sql;
}

// One row, every field bound. Leave an id: Null<i64> empty to get a new
// rowid, then read it with last_insert_id(db).
fn insert(db: Db, table: const u8[:], row) -> bool {
    var sql: u8[>..] = [];
    sqlite_adapt::insert_sql_for(sql, table, row);
    let s, ok = prepare(db, sql);
    defer finalize(s);
    guard ok else { return false; }
    guard sqlite_adapt::bind_fields(s.handle, row) else { save_error(db.handle); return false; }
    let rc = sqlite3_step(s.handle);
    if rc != DONE { save_error(db.handle); }
    return rc == DONE;
}

// Every row, through one prepared statement, in one transaction.
fn insert_all<T>(db: Db, table: const u8[:], rows: const T[:]) -> bool {
    var sql: u8[>..] = [];
    sqlite_adapt::insert_sql<T>(sql, table);
    let s, ok = prepare(db, sql);
    defer finalize(s);
    guard ok else { return false; }
    return transaction_if(db) {
        var good = true;
        for row in rows {
            sqlite3_reset(s.handle);
            if !sqlite_adapt::bind_fields(s.handle, row) { good = false; break; }
            if sqlite3_step(s.handle) != DONE { good = false; break; }
        }
        good
    };
}

// Runs steps[user_version..] in one transaction, then sets
// PRAGMA user_version to steps.len. Never edit a released step: add one.
fn migrate(db: Db, steps: const u8[:][:]) -> bool {
    let from, ok = query(db, "PRAGMA user_version").value_i64();
    guard ok else { return false; }
    guard from <= steps.len else {
        return fail(str("the database is at version ", from, ", newer than the ", steps.len, " steps given"));
    }
    guard from < steps.len else { return true; }
    return transaction_if(db) {
        var good = true;
        for i in from..steps.len {
            if !exec(db, steps[i]) { good = false; break; }
        }
        if good { good = exec(db, str("PRAGMA user_version = ", steps.len)); }
        good
    };
}

// The PRAGMA user_version migrate keeps.
fn schema_version(db: Db) -> i64, bool {
    return query(db, "PRAGMA user_version").value_i64();
}
