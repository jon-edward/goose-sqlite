// The query chain: query(db, sql).arg(a).arg(b).all(out), or .exec(),
// .one<T>(), .each() { row => ... }, .value_i64() and kin.
//
// The first failure, in prepare or in a bind, sets failed; later arg calls
// do nothing, and the final call returns false. A final call always
// finalizes an owned statement, or resets a reused one. End every chain
// with a final call: an owned statement that never reaches one is never
// finalized.
namespace sqlite;

struct Query { handle: u64, db: u64, next: i32, failed: bool, owned: bool, by_name: bool }

// Prepares sql. The chain owns the statement.
fn query(db: Db, sql: const u8[:]) -> Query {
    let s, ok = prepare(db, sql);
    return Query { handle: s.handle, db: db.handle, next: 1, failed: !ok, owned: true, by_name: false };
}

// Runs a prepared statement again. The final call resets it and clears
// its bindings instead of finalizing it.
fn query(s: Stmt) -> Query {
    begin(s.db);
    sqlite3_reset(s.handle);
    sqlite3_clear_bindings(s.handle);
    return Query { handle: s.handle, db: s.db, next: 1, failed: false, owned: false, by_name: false };
}

// Binds v to the next positional parameter.
fn arg(q: Query, v) -> Query {
    guard !q.failed else { return q; }
    call_db = q.db;
    var r = q;
    if !sqlite_adapt::bind_any(r.handle, r.next, v) {
        save_error(r.db);
        r.failed = true;
    }
    r.next += 1;
    return r;
}

// Binds each :field parameter from the fields of params.
fn named(q: Query, params) -> Query {
    guard !q.failed else { return q; }
    call_db = q.db;
    var r = q;
    r.by_name = true;
    if !sqlite_adapt::bind_struct(r.handle, params) {
        save_error(r.db);
        r.failed = true;
    }
    return r;
}

fn finish(q: Query) {
    if q.owned {
        sqlite3_finalize(q.handle);
    } else {
        sqlite3_reset(q.handle);
        sqlite3_clear_bindings(q.handle);
    }
}

// false if the chain failed or the positional argument count is wrong.
fn ready(q: Query) -> bool {
    call_db = q.db;
    guard !q.failed else { return false; }
    guard !q.by_name && q.handle != 0 else { return true; }
    let want = sqlite3_bind_parameter_count(q.handle);
    guard q.next - 1 == want else {
        return fail(str("the statement has ", want, " parameters, the chain bound ", q.next - 1));
    }
    return true;
}

// Steps once. Keeps the error, which finalize would otherwise reset.
fn step_raw(q: Query) -> i32 {
    let rc = sqlite3_step(q.handle);
    if rc != ROW && rc != DONE { save_error(q.db); }
    return rc;
}

// Runs the statement to the end, ignoring rows.
fn exec(q: Query) -> bool {
    defer finish(q);
    guard ready(q) else { return false; }
    guard q.handle != 0 else { return true; }
    loop {
        let rc = step_raw(q);
        if rc == ROW { continue; }
        return rc == DONE;
    }
}

// Appends one T per row. On false, out may hold the rows read so far,
// including the one that failed.
fn all<T>(q: Query, out: T[>..]&) -> bool {
    defer finish(q);
    guard ready(q) else { return false; }
    guard q.handle != 0 else { return true; }
    let ok = sqlite_adapt::collect(q.handle, out);
    if !ok { save_error(q.db); }
    return ok;
}

// The first column of each row.
fn all(q: Query, out: i64[>..]&) -> bool {
    defer finish(q);
    guard ready(q) else { return false; }
    guard q.handle != 0 else { return true; }
    loop {
        let rc = step_raw(q);
        if rc != ROW { return rc == DONE; }
        let v, ok = first_i64(q);
        guard ok else { return false; }
        out.push(v);
    }
}

fn all(q: Query, out: f64[>..]&) -> bool {
    defer finish(q);
    guard ready(q) else { return false; }
    guard q.handle != 0 else { return true; }
    loop {
        let rc = step_raw(q);
        if rc != ROW { return rc == DONE; }
        let v, ok = first_f64(q);
        guard ok else { return false; }
        out.push(v);
    }
}

fn all(q: Query, out: u8[][>..]&) -> bool {
    defer finish(q);
    guard ready(q) else { return false; }
    guard q.handle != 0 else { return true; }
    loop {
        let rc = step_raw(q);
        if rc != ROW { return rc == DONE; }
        guard first_is(q, T_TEXT, "u8[]") else { return false; }
        out.push(text(Row { q.handle }, 0));
    }
}

// The first row as a T: value, found, ok.
fn one<T>(q: Query) -> T, bool, bool {
    defer finish(q);
    guard ready(q) else { return T { .. }, false, false; }
    guard q.handle != 0 else { return T { .. }, false, true; }
    let rc = step_raw(q);
    guard rc == ROW else { return T { .. }, false, rc == DONE; }
    let v, ok = sqlite_adapt::get<T>(q.handle);
    return v, true, ok;
}

// F(row) for each row. Row is valid only inside the block.
fn each<F>(q: Query) -> bool {
    defer finish(q);
    guard ready(q) else { return false; }
    guard q.handle != 0 else { return true; }
    loop {
        let rc = step_raw(q);
        if rc != ROW { return rc == DONE; }
        F(Row { q.handle });
    }
}

fn first_is(q: Query, want: i32, tname: const u8[:]) -> bool {
    guard sqlite3_column_count(q.handle) > 0 else { return fail("the statement returns no columns"); }
    let k = sqlite3_column_type(q.handle, 0);
    if k == want || (want == T_FLOAT && k == T_INTEGER) { return true; }
    var name: u8[>..] = [];
    ffi::cstr(sqlite3_column_name(q.handle, 0), name);
    return fail(str("column \"", name, "\" is ", sqlite_adapt::class_name(k), ", wanted ", tname));
}

fn first_i64(q: Query) -> i64, bool {
    guard first_is(q, T_INTEGER, "i64") else { return 0, false; }
    return sqlite3_column_int64(q.handle, 0), true;
}

fn first_f64(q: Query) -> f64, bool {
    guard first_is(q, T_FLOAT, "f64") else { return 0.0, false; }
    return sqlite3_column_double(q.handle, 0), true;
}

// The first column of the first row. No row, or NULL, is a mapping error.
fn value_i64(q: Query) -> i64, bool {
    defer finish(q);
    guard ready(q) else { return 0, false; }
    guard q.handle != 0 && step_raw(q) == ROW else { return 0, no_row(q.db); }
    return first_i64(q);
}

fn value_f64(q: Query) -> f64, bool {
    defer finish(q);
    guard ready(q) else { return 0.0, false; }
    guard q.handle != 0 && step_raw(q) == ROW else { return 0.0, no_row(q.db); }
    return first_f64(q);
}

// Appends the text to out.
fn value_text(q: Query, out: u8[>..]&) -> bool {
    defer finish(q);
    guard ready(q) else { return false; }
    guard q.handle != 0 && step_raw(q) == ROW else { return no_row(q.db); }
    guard first_is(q, T_TEXT, "u8[]") else { return false; }
    sqlite_adapt::column_text(q.handle, 0, out);
    return true;
}

// false; a mapping error unless SQLite already reported one
fn no_row(db: u64) -> bool {
    guard !has_local(db) else { return false; }
    return fail("the query returned no rows");
}
