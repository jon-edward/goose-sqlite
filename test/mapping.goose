// missing and extra columns, field defaults, AS renames, wrong storage
// class, error messages
import sqlite from "..";

fn expect(c: bool, what: const u8[:]) { if !c { abort(str("FAILED: ", what)); } }

struct User { id: i64, name: u8[], score: f64 = 1.5, nick: sqlite::Null<u8[]> }
struct Age { age: i32 }
struct Fixed { a: i64, b: f64 }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::exec(db, """
        create table users(id integer primary key, name text, score real, nick text, extra text);
        insert into users values (1, 'ada', 36.0, 'countess', 'x');
        insert into users values (2, 'grace', null, null, 'y');
        """));

    // extra columns are ignored; a NULL score keeps the field default
    var us: User[>..] = [];
    sqlite::check(db, sqlite::query(db, "select * from users order by id").all(us));
    var i = 0;
    for u in us {
        if i == 0 { expect(u.id == 1 && u.name == "ada" && u.score == 36.0 && u.nick.has && u.nick.v == "countess", "row 1"); }
        else { expect(u.id == 2 && u.name == "grace" && u.score == 1.5 && !u.nick.has, "row 2 defaults"); }
        i++;
    }

    // missing columns: a default and a Null are fine, a plain field is not
    var partial: User[>..] = [];
    sqlite::check(db, sqlite::query(db, "select id, name from users").all(partial));
    var missing: User[>..] = [];
    expect(!sqlite::query(db, "select id from users").all(missing), "missing name");
    expect(sqlite::error(db).message == "no column \"name\" for field name (u8[])", "missing message");

    // AS renames
    var renamed: User[>..] = [];
    sqlite::check(db, sqlite::query(db, "select id, extra as name from users order by id").all(renamed));
    for u in renamed { expect(u.name == "x", "AS rename"); break; }

    // wrong storage class: no silent conversion
    var ages: Age[>..] = [];
    expect(!sqlite::query(db, "select name as age from users").all(ages), "TEXT into i32");
    expect(sqlite::error(db).message == "column \"age\" is TEXT, field age is i32", "class message");
    expect(sqlite::message(db) == "sqlite: column \"age\" is TEXT, field age is i32 (code 1000)", "message()");

    // NULL into a plain field
    expect(!sqlite::query(db, "select null as age").all(ages), "NULL into i32");
    expect(sqlite::error(db).message == "column \"age\" is NULL, field age is i32", "NULL message");

    // an INTEGER reads into f64, not the other way round
    var fs: Fixed[>..] = [];
    sqlite::check(db, sqlite::query(db, "select 1 as a, 2 as b").all(fs));
    expect(fs[0].b == 2.0, "INTEGER into f64");
    expect(!sqlite::query(db, "select 1.5 as a, 2 as b").all(fs), "FLOAT into i64");

    // one and get
    let u, found, uok = sqlite::query(db, "select * from users where id = ?").arg(1).one<User>();
    expect(found && uok && u.name == "ada", "one");
    let _, found2, ok2 = sqlite::query(db, "select * from users where id = ?").arg(99).one<User>();
    expect(!found2 && ok2, "one with no row");
    var names: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select * from users order by id").each() { row =>
        let v, gok = sqlite::get<User>(row);
        expect(gok, "get");
        format(names, v.name, ";");
        expect(sqlite::index(row, "nick") == 3 && sqlite::index(row, "nope") == -1, "index");
        expect(sqlite::columns(row) == 5, "columns");
    });
    expect(names == "ada;grace;", "get per row");

    // scalar collections
    var texts: u8[][>..] = [];
    sqlite::check(db, sqlite::query(db, "select name from users order by id").all(texts));
    var joined: u8[>..] = [];
    for t in texts { joined.append(t); }
    expect(joined == "adagrace", "all into u8[][>..]");
    var reals: f64[>..] = [];
    expect(!sqlite::query(db, "select score from users order by id").all(reals), "NULL into f64[>..]");
    print("mapping: ok");
}
