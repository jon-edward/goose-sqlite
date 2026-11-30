// The raw SQLite C API. Each C function is declared once, with its symbol.
// tools/make_system_flavor.sh rewrites the lines between the two markers
// into an extern "sqlite3" { ... } block, so keep one declaration per line.
namespace sqlite;

// BEGIN EXTERNS
extern fn sqlite3_libversion() -> u64 = "sqlite3_libversion";
extern fn sqlite3_libversion_number() -> i32 = "sqlite3_libversion_number";
extern fn sqlite3_open_v2(path: const u8&, db: u64&, flags: i32, vfs: u64) -> i32 = "sqlite3_open_v2";
extern fn sqlite3_close_v2(db: u64) -> i32 = "sqlite3_close_v2";
extern fn sqlite3_exec(db: u64, sql: const u8&, cb: u64, arg: u64, errmsg: u64&) -> i32 = "sqlite3_exec";
extern fn sqlite3_free(p: u64) = "sqlite3_free";
extern fn sqlite3_errcode(db: u64) -> i32 = "sqlite3_errcode";
extern fn sqlite3_extended_errcode(db: u64) -> i32 = "sqlite3_extended_errcode";
extern fn sqlite3_errmsg(db: u64) -> u64 = "sqlite3_errmsg";
extern fn sqlite3_errstr(code: i32) -> u64 = "sqlite3_errstr";
extern fn sqlite3_extended_result_codes(db: u64, on: i32) -> i32 = "sqlite3_extended_result_codes";
extern fn sqlite3_busy_timeout(db: u64, ms: i32) -> i32 = "sqlite3_busy_timeout";
extern fn sqlite3_changes(db: u64) -> i32 = "sqlite3_changes";
extern fn sqlite3_total_changes(db: u64) -> i32 = "sqlite3_total_changes";
extern fn sqlite3_last_insert_rowid(db: u64) -> i64 = "sqlite3_last_insert_rowid";
extern fn sqlite3_get_autocommit(db: u64) -> i32 = "sqlite3_get_autocommit";
extern fn sqlite3_prepare_v2(db: u64, sql: const u8&, n: i32, stmt: u64&, tail: u64) -> i32 = "sqlite3_prepare_v2";
extern fn sqlite3_finalize(s: u64) -> i32 = "sqlite3_finalize";
extern fn sqlite3_reset(s: u64) -> i32 = "sqlite3_reset";
extern fn sqlite3_clear_bindings(s: u64) -> i32 = "sqlite3_clear_bindings";
extern fn sqlite3_step(s: u64) -> i32 = "sqlite3_step";
extern fn sqlite3_bind_parameter_count(s: u64) -> i32 = "sqlite3_bind_parameter_count";
extern fn sqlite3_bind_parameter_index(s: u64, name: const u8&) -> i32 = "sqlite3_bind_parameter_index";
extern fn sqlite3_bind_parameter_name(s: u64, i: i32) -> u64 = "sqlite3_bind_parameter_name";
extern fn sqlite3_bind_null(s: u64, i: i32) -> i32 = "sqlite3_bind_null";
extern fn sqlite3_bind_int64(s: u64, i: i32, v: i64) -> i32 = "sqlite3_bind_int64";
extern fn sqlite3_bind_double(s: u64, i: i32, v: f64) -> i32 = "sqlite3_bind_double";
extern fn sqlite3_bind_text(s: u64, i: i32, p: const u8&, n: i32, d: u64) -> i32 = "sqlite3_bind_text";
extern fn sqlite3_bind_blob(s: u64, i: i32, p: const u8&, n: i32, d: u64) -> i32 = "sqlite3_bind_blob";
extern fn sqlite3_bind_zeroblob(s: u64, i: i32, n: i32) -> i32 = "sqlite3_bind_zeroblob";
extern fn sqlite3_column_count(s: u64) -> i32 = "sqlite3_column_count";
extern fn sqlite3_column_name(s: u64, i: i32) -> u64 = "sqlite3_column_name";
extern fn sqlite3_column_type(s: u64, i: i32) -> i32 = "sqlite3_column_type";
extern fn sqlite3_column_int64(s: u64, i: i32) -> i64 = "sqlite3_column_int64";
extern fn sqlite3_column_double(s: u64, i: i32) -> f64 = "sqlite3_column_double";
extern fn sqlite3_column_text(s: u64, i: i32) -> u64 = "sqlite3_column_text";
extern fn sqlite3_column_blob(s: u64, i: i32) -> u64 = "sqlite3_column_blob";
extern fn sqlite3_column_bytes(s: u64, i: i32) -> i32 = "sqlite3_column_bytes";
extern fn sqlite3_next_stmt(db: u64, s: u64) -> u64 = "sqlite3_next_stmt";
extern fn sqlite3_db_handle(s: u64) -> u64 = "sqlite3_db_handle";
// END EXTERNS

let OK = 0;
let ERROR = 1;
let BUSY = 5;
let CONSTRAINT = 19;
let MISUSE = 21;
let RANGE = 25;
let ROW = 100;
let DONE = 101;
// Not an SQLite code: a struct <-> row mapping error found in Goose code.
let MISMATCH = 1000;

let OPEN_READONLY = 0x1;
let OPEN_READWRITE = 0x2;
let OPEN_CREATE = 0x4;
let OPEN_URI = 0x40;
let OPEN_MEMORY = 0x80;
let OPEN_NOMUTEX = 0x8000;
let OPEN_FULLMUTEX = 0x10000;

let T_INTEGER = 1;
let T_FLOAT = 2;
let T_TEXT = 3;
let T_BLOB = 4;
let T_NULL = 5;

// SQLITE_TRANSIENT: SQLite copies bound bytes before the bind returns.
let TRANSIENT: u64 = 0xFFFFFFFFFFFFFFFF;
// Bound for empty text, so no element of an empty slice is ever taken.
let EMPTY_C = "\0";
