// goose_sqlite: SQLite for Goose. Entry module of the package `sqlite`.
//
// Every function that can fail returns a trailing bool, true on success.
// After a false, error(db) or message(db) says why.
namespace sqlite;

import ffi;
import exception;
import .raw;
import .adapt;
import .query;
import .schema;

// A connection. Copies share one handle: close it once.
struct Db { handle: u64 }
// A prepared statement and its connection. Copies share one handle.
struct Stmt { handle: u64, db: u64 }
// The current row of a statement. Valid only inside an each() block.
struct Row { stmt: u64 }
// code is the primary result code (SQLITE_CONSTRAINT), extended the full
// one (SQLITE_CONSTRAINT_UNIQUE). MISMATCH for a mapping error.
struct Error { code: i32, extended: i32, message: u8[] }
// Planned for v2: a Busy variant. Adding it in 1.x would break every
// exhaustive match on Step; use is_busy(db) after Failed meanwhile.
enum Step { Row, Done, Failed }

// A nullable column value. Goose optionals are references, so a row
// stores its NULL flag beside the value.
struct Null<T> { has: bool, v: T }
// A BLOB column. A plain u8[] field maps to TEXT.
struct Blob { bytes: u8[] }
// A BLOB parameter that borrows its bytes, so binding it copies nothing
// onto the data stack: .arg(sqlite::blob_ref(bytes)). For binding only;
// read BLOB columns into Blob.
struct BlobRef { bytes: const u8[:] }

fn none<T>() -> Null<T> { Null<T> { has: false, .. } }
fn some<T>(v: T) -> Null<T> { Null<T> { has: true, v: v } }
fn some(v: const u8[:]) -> Null<u8[]> { Null<u8[]> { has: true, v: v } }
fn some(v: const Blob&) -> Null<Blob> { Null<Blob> { has: true, v: Blob { bytes: copy(v.bytes) } } }
fn blob(bytes: const u8[:]) -> Blob { Blob { bytes: bytes } }
fn blob_ref(bytes: const u8[:]) -> BlobRef { BlobRef { bytes } }

// The last mapping error (a mismatch found in Goose code, which SQLite
// knows nothing of), or a saved SQLite error. Code 0: none. local_db is
// the connection it belongs to; call_db is the connection of the call in
// progress. A call clears only its own connection's error.
var local_code: i32 = 0;
var local_extended: i32 = 0;
var local_db: u64 = 0;
var call_db: u64 = 0;
// Never shrunk: shrinking a global array is checked against every slice
// alive in the caller, so it would reject callers holding unrelated u8
// views. local_len is the message's length.
var local_error: u8[>..];
var local_len: i64 = 0;

fn set_local(msg: const u8[:]) {
    for ch, i in msg {
        if i < local_error.len { local_error[i] = ch; } else { local_error.push(ch); }
    }
    local_len = msg.len;
}

// Starts a call on connection db.
fn begin(db: u64) {
    call_db = db;
    guard local_db == db else { return; }
    local_code = 0;
    local_extended = 0;
    local_len = 0;
}

// true if db has a saved error
fn has_local(db: u64) -> bool { local_code != 0 && local_db == db }

fn fail(msg: const u8[:]) -> bool {
    local_db = call_db;
    local_code = MISMATCH;
    local_extended = MISMATCH;
    set_local(msg);
    return false;
}

// Keeps the current SQLite error, so a later cleanup statement (a
// rollback) does not replace it.
fn save_error(db: u64) {
    guard !has_local(db) else { return; }
    let code = sqlite3_errcode(db);
    guard code != OK else { return; }
    local_db = db;
    local_code = code & 0xFF;
    local_extended = sqlite3_extended_errcode(db);
    let msg = ffi::cstr(sqlite3_errmsg(db));
    set_local(msg);
}

fn cstring(out: u8[>..]&, s: const u8[:]) {
    out.append(s);
    out.push(0);
}

// --- Opening and closing ---

