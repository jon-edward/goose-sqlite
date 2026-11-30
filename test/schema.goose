// create_table SQL text, insert with Null<i64> id, insert_all, migrate run twice
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

struct User { id: sqlite::Null<i64>, name: u8[], email: u8[] = "", score: f64 = 0.0, tag: u8[..8], pic: sqlite::Blob, age: sqlite::Null<i32> }
struct Point { x: i32, y: i32 }
struct Odd { id: i32 }

let STEPS = [
    "create table notes(id integer primary key, body text not null)",
    "alter table notes add column pinned integer not null default 0",
];
let MORE = [
    "create table notes(id integer primary key, body text not null)",
    "alter table notes add column pinned integer not null default 0",
    "create index notes_pinned on notes(pinned)",
];

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);

    expect(sqlite::create_table_sql<User>("users") ==
        "CREATE TABLE IF NOT EXISTS \"users\"(\"id\" INTEGER PRIMARY KEY, \"name\" TEXT NOT NULL, \"email\" TEXT NOT NULL, \"score\" REAL NOT NULL, \"tag\" TEXT NOT NULL, \"pic\" BLOB NOT NULL, \"age\" INTEGER)",
        "create_table SQL");
    expect(sqlite::create_table_sql<Odd>("we\"ird") == "CREATE TABLE IF NOT EXISTS \"we\"\"ird\"(\"id\" INTEGER NOT NULL)",
        "quoting, and an i32 id is not a rowid alias");
    sqlite::check(db, sqlite::create_table<User>(db, "users"));
    sqlite::check(db, sqlite::create_table<User>(db, "users"));   // exists: no change

    let ada = User { id: sqlite::none<i64>(), name: "ada", score: 36.0, tag: "math", pic: sqlite::blob(""), age: sqlite::none<i32>() };
    sqlite::check(db, sqlite::insert(db, "users", ada));
    expect(sqlite::last_insert_id(db) == 1, "rowid assigned");
    let grace = User { id: sqlite::some(10), name: "grace", tag: "navy", pic: sqlite::blob("x"), age: sqlite::some<i32>(85) };
    sqlite::check(db, sqlite::insert(db, "users", grace));
    expect(sqlite::last_insert_id(db) == 10, "explicit id");
    expect(!sqlite::insert(db, "users", grace), "duplicate id");

    var users: User[>..] = [];
    sqlite::check(db, sqlite::query(db, "select * from users order by id").all(users));
    var seen = 0;
    for u in users {
        if seen == 0 { expect(u.id.has && u.id.v == 1 && u.name == "ada" && !u.age.has, "ada"); }
        else { expect(u.id.v == 10 && u.age.has && u.age.v == 85 && u.pic.bytes == "x", "grace"); }
        seen++;
    }

    sqlite::check(db, sqlite::create_table<Point>(db, "points"));
    var pts: Point[>..] = [];
    for i: i32 in 0..1000 { pts.push(Point { i, i * 2 }); }
    expect(sqlite::insert_all(db, "points", pts), "insert_all");
    let n, c = sqlite::query(db, "select count(*) from points where y = 2 * x").value_i64();
    expect(c && n == 1000, "1000 points");
    // a failing row rolls back every row
    sqlite::check(db, sqlite::exec(db, "create table uniq(x integer unique, y integer)"));
    let dup = [Point { 1, 1 }, Point { 2, 2 }, Point { 1, 3 }];
    expect(!sqlite::insert_all(db, "uniq", dup), "insert_all fails on a duplicate");
    expect(sqlite::error(db).extended == 2067, "SQLITE_CONSTRAINT_UNIQUE");
    let u0, uc = sqlite::query(db, "select count(*) from uniq").value_i64();
    expect(uc && u0 == 0, "insert_all rolled back");

    expect(sqlite::migrate(db, STEPS), "migrate");
    let v1, vok = sqlite::schema_version(db);
    expect(vok && v1 == 2, "version 2");
    expect(sqlite::migrate(db, STEPS), "migrate again: nothing to do");
    expect(sqlite::migrate(db, MORE), "migrate to 3");
    let v2, _ = sqlite::schema_version(db);
    expect(v2 == 3, "version 3");
    expect(!sqlite::migrate(db, STEPS), "older steps than the database");
    let bad = ["create table x(a)", "this is not sql"];
    let db2, ok2 = sqlite::open_memory();
    defer sqlite::close(db2);
    sqlite::check(db2, ok2);
    expect(!sqlite::migrate(db2, bad), "failing step");
    let v3, _ = sqlite::schema_version(db2);
    let xs, _ = sqlite::query(db2, "select count(*) from sqlite_master").value_i64();
    expect(v3 == 0 && xs == 0, "failing migration rolled back");
    print("schema: ok");
}
