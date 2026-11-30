// The README example: a table from a struct, an insert, a query.
// While developing the package, the import is a path; a program of your
// own writes the GitHub line from the README instead.
import sqlite from "..";

struct User { id: sqlite::Null<i64>, name: u8[], email: u8[] = "", score: f64 = 0.0 }

fn main() {
    let db, ok = sqlite::open(":memory:");
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::create_table<User>(db, "users"));

    let ada = User { id: sqlite::none<i64>(), name: "ada", score: 36.0 };
    sqlite::check(db, sqlite::insert(db, "users", ada));
    let linus = User { id: sqlite::none<i64>(), name: "linus", email: "l@x", score: 7.0 };
    sqlite::check(db, sqlite::insert(db, "users", linus));

    var users: User[>..] = [];
    sqlite::check(db, sqlite::query(db, "select * from users where score > ?").arg(10.0).all(users));
    for u in users { print(u.name, " ", u.score); }

    let n, counted = sqlite::query(db, "select count(*) from users").value_i64();
    sqlite::check(db, counted);
    print(n, " users, SQLite ", sqlite::version());
}