// SQLite usually returns a handle even when open fails, so the Db comes
// back with false and error(db) still works. Always defer close(db).
fn open(path: const u8[:], flags: i32 = OPEN_READWRITE | OPEN_CREATE) -> Db, bool {
    var p: u8[>..] = [];
    cstring(p, path);
    var h: u64 = 0;
    let rc = sqlite3_open_v2(p[0], h, flags, 0);
    begin(h);
    if h != 0 { sqlite3_extended_result_codes(h, 1); }
    return Db { h }, rc == OK;
}

fn open_memory() -> Db, bool { return open(":memory:"); }

// Closing handle 0 does nothing. Unfinalized statements keep the
// connection alive until they are finalized (sqlite3_close_v2).
fn close(db: Db) -> bool {
    guard db.handle != 0 else { return true; }
    return sqlite3_close_v2(db.handle) == OK;
}

// close, then sets db.handle to 0 so a second close of this variable does
// nothing. Copies of db still hold the old handle. (A by-reference
// overload of close would make close(db) ambiguous, hence the name.)
fn close_and_clear(db: Db&) -> bool {
    guard close(db) else { return false; }
    db.handle = 0;
    return true;
}

// F(db), then close on every way out. Returns false, without calling F,
// if open fails.
fn with_db<F>(path: const u8[:]) -> bool {
    let db, ok = open(path);
    defer close(db);
    guard ok else { return false; }
    F(db);
    return true;
}

// --- Running SQL ---

// One or more statements, no parameters.
fn exec(db: Db, sql: const u8[:]) -> bool {
    begin(db.handle);
    var p: u8[>..] = [];
    cstring(p, sql);
    var err: u64 = 0;
    let rc = sqlite3_exec(db.handle, p[0], 0, 0, err);
    if err != 0 { sqlite3_free(err); }
    return rc == OK;
}

// One statement with :name parameters bound from the fields of params.
fn exec_named(db: Db, sql: const u8[:], params) -> bool {
    return query(db, sql).named(params).exec();
}

fn changes(db: Db) -> i64 { sqlite3_changes(db.handle) }
fn total_changes(db: Db) -> i64 { sqlite3_total_changes(db.handle) }
fn last_insert_id(db: Db) -> i64 { sqlite3_last_insert_rowid(db.handle) }
fn in_transaction(db: Db) -> bool { sqlite3_get_autocommit(db.handle) == 0 }

// --- Prepared statements ---

// Only the first statement in sql is prepared.
fn prepare(db: Db, sql: const u8[:]) -> Stmt, bool {
    begin(db.handle);
    var h: u64 = 0;
    if sql.len > 0x7FFFFFFF { return Stmt { 0, db.handle }, fail("SQL text longer than 2 GB"); }
    let rc = if sql.len == 0 { sqlite3_prepare_v2(db.handle, EMPTY_C[0], 0, h, 0) }
             else { sqlite3_prepare_v2(db.handle, sql[0], sql.len as i32, h, 0) };
    return Stmt { h, db.handle }, rc == OK;
}

fn finalize(s: Stmt) -> bool { sqlite3_finalize(s.handle) == OK }

// finalize, then sets s.handle to 0. sqlite3_finalize frees the statement
// even when it returns an error, so the handle is cleared either way.
// Finalizing handle 0 does nothing.
fn finalize_and_clear(s: Stmt&) -> bool {
    let ok = finalize(s);
    s.handle = 0;
    return ok;
}

// Ready to run again, with every parameter unbound.
fn reset(s: Stmt) -> bool {
    let rc = sqlite3_reset(s.handle);
    sqlite3_clear_bindings(s.handle);
    return rc == OK;
}

// Binds v to parameter i (1-based).
fn bind(s: Stmt, i: i64, v) -> bool {
    begin(s.db);
    guard i >= 1 && i <= 0x7FFFFFFF else { return fail(str("parameter index ", i, " is out of range")); }
    return sqlite_adapt::bind_any(s.handle, i as i32, v);
}

// name includes its prefix, for example ":id".
fn bind_named(s: Stmt, name: const u8[:], v) -> bool {
    begin(s.db);
    var p: u8[>..] = [];
    cstring(p, name);
    let i = sqlite3_bind_parameter_index(s.handle, p[0]);
    guard i > 0 else { return fail(str("no parameter named ", name)); }
    return sqlite_adapt::bind_any(s.handle, i, v);
}

