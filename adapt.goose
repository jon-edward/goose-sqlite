// Struct <-> row mapping. The code that dispatches on a field's type lives
// in this namespace: a UFCS call such as v.bind_value(...) then finds the
// overloads below for scalars and text, and the Null and Blob overloads in
// namespace sqlite, since a UFCS call looks in the receiver type's
// namespace first. Overload sets never merge across namespaces, so the
// generic limited-text overload here cannot tie with Null<T>.
namespace sqlite_adapt;

import ffi;

let MAX_FIELDS = 64;

// Column positions of a statement's result, one per field of the struct
// being read, and the field being read. A row is built in place, and
// nothing may change the global error text while it is, so the first
// mapping error of a row is noted here and reported after it is built.
struct Cursor {
    stmt: u64, cols: i32[MAX_FIELDS], k: i64,
    err: i32, name: const u8[:], tname: const u8[:], class: i32, value: i64, size: i64,
}

let E_MISSING = 1;
let E_NULL = 2;
let E_CLASS = 3;
let E_RANGE = 4;
let E_LONG = 5;

fn note(c: Cursor&, err: i32, name: const u8[:], tname: const u8[:]) {
    guard c.err == 0 else { return; }
    c.err = err;
    c.name = name;
    c.tname = tname;
}

// Turns a noted error into the mapping error. false if there was one.
fn report(c: Cursor&) -> bool {
    guard c.err != 0 else { return true; }
    let n = c.name;
    let t = c.tname;
    if c.err == E_MISSING { return fail(str("no column \"", n, "\" for field ", n, " (", t, ")")); }
    if c.err == E_NULL { return fail(str("column \"", n, "\" is NULL, field ", n, " is ", t)); }
    if c.err == E_CLASS { return fail(str("column \"", n, "\" is ", class_name(c.class), ", field ", n, " is ", t)); }
    if c.err == E_RANGE { return fail(str("column \"", n, "\" value ", c.value, " does not fit field ", n, " (", t, ")")); }
    return fail(str("column \"", n, "\" text of ", c.value, " bytes does not fit field ", n, " (u8[..", c.size, "])"));
}

struct ColumnInfo { sql: const u8[:], nullable: bool, int64: bool }

fn fail(msg: const u8[:]) -> bool { sqlite::fail(msg) }
fn failed() -> bool { sqlite::local_code != 0 }

// --- Binding ---

fn bind_any(s: u64, i: i32, v) -> bool { v.bind_value(s, i) }

fn bind_int(s: u64, i: i32, v: i64) -> bool { sqlite::sqlite3_bind_int64(s, i, v) == sqlite::OK }

fn bind_value(v: i64, s: u64, i: i32) -> bool { bind_int(s, i, v) }
fn bind_value(v: i32, s: u64, i: i32) -> bool { bind_int(s, i, v) }
fn bind_value(v: i16, s: u64, i: i32) -> bool { bind_int(s, i, v) }
fn bind_value(v: i8, s: u64, i: i32) -> bool { bind_int(s, i, v) }
fn bind_value(v: u32, s: u64, i: i32) -> bool { bind_int(s, i, v) }
fn bind_value(v: u16, s: u64, i: i32) -> bool { bind_int(s, i, v) }
fn bind_value(v: u8, s: u64, i: i32) -> bool { bind_int(s, i, v) }
fn bind_value(v: u64, s: u64, i: i32) -> bool {
    guard v <= 9223372036854775807 else {
        return fail(str("parameter ", i, ": u64 value ", v, " does not fit an INTEGER"));
    }
    return bind_int(s, i, v as i64);
}
fn bind_value(v: bool, s: u64, i: i32) -> bool { bind_int(s, i, if v { 1 } else { 0 }) }
fn bind_value(v: f64, s: u64, i: i32) -> bool { sqlite::sqlite3_bind_double(s, i, v) == sqlite::OK }
fn bind_value(v: f32, s: u64, i: i32) -> bool { sqlite::sqlite3_bind_double(s, i, v) == sqlite::OK }

