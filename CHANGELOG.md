# Changelog

## Unreleased

- Fix: calls no longer fail to compile with "shrinks local_error while ...
  is still used (§5.1)" when the caller holds a u8 slice read through two
  references. The error buffer is no longer shrunk.
- Fix: a saved error belongs to its connection. `error(db)` no longer
  reports a mapping error from another connection, and a call on another
  connection no longer clears it.
- Add `transaction_immediate_if`, for code that a `defer` reaches.
- Add `text` and `blob` row readers for `u8[..N]` that fail instead of
  overflowing.
- Add `BlobRef` and `blob_ref(bytes)`: a BLOB parameter that borrows its
  bytes instead of copying them.
- Add `is_busy(db)`. A `Step.Busy` variant is planned for v2.
- Add `close_and_clear` and `finalize_and_clear`, which zero the handle.
- Add `OPEN_NOMUTEX` and `OPEN_FULLMUTEX`.

## 1.0.0

- First version: connections, the query chain, prepared statements,
  struct <-> row mapping, transactions, create_table, insert, insert_all
  and migrate.
- Vendored SQLite 3.54.1.
- Tested with Goose 656fc4ba48e4fde83a919f0d3e1975fabb9b02a0.
