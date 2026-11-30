// A small to-do list kept in todo.db.
//   goose run todo.goose -- add "buy milk"
//   goose run todo.goose -- done 1
//   goose run todo.goose -- list
// With no arguments it runs a short demo in memory.
import sqlite from "..";
import os;

struct Todo { id: sqlite::Null<i64>, text: u8[], done: bool = false }

let SCHEMA = [
    "create table todos(id integer primary key, text text not null)",
    "alter table todos add column done integer not null default 0",
];

fn list(db: sqlite::Db) {
    var todos: Todo[>..] = [];
    sqlite::check(db, sqlite::query(db, "select * from todos order by id").all(todos));
    for t in todos { print(if t.done { "[x] " } else { "[ ] " }, t.id.v, " ", t.text); }
}

fn add(db: sqlite::Db, text: const u8[:]) {
    let t = Todo { id: sqlite::none<i64>(), text: text };
    sqlite::check(db, sqlite::insert(db, "todos", t));
    print("added ", sqlite::last_insert_id(db));
}

fn mark_done(db: sqlite::Db, id: i64) {
    sqlite::check(db, sqlite::query(db, "update todos set done = 1 where id = ?").arg(id).exec());
    if sqlite::changes(db) == 0 { print("no to-do ", id); }
}

fn main() {
    let args = args();
    let demo = args.len < 2;
    let db, ok = sqlite::open(if demo { ":memory:" } else { "todo.db" });
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::migrate(db, SCHEMA));

    if demo {
        add(db, "write the README");
        add(db, "tag v1.0.0");
        mark_done(db, 1);
        list(db);
        return;
    }
    let cmd = args[1];
    if cmd == "list" { list(db); }
    else if cmd == "add" && args.len == 3 { add(db, args[2]); }
    else if cmd == "done" && args.len == 3 {
        let id, good = parse_int(args[2]);
        if good { mark_done(db, id); } else { print("not a number: ", args[2]); }
    }
    else { print("usage: todo [list | add TEXT | done ID]"); exit(2); }
}