// Every u8 array and slice is TEXT.
fn bind_value(v: const u8[:], s: u64, i: i32) -> bool {
    if v.len == 0 {
        return sqlite::sqlite3_bind_text(s, i, sqlite::EMPTY_C[0], 0, sqlite::TRANSIENT) == sqlite::OK;
    }
    guard v.len <= 0x7FFFFFFF else { return fail(str("parameter ", i, ": text longer than 2 GB")); }
    return sqlite::sqlite3_bind_text(s, i, v[0], v.len as i32, sqlite::TRANSIENT) == sqlite::OK;
}

// :field for each field that has a parameter; every parameter must be bound.
fn bind_struct<T>(s: u64, v: const T&) -> bool {
    var bound: i32 = 0;
    var p: u8[>..] = [];
    const for <N, A> in fields<T> {
        p.clear();
        p.push(':');
        p.append(N);
        p.push(0);
        let i = sqlite::sqlite3_bind_parameter_index(s, p[0]);
        if i > 0 {
            if !bind_any(s, i, v.A) { return false; }
            bound++;
        }
    }
    let total = sqlite::sqlite3_bind_parameter_count(s);
    guard bound < total else { return true; }
    for i: i32 in 1..total + 1 {
        let name = ffi::cstr(sqlite::sqlite3_bind_parameter_name(s, i));
        if !has_parameter<T>(name) {
            if name.len == 0 { return fail(str("parameter ?", i, " has no name, so no field binds it")); }
            return fail(str("parameter ", name, " matches no field"));
        }
    }
    return true;
}

fn has_parameter<T>(name: const u8[:]) -> bool {
    const for <N, A> in fields<T> {
        if name.len == N.len + 1 && name[0] == ':' && name[1..] == N { return true; }
    }
    return false;
}

// --- Reading columns ---

fn column_text(s: u64, col: i32, out: u8[>..]&) {
    // text before bytes: the order SQLite documents
    let p = sqlite::sqlite3_column_text(s, col);
    let n = sqlite::sqlite3_column_bytes(s, col);
    ffi::bytes(p, n, out);
}

fn column_blob(s: u64, col: i32, out: u8[>..]&) {
    let p = sqlite::sqlite3_column_blob(s, col);
    let n = sqlite::sqlite3_column_bytes(s, col);
    ffi::bytes(p, n, out);    // a zero-length blob is a null pointer: appends nothing
}

// exact, case-sensitive; first match wins; -1 if none
fn find_column(s: u64, name: const u8[:]) -> i32 {
    let n = sqlite::sqlite3_column_count(s);
    var buf: u8[>..] = [];
    for i: i32 in 0..n {
        buf.clear();
        ffi::cstr(sqlite::sqlite3_column_name(s, i), buf);
        if buf == name { return i; }
    }
    return -1;
}

fn field_columns<T>(c: Cursor&) {
    var k = 0;
    const for <N, A> in fields<T> {
        assert(k < MAX_FIELDS);
        c.cols[k] = find_column(c.stmt, N);
        k++;
    }
}

fn next_col(c: Cursor&) -> i32 {
    let col = c.cols[c.k];
    c.k++;
    return col;
}

fn class_name(k: i32) -> const u8[:] {
    match k {
        sqlite::T_INTEGER => "INTEGER",
        sqlite::T_FLOAT => "FLOAT",
        sqlite::T_TEXT => "TEXT",
        sqlite::T_BLOB => "BLOB",
        sqlite::T_NULL => "NULL",
        _ => "unknown",
    }
}

fn wrong_class(c: Cursor&, name: const u8[:], k: i32, tname: const u8[:]) {
    guard c.err == 0 else { return; }
    note(c, E_CLASS, name, tname);
    c.class = k;
}

// true if the column has a value to read. Otherwise the caller uses the
// field's default (fallback) or records a mapping error.
fn has_value(c: Cursor&, col: i32, name: const u8[:], tname: const u8[:], fallback: bool) -> bool {
    if col < 0 {
        if !fallback { note(c, E_MISSING, name, tname); }
        return false;
    }
    if sqlite::sqlite3_column_type(c.stmt, col) == sqlite::T_NULL {
        if !fallback { note(c, E_NULL, name, tname); }
        return false;
    }
    return true;
}