// Binds :field for each field of v that has a parameter in the statement.
fn bind_struct(s: Stmt, v) -> bool {
    begin(s.db);
    return sqlite_adapt::bind_struct(s.handle, v);
}

fn step(s: Stmt) -> Step {
    let rc = sqlite3_step(s.handle);
    if rc == ROW { return Step.Row; }
    if rc == DONE { return Step.Done; }
    return Step.Failed;
}

// --- Rows (inside each) ---

fn columns(r: Row) -> i64 { sqlite3_column_count(r.stmt) }

// The index of the column with this name, or -1.
fn index(r: Row, name: const u8[:]) -> i64 { sqlite_adapt::find_column(r.stmt, name) }

// T_INTEGER, T_FLOAT, T_TEXT, T_BLOB or T_NULL.
fn kind(r: Row, i: i64) -> i32 { sqlite3_column_type(r.stmt, i as i32) }
fn is_null(r: Row, i: i64) -> bool { kind(r, i) == T_NULL }
fn int(r: Row, i: i64) -> i64 { sqlite3_column_int64(r.stmt, i as i32) }
fn real(r: Row, i: i64) -> f64 { sqlite3_column_double(r.stmt, i as i32) }

// Appends the column's text to out.
fn text(r: Row, i: i64, out: u8[>..]&) { sqlite_adapt::column_text(r.stmt, i as i32, out); }
fn text(r: Row, i: i64) -> u8[>..] {
    var out: u8[>..] = [];
    sqlite_adapt::column_text(r.stmt, i as i32, out);
    return out;
}

// Appends the column's bytes to out.
fn blob(r: Row, i: i64, out: u8[>..]&) { sqlite_adapt::column_blob(r.stmt, i as i32, out); }

// Appends the column's text to a u8[..N]. If it does not fit, appends
// nothing and returns false with a mapping error.
fn text<B>(r: Row, i: i64, out: B&) -> bool {
    var t: u8[>..] = [];
    sqlite_adapt::column_text(r.stmt, i as i32, t);
    return append_bounded(r, i, out, t, "text");
}

// Appends the column's bytes to a u8[..N], as text<B> does.
fn blob<B>(r: Row, i: i64, out: B&) -> bool {
    var t: u8[>..] = [];
    sqlite_adapt::column_blob(r.stmt, i as i32, t);
    return append_bounded(r, i, out, t, "blob");
}

fn append_bounded<B>(r: Row, i: i64, out: B&, t: const u8[:], what: const u8[:]) -> bool {
    let held: const u8[:] = out;    // u8 arrays only; u8[>..] takes the overloads above
    begin(sqlite3_db_handle(r.stmt));
    guard held.len + t.len <= out.cap else {
        return fail(str("column ", i, " ", what, " of ", t.len, " bytes does not fit: ",
                        out.cap - held.len, " of ", out.cap, " bytes free"));
    }
    out.append(t);
    return true;
}

// The whole row as a T, columns matched to fields by name (§7 of the
// design). false on a mapping error.
fn get<T>(r: Row) -> T, bool {
    begin(sqlite3_db_handle(r.stmt));
    return sqlite_adapt::get<T>(r.stmt);
}

// --- Errors ---

// Read right after the failed call: the next call replaces it.
fn error(db: Db) -> Error {
    if has_local(db.handle) {
        return Error { code: local_code, extended: local_extended, message: local_error[..local_len] };
    }
    return Error {
        code: sqlite3_errcode(db.handle) & 0xFF,
        extended: sqlite3_extended_errcode(db.handle),
        message: ffi::cstr(sqlite3_errmsg(db.handle)),
    };
}

// "sqlite: <message> (code <extended code>)"
fn message(db: Db) -> u8[>..] {
    let e = error(db);
    return str("sqlite: ", e.message, " (code ", e.extended, ")");
}

