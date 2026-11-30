// Lesser-known SQLite features, one per section.
//
// Shows: STRICT tables, UPSERT, RETURNING, stored generated columns, a
// partial index and EXPLAIN QUERY PLAN, ATTACH with a query across two
// databases, VACUUM INTO for a snapshot file, and an R*Tree spatial index.
import sqlite from "..";
import std;
import os;

fn section(title: const u8[:]) { print("\n== ", title); }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);

    section("STRICT tables refuse values of the wrong type");
    sqlite::check(db, sqlite::exec(db, "create table readings(sensor text not null, celsius real not null) strict"));
    sqlite::check(db, sqlite::query(db, "insert into readings values(?, ?)").arg("roof").arg(21.5).exec());
    print("text into a REAL column: ", sqlite::query(db, "insert into readings values(?, ?)").arg("roof").arg("warm").exec());
    print("  ", sqlite::message(db));

    section("UPSERT counts words; RETURNING gives the new count");
    sqlite::check(db, sqlite::exec(db, "create table counts(word text primary key, n integer not null)"));
    let s, prepared = sqlite::prepare(db, """
        insert into counts(word, n) values(?, 1)
        on conflict(word) do update set n = n + 1
        returning n
        """);
    sqlite::check(db, prepared);
    each_word("to be or not to be that is the question") {
        let n, counted = sqlite::query(s).arg(it).value_i64();
        sqlite::check(db, counted);
        if n > 1 { print("  '", it, "' seen ", n, " times"); }
    };
    sqlite::check(db, sqlite::finalize(s));

    section("RETURNING on a multi-row insert, and on delete");
    sqlite::check(db, sqlite::exec(db, "create table tickets(id integer primary key, title text not null)"));
    var ids: i64[>..] = [];
    sqlite::check(db, sqlite::query(db,
        "insert into tickets(title) values ('crash on start'), ('typo'), ('slow query') returning id").all(ids));
    print("  new ids: ", ids);
    sqlite::check(db, sqlite::query(db, "delete from tickets where id = ? returning title").arg(ids[1]).each() { row =>
        print("  deleted: ", sqlite::text(row, 0));
    });

    section("A stored generated column, kept up to date by SQLite");
    sqlite::check(db, sqlite::exec(db, """
        create table lines(qty integer not null, unit_price real not null,
                           total real generated always as (qty * unit_price) stored);
        insert into lines(qty, unit_price) values (3, 2.5), (10, 0.4);
        update lines set qty = 4 where unit_price = 2.5;
        """));
    var totals: f64[>..] = [];
    sqlite::check(db, sqlite::query(db, "select total from lines order by rowid").all(totals));
    print("  totals: ", totals);

    section("A partial index, and the plan that uses it");
    sqlite::check(db, sqlite::exec(db, """
        create table jobs(id integer primary key, state text not null, due text);
        create index jobs_open on jobs(due) where state = 'open';
        """));
    sqlite::check(db, sqlite::query(db, "explain query plan select id from jobs where state = 'open' order by due").each() { row =>
        print("  plan: ", sqlite::text(row, 3));
    });

    section("ATTACH a second database and move rows between them");
    sqlite::check(db, sqlite::exec(db, """
        attach database ':memory:' as archive;
        create table archive.tickets(id integer primary key, title text not null);
        """));
    let moved = sqlite::transaction(db) {
        sqlite::check(db, sqlite::exec(db, "insert into archive.tickets select * from main.tickets where id = 1"));
        sqlite::check(db, sqlite::exec(db, "delete from main.tickets where id = 1"));
    };
    sqlite::check(db, moved);
    sqlite::check(db, sqlite::query(db, """
        select 'main', count(*) from main.tickets union all select 'archive', count(*) from archive.tickets
        """).each() { row => print("  ", sqlite::text(row, 0), ": ", sqlite::int(row, 1), " ticket(s)"); });

    section("VACUUM INTO writes a compact copy to a new file");
    let path = "tricks_snapshot.db";
    delete_file(path);
    defer delete_file(path);
    sqlite::check(db, sqlite::query(db, "vacuum main into ?").arg(path).exec());
    {
        let copy, opened = sqlite::open(path, sqlite::OPEN_READONLY);
        defer sqlite::close(copy);
        sqlite::check(copy, opened);
        let n, counted = sqlite::query(copy, "select count(*) from sqlite_master where type = 'table'").value_i64();
        sqlite::check(copy, counted);
        print("  the snapshot has ", n, " tables");
    }

    section("R*Tree: which places lie inside a box on the map");
    guard sqlite::exec(db, "create virtual table places using rtree(id, min_x, max_x, min_y, max_y)") else {
        print("  this SQLite has no R*Tree: ", sqlite::message(db));
        return;
    };
    sqlite::check(db, sqlite::exec(db, """
        create table place_names(id integer primary key, name text not null);
        insert into place_names values (1, 'bakery'), (2, 'library'), (3, 'park'), (4, 'harbor');
        insert into places values (1, 2, 2, 3, 3), (2, 5, 6, 5, 6), (3, 1, 4, 6, 9), (4, 9, 12, 0, 1);
        """));
    sqlite::check(db, sqlite::query(db, """
        select n.name from places p join place_names n using(id)
        where p.max_x >= ? and p.min_x <= ? and p.max_y >= ? and p.min_y <= ?
        order by n.name
        """).arg(0).arg(5).arg(0).arg(7).each() { row => print("  in box (0,0)-(5,7): ", sqlite::text(row, 0)); });
}