// The column as an integer in [lo, hi]; false records a mapping error.
fn read_int(c: Cursor&, col: i32, name: const u8[:], tname: const u8[:], lo: i64, hi: i64) -> i64, bool {
    let k = sqlite::sqlite3_column_type(c.stmt, col);
    guard k == sqlite::T_INTEGER else { wrong_class(c, name, k, tname); return 0, false; }
    let v = sqlite::sqlite3_column_int64(c.stmt, col);
    guard v >= lo && v <= hi else {
        if c.err == 0 { note(c, E_RANGE, name, tname); c.value = v; }
        return 0, false;
    }
    return v, true;
}

fn read_real(c: Cursor&, col: i32, name: const u8[:], tname: const u8[:]) -> f64, bool {
    let k = sqlite::sqlite3_column_type(c.stmt, col);
    guard k == sqlite::T_FLOAT || k == sqlite::T_INTEGER else { wrong_class(c, name, k, tname); return 0.0, false; }
    return sqlite::sqlite3_column_double(c.stmt, col), true;
}

fn read_any(p, c: Cursor&, col: i32, name: const u8[:], fallback: bool) {
    return p.read_field(c, col, name, fallback);
}

fn read_field(p: i64, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> i64 {
    guard has_value(c, col, name, "i64", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "i64", -9223372036854775808, 9223372036854775807);
    return if ok { v } else { p };
}
fn read_field(p: i32, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> i32 {
    guard has_value(c, col, name, "i32", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "i32", -2147483648, 2147483647);
    return if ok { v as i32 } else { p };
}
fn read_field(p: i16, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> i16 {
    guard has_value(c, col, name, "i16", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "i16", -32768, 32767);
    return if ok { v as i16 } else { p };
}
fn read_field(p: i8, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> i8 {
    guard has_value(c, col, name, "i8", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "i8", -128, 127);
    return if ok { v as i8 } else { p };
}
fn read_field(p: u64, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> u64 {
    guard has_value(c, col, name, "u64", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "u64", 0, 9223372036854775807);
    return if ok { v as u64 } else { p };
}
fn read_field(p: u32, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> u32 {
    guard has_value(c, col, name, "u32", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "u32", 0, 4294967295);
    return if ok { v as u32 } else { p };
}
fn read_field(p: u16, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> u16 {
    guard has_value(c, col, name, "u16", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "u16", 0, 65535);
    return if ok { v as u16 } else { p };
}
fn read_field(p: u8, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> u8 {
    guard has_value(c, col, name, "u8", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "u8", 0, 255);
    return if ok { v as u8 } else { p };
}
fn read_field(p: bool, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> bool {
    guard has_value(c, col, name, "bool", fallback) else { return p; }
    let v, ok = read_int(c, col, name, "bool", -9223372036854775808, 9223372036854775807);
    return if ok { v != 0 } else { p };
}
fn read_field(p: f64, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> f64 {
    guard has_value(c, col, name, "f64", fallback) else { return p; }
    let v, ok = read_real(c, col, name, "f64");
    return if ok { v } else { p };
}
fn read_field(p: f32, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> f32 {
    guard has_value(c, col, name, "f32", fallback) else { return p; }
    let v, ok = read_real(c, col, name, "f32");
    return if ok { v as f32 } else { p };
}

fn read_field(p: const u8[]&, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> u8[>..] {
    var out: u8[>..] = [];
    guard has_value(c, col, name, "u8[]", fallback) else { out.append(p); return out; }
    let k = sqlite::sqlite3_column_type(c.stmt, col);
    guard k == sqlite::T_TEXT else { wrong_class(c, name, k, "u8[]"); out.append(p); return out; }
    column_text(c.stmt, col, out);
    return out;
}

// u8[..N] for any N. Any other type with no overload above also lands
// here and is rejected by the first line.
fn read_field<B>(p: const B&, c: Cursor&, col: i32, name: const u8[:], fallback: bool) -> B {
    let text_only: const u8[:] = p;    // a field type with no mapping: see the type table in README.md
    var out: B = [];
    guard has_value(c, col, name, "u8[..N]", fallback) else { out.append(text_only); return out; }
    let k = sqlite::sqlite3_column_type(c.stmt, col);
    guard k == sqlite::T_TEXT else { wrong_class(c, name, k, "u8[..N]"); out.append(text_only); return out; }
    var t: u8[>..] = [];
    column_text(c.stmt, col, t);
    guard t.len <= out.cap else {
        if c.err == 0 { note(c, E_LONG, name, "u8[..N]"); c.value = t.len; c.size = out.cap; }
        out.append(text_only);
        return out;
    }
    out.append(t);
    return out;
}

// One row as a T. A field with a default keeps it for a missing or NULL
// column; any other field gives a mapping error there.
fn row_value<T>(c: Cursor&, proto: const T&) -> T {
    c.k = 0;
    return T {
        const for <N, A> in fields<T> {
            const if has_default<A> { A: proto.A.read_field(c, next_col(c), N, true), }
            else { A: proto.A.read_field(c, next_col(c), N, false), }
        }
    };
}

// Steps s to the end, appending one T per row.
fn collect<T>(s: u64, out: T[>..]&) -> bool {
    var c = Cursor { stmt: s, .. };
    field_columns<T>(c);
    let proto = T { .. };
    loop {
        let rc = sqlite::sqlite3_step(s);
        if rc == sqlite::ROW {
            out.push(row_value(c, proto));
            guard report(c) else { return false; }
            continue;
        }
        return rc == sqlite::DONE;
    }
}

fn get<T>(s: u64) -> T, bool {
    var c = Cursor { stmt: s, .. };
    field_columns<T>(c);
    let proto = T { .. };
    let v = row_value(c, proto);
    return v, report(c);
}

// --- Schema ---

fn info_any(p) -> ColumnInfo { p.column_info() }

fn column_info(p: i64) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: true } }
fn column_info(p: i32) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: false } }
fn column_info(p: i16) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: false } }
fn column_info(p: i8) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: false } }
fn column_info(p: u64) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: false } }
fn column_info(p: u32) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: false } }
fn column_info(p: u16) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: false } }
fn column_info(p: u8) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: false } }
fn column_info(p: bool) -> ColumnInfo { ColumnInfo { sql: "INTEGER", nullable: false, int64: false } }
fn column_info(p: f64) -> ColumnInfo { ColumnInfo { sql: "REAL", nullable: false, int64: false } }
fn column_info(p: f32) -> ColumnInfo { ColumnInfo { sql: "REAL", nullable: false, int64: false } }
fn column_info(p: const u8[:]) -> ColumnInfo { ColumnInfo { sql: "TEXT", nullable: false, int64: false } }