// true if the last failure on db was SQLITE_BUSY: another connection
// holds a lock, and busy_timeout ran out. Planned for v2 as a Step.Busy
// variant; adding a variant in 1.x would break exhaustive matches on Step.
fn is_busy(db: Db) -> bool {
    if has_local(db.handle) { return local_code == BUSY; }
    return (sqlite3_errcode(db.handle) & 0xFF) == BUSY;
}

// Aborts with message(db) when !ok.
fn check(db: Db, ok: bool) {
    if !ok { abort(message(db)); }
}

// Throws error(db) when !ok. Every caller must be inside
// exception::try<sqlite::Error>.
fn ensure(db: Db, ok) {    // generic, so it is checked only where called
    if !ok { exception::throw(error(db)); }
}

// --- Settings ---

fn busy_timeout(db: Db, ms: i64) -> bool {
    begin(db.handle);
    guard ms >= 0 && ms <= 0x7FFFFFFF else { return fail("busy timeout out of range"); }
    return sqlite3_busy_timeout(db.handle, ms as i32) == OK;
}
fn wal(db: Db) -> bool { exec(db, "PRAGMA journal_mode=WAL") }
fn foreign_keys(db: Db, on: bool) -> bool {
    exec(db, if on { "PRAGMA foreign_keys=ON" } else { "PRAGMA foreign_keys=OFF" })
}
fn version() -> u8[>..] { ffi::cstr(sqlite3_libversion()) }

// --- Null and Blob adapters. The rest are in adapt.goose. A UFCS call on
// a field value finds these in this namespace, and finds the others in
// sqlite_adapt. ---

fn bind_value<T>(v: const Null<T>&, s: u64, i: i32) -> bool {
    if v.has { return sqlite_adapt::bind_any(s, i, v.v); }
    return sqlite3_bind_null(s, i) == OK;
}

fn bind_value(v: const Blob&, s: u64, i: i32) -> bool { bind_bytes(s, i, v.bytes) }
fn bind_value(v: const BlobRef&, s: u64, i: i32) -> bool { bind_bytes(s, i, v.bytes) }

fn bind_bytes(s: u64, i: i32, bytes: const u8[:]) -> bool {
    if bytes.len == 0 { return sqlite3_bind_zeroblob(s, i, 0) == OK; }
    guard bytes.len <= 0x7FFFFFFF else { return fail(str("parameter ", i, ": blob longer than 2 GB")); }
    return sqlite3_bind_blob(s, i, bytes[0], bytes.len as i32, TRANSIENT) == OK;
}

fn read_field<T>(p: const Null<T>&, c: sqlite_adapt::Cursor&, col: i32, name: const u8[:], fallback: bool) -> Null<T> {
    if col < 0 || sqlite3_column_type(c.stmt, col) == T_NULL {
        return Null<T> { has: false, v: copy(p.v) };
    }
    return Null<T> { has: true, v: sqlite_adapt::read_any(p.v, c, col, name, false) };
}

fn read_field(p: const Blob&, c: sqlite_adapt::Cursor&, col: i32, name: const u8[:], fallback: bool) -> Blob {
    guard sqlite_adapt::has_value(c, col, name, "Blob", fallback) else { return Blob { bytes: copy(p.bytes) }; }
    let k = sqlite3_column_type(c.stmt, col);
    guard k == T_BLOB || k == T_TEXT else {
        sqlite_adapt::wrong_class(c, name, k, "Blob");
        return Blob { bytes: copy(p.bytes) };
    }
    var out: u8[>..] = [];
    sqlite_adapt::column_blob(c.stmt, col, out);
    return Blob { bytes: out };
}

fn column_info<T>(p: const Null<T>&) -> sqlite_adapt::ColumnInfo {
    var info = sqlite_adapt::info_any(p.v);
    info.nullable = true;
    return info;
}

fn column_info(p: const Blob&) -> sqlite_adapt::ColumnInfo {
    sqlite_adapt::ColumnInfo { sql: "BLOB", nullable: false, int64: false }
}

fn column_info(p: const BlobRef&) -> sqlite_adapt::ColumnInfo {
    sqlite_adapt::ColumnInfo { sql: "BLOB", nullable: false, int64: false }
}
