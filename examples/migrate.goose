// Schema migrations with PRAGMA user_version. Each release appends steps;
// released steps are never edited.
import sqlite from "..";

let V1 = ["create table people(id integer primary key, name text not null)"];
let V2 = [
    "create table people(id integer primary key, name text not null)",
    "alter table people add column email text",
    "create unique index people_email on people(email)",
];

fn main() {
    let db, ok = sqlite::open(":memory:");
    defer sqlite::close(db);
    sqlite::check(db, ok);

    sqlite::check(db, sqlite::migrate(db, V1));
    let v1, _ = sqlite::schema_version(db);
    print("after v1: version ", v1);

    sqlite::check(db, sqlite::migrate(db, V2));
    let v2, _ = sqlite::schema_version(db);
    print("after v2: version ", v2);

    sqlite::check(db, sqlite::migrate(db, V2));     // nothing to do
    sqlite::check(db, sqlite::query(db, "insert into people(name, email) values(?, ?)").arg("ada").arg("a@x").exec());
    print("unique email enforced: ", !sqlite::query(db, "insert into people(name, email) values(?, ?)").arg("b").arg("a@x").exec());
}
