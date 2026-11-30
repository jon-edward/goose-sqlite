# Changelog

## Unreleased

- Fix: calls no longer fail to compile with "shrinks local_error while ...
  is still used (§5.1)" when the caller holds a u8 slice read through two
  references. The error buffer is no longer shrunk.

## Unreleased

- First version: connections, the query chain, prepared statements,
  struct <-> row mapping, transactions, create_table, insert, insert_all
  and migrate.
- Vendored SQLite 3.54.1.
- Tested with Goose 656fc4ba48e4fde83a919f0d3e1975fabb9b02a0.
