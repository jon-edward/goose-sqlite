// Full-text search with FTS5: an index over notes, queried with words,
// phrases, prefixes, NEAR and column filters, ranked by bm25, with the
// matches marked by highlight() and snippet().
//
// The porter tokenizer stems words, so "migrating" finds "migrations".
// FTS5 is in the vendored SQLite; a system SQLite may lack it, and then
// this example says so and stops.
import sqlite from "..";

struct Note { title: u8[], body: u8[] }

fn search(db: sqlite::Db, what: const u8[:], match_text: const u8[:]) {
    print("\n", what, "   MATCH '", match_text, "'");
    var hits = 0;
    sqlite::check(db, sqlite::query(db, """
        select highlight(notes, 0, '[', ']'),
               snippet(notes, 1, '[', ']', '...', 8),
               round(bm25(notes), 2)
        from notes where notes match ? order by rank
        """).arg(match_text).each() { row =>
        print("  ", sqlite::text(row, 0), "  (bm25 ", sqlite::real(row, 2), ")");
        print("      ", sqlite::text(row, 1));
        hits++;
    });
    if hits == 0 { print("  no match"); }
}

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);

    guard sqlite::exec(db, "create virtual table notes using fts5(title, body, tokenize = 'porter unicode61')") else {
        print("this SQLite has no FTS5: ", sqlite::message(db));
        return;
    };

    let notes = [
        Note { title: "Migrating the schema", body: "Each release appends migration steps. Released steps are never edited, so every database can be brought forward from any version." },
        Note { title: "Goose data stacks", body: "A goose program has no heap. Values live on data stacks that grow and shrink with the scopes that own them." },
        Note { title: "Writing to the database", body: "Wrap many inserts in one transaction. A transaction per insert makes every write wait for the disk." },
        Note { title: "Packages", body: "A package is a git repository fetched by the compiler on the first build. The import line names its tag." },
        Note { title: "Field notes on geese", body: "The greylag goose is the ancestor of most domestic geese. A flock of geese on the ground is a gaggle." },
    ];
    sqlite::check(db, sqlite::insert_all(db, "notes", notes));

    search(db, "one word", "goose");
    search(db, "stemming", "migrating");
    search(db, "a phrase", "\"every database\"");
    search(db, "a prefix", "pack*");
    search(db, "both words near each other", "NEAR(transaction insert, 3)");
    search(db, "only in titles", "title:database");
    search(db, "boolean", "goose NOT program");

    // The index has its own tables; a shadow table holds a row per note.
    let n, counted = sqlite::query(db, "select count(*) from notes_docsize").value_i64();
    sqlite::check(db, counted);
    print("\n", n, " notes indexed");
}
