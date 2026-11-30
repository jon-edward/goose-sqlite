# Spike results

Run on 2026-11-29 against Goose commit
`656fc4ba48e4fde83a919f0d3e1975fabb9b02a0` (aardappel/goose, head of the
default branch that day), on Linux x86-64 with gcc 13.3, the system
libsqlite3 3.45.1, and the SQLite 3.54.1 amalgamation in `vendor/`.

| ID | Question | Result | Design change |
|---|---|---|---|
| S1 | `extern "sqlite3" { ... }` under `goose run` | Pass. Also passes with no C compiler on PATH and an empty `GOOSE_HOME`. | None |
| S2 | `c_sources = ["vendor/sqlite3.c"]` under run and build | Pass. The first run compiles SQLite in about 24 s; later runs reuse the cached native part. `goose build` links it. | None |
| S3 | Struct literal with `const for`, overload picked by `proto.A` | Pass, but `default<T>()` accepts fixed-size types only. A struct with a `u8[]` field is variable-size. | The prototype is `T { .. }`, which works for every struct and applies the field defaults. |
| S4 | Overloads for `Null<T>`, `Blob` and other types | `Null<T>` and `Blob` overloads work. A generic overload for `u8[..N]` (any N) ties with the generic `Null<T>` overload: both are "generic exact" matches. | See "S4: two namespaces" below. `null` is a keyword, so `null<T>()` is named `none<T>()`. |
| S5 | Method chain ending in a call with a trailing block | Pass: `query(db, sql).arg(1).arg("x").each() { row => ... }` | None |
| S6 | Explicit type argument with no parameter carrying it | Pass: `create_table<User>(db, "users")`, also `one<User>()` and `get<User>(row)` | None |
| S7 | `defer` on a block's `return` and on `exception::throw` | Pass: the rollback runs in both cases. | None |
| S8 | A block that returns a bool | Pass: `transaction_if(db) { ...; false }` | None |
| S9 | Default parameter `OPEN_READWRITE \| OPEN_CREATE` | Pass | None |
| S10 | `s[0]` of a `const u8[:]` with an explicit length; a static `"\0"` for empty text | Pass, including slices of a larger string and the empty string. | None |
| S11 | `exception::try<sqlite::Error>` with a struct holding `u8[]` | Pass. Goose allows one trailing block per call, so the body is a named nested function. | `ensure` takes its `ok` parameter untyped (generic), so the compiler checks its `throw` only where it is called. A non-generic `ensure` fails to compile in every program that imports the package and has no `try`. |

Checks outside the spike files:

- With `namespace sqlite;`, the generated C keeps each explicit symbol
  (`sqlite3_open_v2`), checked with `goose -o out.c`.
- The system flavor runs every test and example under `goose run` with no
  `gcc`, `clang` or `cc` on PATH.

Not answered yet: whether `goose fetch --update` re-fetches a tag that has
moved (§10.3 of the design). This needs a published tag to test.

## Other findings while building

- **Rows are built in place.** While a row is being constructed inside the
  output array, no function may change a growable global, so mapping
  errors cannot be written to the global error text during
  construction. The first mapping error of a row is noted in the
  fixed-size `Cursor` and formatted after the row is pushed.
- **A temporary cannot bind to a `const T&` parameter.** `insert` and
  `exec_named` take the row untyped, so `insert(db, "t", Point { 1, 2 })`
  works.
- **A field shadows a UFCS function of the same name.** `Query.named`
  was renamed `Query.by_name` so that `.named(params)` resolves.
- **`sqlite3_close_v2` returns OK with unfinalized statements**: it only
  delays the close. The design's leak check (assert that close returned
  true) cannot detect a leak. Tests check
  `sqlite3_next_stmt(db, 0) == 0` instead, so that function is bound in
  `raw.goose`.
- **With extended result codes on, `sqlite3_errcode` returns the extended
  code.** `Error.code` is masked with `& 0xFF` to give the primary code.
- **A successful rollback replaces the error that caused it.** Before a
  transaction helper rolls back, it saves the current SQLite error, so
  `error(db)` after the helper reports the statement that failed.

## S4: two namespaces

The mapping code dispatches on a field's type with a UFCS call on the
prototype's field: `proto.A.read_field(...)`. A UFCS call looks in the
namespace of the receiver's struct type first, and overload sets never
merge across namespaces. So:

- `Null<T>`, `Blob` and their overloads (`read_field`, `bind_value`,
  `column_info`) are in namespace `sqlite`.
- The overloads for scalars and text, including the generic `u8[..N]`
  one, are in namespace `sqlite_adapt` (`adapt.goose`), together with
  every function that makes such a UFCS call.

For a `Null<i64>` field the call finds `sqlite::read_field`; for an `i64`
or a `u8[..16]` field it finds `sqlite_adapt::read_field`. The two generic
overloads never meet in one set. Users see only `sqlite::`.

Binding needs no generic text overload: every `u8` array converts to
`const u8[:]`, so one non-generic overload covers them all.
