# goose_sqlite

SQLite for [Goose](https://github.com/aardappel/goose). It maps Goose
structs to rows and rows to structs at compile time, with no runtime type
data, and it adds a query chain, transactions, migrations and table
helpers.

Tested with Goose commit `656fc4ba48e4fde83a919f0d3e1975fabb9b02a0`.

```goose
import sqlite from "github.com/jon-edward/goose-sqlite@v1.1.0";

struct User { id: sqlite::Null<i64>, name: u8[], email: u8[] = "", score: f64 = 0.0 }

fn main() {
    let db, ok = sqlite::open("app.db");
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::create_table<User>(db, "users"));

    let ada = User { id: sqlite::none<i64>(), name: "ada", score: 36.0 };
    sqlite::check(db, sqlite::insert(db, "users", ada));

    var users: User[>..] = [];
    sqlite::check(db, sqlite::query(db, "select * from users where score > ?").arg(10.0).all(users));
    for u in users { print(u.name, " ", u.score); }

    let n, counted = sqlite::query(db, "select count(*) from users").value_i64();
    sqlite::check(db, counted);
}
```

## Install

Goose has no install step. Put one import line in your program's root
file. The compiler fetches the package on the first build.

| Import | SQLite comes from | `goose run` needs | Windows |
|---|---|---|---|
| `"github.com/jon-edward/goose-sqlite@v1.1.0"` | `vendor/sqlite3.c` (3.54.1), compiled once and cached | a C compiler | works |
| `"github.com/jon-edward/goose-sqlite@v1.1.0-system"` | the machine's libsqlite3, opened at start | nothing beyond Goose | ship `sqlite3.dll` (below) |

`goose build` needs a C compiler in both flavors, as every Goose build
does. The vendored flavor pins the SQLite version; the system flavor uses
whatever version the machine has. Features in your SQL, such as
`RETURNING` (3.35), depend on that version.

**Tags.** Import an exact tag such as `@v1.1.0` (or `@v1.1.0-system`) to
get the same code on every build. `@v1` and `@v1-system` move to the newest
1.x release, but the compiler caches each package under
`~/.goose/pkg/<host>/<owner>/<repo>/<ref>/`, so a tag that moves after you
first fetched it does not reach you. To pick up a new release, change the
tag in your import line.

**Windows, system flavor.** The default library name is `sqlite3.dll`,
found by the loader's search. To ship the DLL beside your program, map the
name in your program's sidecar (`myapp.build` beside `myapp.goose`):

```goose
dylibs_windows = ["sqlite3=bin/sqlite3.dll"];   // relative to resource_dir()
```

**Linux, system flavor.** The package opens `libsqlite3.so.0`, which the
runtime package (`libsqlite3-0` on Debian and Ubuntu) installs.

## Errors

Every function that can fail returns a trailing `bool`, `true` on
success. After a `false`, `sqlite::error(db)` gives the code and message:

```goose
struct Error { code: i32, extended: i32, message: u8[] }
```

`code` is the primary SQLite code (`sqlite::CONSTRAINT`), `extended` the
full one (2067 for `SQLITE_CONSTRAINT_UNIQUE`). A mismatch between a row
and a struct, found in Goose code, has code `sqlite::MISMATCH` (1000) and a
message that names the column and the field, for example
`column "age" is TEXT, field age is i32`. Read the error right after the
failed call: the next call on the connection replaces it. A call on another
connection leaves it alone.

`sqlite::is_busy(db)` is true when the last failure was `SQLITE_BUSY`:
another connection held a lock longer than `busy_timeout` allowed. Use it
to decide whether to retry. A `Step.Busy` variant is planned for v2 (see
"Planned for v2" below).

Three ways to handle a `false`:

```goose
if !sqlite::exec(db, sql) { print(sqlite::message(db)); }   // "sqlite: <message> (code <n>)"
sqlite::check(db, sqlite::exec(db, sql));                    // abort with message(db)
sqlite::ensure(db, sqlite::exec(db, sql));                   // exception::throw(error(db))
```

`ensure` needs every caller to be inside `exception::try<sqlite::Error>`;
the compiler checks this.

## Queries

A query is a chain. `query` prepares the statement, each `.arg(v)` binds
the next `?`, and a final call runs it and finalizes the statement:

```goose
var users: User[>..] = [];
let ok = sqlite::query(db, "select * from users where score > ? and name like ?")
    .arg(10.0).arg("a%").all(users);

sqlite::query(db, "select id, name from users").each() { row =>
    print(sqlite::int(row, 0), " ", sqlite::text(row, 1));
};

let u, found, ok2 = sqlite::query(db, "select * from users where id = ?").arg(1).one<User>();
let n, ok3 = sqlite::query(db, "select count(*) from users").value_i64();
```

The first failure in the chain, in prepare or in a bind, makes every later
`.arg` do nothing and the final call return `false`. The final call also
checks that the chain bound exactly as many `?` as the statement has.
**End every chain with a final call.** A statement that never reaches one
is never finalized.

Named parameters come from a struct's fields. Fields with no parameter are
ignored, so a row struct can serve as the parameter struct:

```goose
sqlite::exec_named(db, "update users set score = :score where id = :id", user);
let s, ok = sqlite::query(db, "select score from users where id = :id").named(user).value_f64();
```

To run one statement many times without parsing it again, prepare it once
and start each run with `query(s)`. The final call then resets the
statement instead of finalizing it:

```goose
let s, ok = sqlite::prepare(db, "insert into log(msg, at) values(?, ?)");
defer sqlite::finalize(s);
sqlite::check(db, ok);
for m in msgs { sqlite::check(db, sqlite::query(s).arg(m.text).arg(m.at).exec()); }
```

## Structs and rows

A struct maps to a row by field name. Extra columns are ignored; rename a
column with `AS` in the SQL.

| Goose field type | `create_table` type | Column types accepted on read | Bound as |
|---|---|---|---|
| `i8 i16 i32 i64 u8 u16 u32` | `INTEGER` | `INTEGER`, range-checked | integer |
| `u64` | `INTEGER` | `INTEGER` ≥ 0 | integer; fails above the `i64` maximum |
| `f32 f64` | `REAL` | `FLOAT` or `INTEGER` | float |
| `bool` | `INTEGER` | `INTEGER` (non-zero is true) | 0 or 1 |
| `u8[]`, `u8[..N]` | `TEXT` | `TEXT`; `u8[..N]` fails if longer than N | text |
| `sqlite::Blob` | `BLOB` | `BLOB` or `TEXT` | blob |
| `sqlite::BlobRef` | `BLOB` | not readable: read into `Blob` | blob, without a copy |
| `sqlite::Null<T>` | as `T`, without `NOT NULL` | `NULL`, or what `T` accepts | `NULL`, or as `T` |

There are no silent conversions on read: a value out of range, text too
long for a `u8[..N]`, or a column of another storage class is a mapping
error. A field of any other type is a compile error.

A column that is missing from the result, or `NULL`:

| | `Null<T>` field | Field with `= default` | Other field |
|---|---|---|---|
| Column absent | `has = false` | keeps the default | mapping error |
| Column is `NULL` | `has = false` | keeps the default | mapping error |

`Null<T>` exists because Goose optionals (`T?`) are references, not stored
values:

```goose
struct Null<T> { has: bool, v: T }
let a = sqlite::none<i64>();    // NULL
let b = sqlite::some(7);        // Null<i64> holding 7
let c = sqlite::some<i32>(7);   // Null<i32>
let d = sqlite::some("text");   // Null<u8[]>
```

`sqlite::blob(bytes)` copies the bytes into a `Blob`.
`sqlite::blob_ref(bytes)` borrows them instead, so binding a large value
copies nothing onto the data stack: `.arg(sqlite::blob_ref(data))`.

`create_table<T>` makes a field named `id` of type `i64` or `Null<i64>`
the `INTEGER PRIMARY KEY`. To get an automatic id, declare
`id: sqlite::Null<i64>`, insert with it empty, and read the new id with
`sqlite::last_insert_id(db)`.

## Transactions

```goose
sqlite::transaction(db) {
    sqlite::check(db, sqlite::insert(db, "users", a));
    sqlite::check(db, sqlite::insert(db, "users", b));
};
```

The block commits when it ends normally. A `return` out of the block, or
an `exception::throw` through it, rolls back. Calls nest: an inner call is
a savepoint. `transaction_if` lets the block decide: it returns a `bool`,
and `false` rolls back. `transaction_immediate` starts with
`BEGIN IMMEDIATE` when not already in a transaction, to take the write lock
at once, and `transaction_immediate_if` combines the two.

**In code a `defer` reaches, use the `_if` forms.** A `return` inside a
block is a long-distance return, which Goose does not allow while a
`defer` body runs (§6.6). Return `false` from the block instead:

```goose
fn release_lease(db: sqlite::Db) {    // called from a defer at shutdown
    sqlite::transaction_immediate_if(db) { sqlite::exec(db, "delete from leases") };
}
```

## Migrations

```goose
let STEPS = [
    "create table notes(id integer primary key, body text not null)",
    "alter table notes add column pinned integer not null default 0",
];
sqlite::check(db, sqlite::migrate(db, STEPS));
```

`migrate` reads `PRAGMA user_version`, runs the steps from that index on in
one transaction, and sets `user_version` to the number of steps. Never edit
a step after a release; add a new one.

## Threads

A Goose worker is a separate program with its own memory. Open a
connection in each worker. Do not send a `Db` or `Stmt` through a queue.

## API

All in namespace `sqlite`. Signatures with untyped parameters are generic.

**Connections**

| Function | |
|---|---|
| `open(path, flags = OPEN_READWRITE \| OPEN_CREATE) -> Db, bool` | `sqlite3_open_v2`; returns the handle even on failure, so `error(db)` works |
| `open_memory() -> Db, bool` | `":memory:"` |
| `close(db) -> bool` | handle 0 is a no-op |
| `close_and_clear(db: Db&) -> bool` | close, then set `db.handle` to 0, so closing the same variable again does nothing |
| `with_db(path) { db => ... } -> bool` | open, the block, close on every way out |
| `exec(db, sql) -> bool` | one or more statements, no parameters |
| `exec_named(db, sql, params) -> bool` | `:name` parameters from the fields of `params` |
| `changes(db)`, `total_changes(db)`, `last_insert_id(db) -> i64` | |
| `in_transaction(db) -> bool` | |
| `busy_timeout(db, ms) -> bool`, `wal(db) -> bool`, `foreign_keys(db, on) -> bool` | settings |
| `OPEN_READONLY`, `OPEN_READWRITE`, `OPEN_CREATE`, `OPEN_URI`, `OPEN_MEMORY`, `OPEN_NOMUTEX`, `OPEN_FULLMUTEX` | flags for `open` |
| `version() -> u8[>..]` | the SQLite library version |

**Queries** (`Query`)

| Function | |
|---|---|
| `query(db, sql) -> Query` | prepares; the chain owns the statement |
| `query(s: Stmt) -> Query` | reuses a prepared statement |
| `arg(q, v) -> Query` | binds the next `?` |
| `named(q, params) -> Query` | binds `:field` parameters |
| `exec(q) -> bool` | runs to the end |
| `all(q, out: T[>..]&) -> bool` | one `T` per row; also `i64[>..]`, `f64[>..]`, `u8[][>..]` for the first column |
| `one<T>(q) -> T, bool, bool` | the first row: value, found, ok |
| `each(q) { row => ... } -> bool` | the block per row |
| `value_i64(q) -> i64, bool`, `value_f64(q) -> f64, bool`, `value_text(q, out) -> bool` | the first column of the first row; no row or `NULL` is an error |

**Prepared statements** (`Stmt`)

| Function | |
|---|---|
| `prepare(db, sql) -> Stmt, bool` | only the first statement in `sql` |
| `finalize(s) -> bool`, `reset(s) -> bool` | `reset` also clears the bindings |
| `finalize_and_clear(s: Stmt&) -> bool` | finalize, then set `s.handle` to 0 |
| `bind(s, i, v) -> bool`, `bind_named(s, ":name", v) -> bool`, `bind_struct(s, v) -> bool` | |
| `step(s) -> Step` | `Step.Row`, `Step.Done` or `Step.Failed` |

**Rows** (`Row`, valid only inside `each`)

| Function | |
|---|---|
| `columns(r) -> i64`, `index(r, name) -> i64` | `index` is -1 for no such column |
| `kind(r, i) -> i32`, `is_null(r, i) -> bool` | `T_INTEGER`, `T_FLOAT`, `T_TEXT`, `T_BLOB`, `T_NULL` |
| `int(r, i) -> i64`, `real(r, i) -> f64` | SQLite's own conversions |
| `text(r, i) -> u8[>..]`, `text(r, i, out: u8[>..]&)`, `blob(r, i, out: u8[>..]&)` | copies; the last two append |
| `text(r, i, out: u8[..N]&) -> bool`, `blob(r, i, out: u8[..N]&) -> bool` | append if the value fits, else append nothing and fail |
| `get<T>(r) -> T, bool` | the whole row as a `T` |

**Schema and transactions**

| Function | |
|---|---|
| `create_table<T>(db, table) -> bool` | `CREATE TABLE IF NOT EXISTS`; leaves an existing table as it is |
| `create_table_sql<T>(table) -> u8[>..]` | the SQL `create_table` runs |
| `insert(db, table, row) -> bool` | |
| `insert_all(db, table, rows: T[:]) -> bool` | one statement, one transaction |
| `migrate(db, steps) -> bool`, `schema_version(db) -> i64, bool` | |
| `transaction(db) { ... } -> bool`, `transaction_if(db) { ...; ok } -> bool` | |
| `transaction_immediate(db) { ... } -> bool`, `transaction_immediate_if(db) { ...; ok } -> bool` | `BEGIN IMMEDIATE` |

**Values and errors**

| Function | |
|---|---|
| `none<T>() -> Null<T>`, `some(v) -> Null<...>`, `blob(bytes) -> Blob`, `blob_ref(bytes) -> BlobRef` | |
| `error(db) -> Error`, `message(db) -> u8[>..]`, `is_busy(db) -> bool` | |
| `check(db, ok)`, `ensure(db, ok)` | abort, or throw `error(db)` |

The raw C API is there too, as `sqlite::sqlite3_*` (see `raw.goose`), for
anything the API above does not cover. C must not call back into Goose
while Goose is calling C, so SQL functions written in Goose, hooks and busy
handlers are not available. Use `busy_timeout` instead of a busy handler.

## Planned for v2

Changes that would break existing code, so they wait for a major version:

- **`Step.Busy`.** `step(s)` returns `Step.Failed` for `SQLITE_BUSY` today.
  A separate variant would let a `match` handle it directly, but adding a
  variant breaks every exhaustive `match` on `Step`. Until then, use
  `is_busy(db)` after `Step.Failed`.

## Examples

Each one runs with `goose run examples/<name>.goose`, in either flavor.

| Example | What it shows |
|---|---|
| `quickstart.goose` | the program above |
| `todo.goose` | a small command-line to-do list: `migrate`, `insert`, `changes` |
| `migrate.goose` | schema versions with `PRAGMA user_version` |
| `documents.goose` | JSON documents: the stdlib `json` writer and reader, `->>`, `json_each`, `json_set`, `json_group_array`, an indexed generated column |
| `blobs.goose` | a whole Goose tree saved with `to_bytes` as a BLOB and loaded with `from_bytes`, which rejects a BLOB corrupted in SQL |
| `search.goose` | FTS5 full-text search: stemming, phrases, prefixes, `NEAR`, column filters, `bm25`, `highlight`, `snippet` |
| `analytics.goose` | window functions, recursive CTEs (gap filling, a tree walk) and a Mandelbrot set drawn by one `SELECT` |
| `tricks.goose` | `STRICT` tables, UPSERT, `RETURNING`, generated columns, a partial index with `EXPLAIN QUERY PLAN`, `ATTACH`, `VACUUM INTO`, R*Tree |

`search.goose` and the R*Tree part of `tricks.goose` need SQLite built with
FTS5 and R*Tree. The vendored flavor has both; with a system SQLite that
lacks one, the example says so and skips it. `documents.goose` needs SQLite
3.38 or later for `->>`.

## Developing

```bash
tools/test.sh                  # every test and example, then goose build examples/quickstart.goose
tools/make_system_flavor.sh    # turn a checkout into the system flavor (changes files only)
```

Tests are root files in `test/` that import the package by path
(`import sqlite from "..";`), so an edit shows at once. `docs/spike.md`
records what was checked against the compiler before the code was written,
and where the code differs from the design because of it.

**Releasing.** Update `CHANGELOG.md`, wait for CI on `main`, then push a
version tag (`git tag v1.2.0 && git push origin v1.2.0`) and move `v1`
(`git tag -f v1 && git push -f origin v1`). The release workflow makes the
system flavor from each tag and pushes it as `<tag>-system`.

**Updating SQLite.** Download the amalgamation zip from
[sqlite.org/download.html](https://www.sqlite.org/download.html), check its
SHA3-256 against that page, copy `sqlite3.c` and `sqlite3.h` into
`vendor/`, and write the version and hashes into `vendor/VERSION`.

## License

MIT (`LICENSE`). SQLite, in `vendor/`, is in the public domain.