fn quote_ident(out: u8[>..]&, name: const u8[:]) {
    out.push('"');
    for ch in name {
        if ch == '"' { out.push('"'); }
        out.push(ch);
    }
    out.push('"');
}

// "f1" TYPE [NOT NULL | PRIMARY KEY], ... for each field of T
fn column_defs<T>(out: u8[>..]&) {
    let proto = T { .. };
    var first = true;
    const for <N, A> in fields<T> {
        if !first { out.append(", "); }
        first = false;
        let info = info_any(proto.A);
        quote_ident(out, N);
        out.push(' ');
        out.append(info.sql);
        if N == "id" && info.int64 { out.append(" PRIMARY KEY"); }
        else if !info.nullable { out.append(" NOT NULL"); }
    }
}

// INSERT INTO "table"("f1", ...) VALUES(?1, ...)
fn insert_sql<T>(out: u8[>..]&, table: const u8[:]) {
    out.append("INSERT INTO ");
    quote_ident(out, table);
    out.push('(');
    var k = 0;
    const for <N, A> in fields<T> {
        if k > 0 { out.append(", "); }
        quote_ident(out, N);
        k++;
    }
    out.append(") VALUES(");
    for i in k {
        if i > 0 { out.append(", "); }
        format(out, "?", i + 1);
    }
    out.push(')');
}

fn insert_sql_for<T>(out: u8[>..]&, table: const u8[:], row: const T&) { insert_sql<T>(out, table); }

fn bind_fields<T>(s: u64, row: const T&) -> bool {
    var i: i32 = 1;
    const for <N, A> in fields<T> {
        if !bind_any(s, i, row.A) { return false; }
        i++;
    }
    return true;
}
