// Whole Goose data structures as BLOBs. A binary search tree whose links
// are self-relative offsets means the same at any address, so to_bytes
// gives an image that can be stored as one BLOB and loaded back with
// from_bytes. from_bytes checks every length and every link first, so a
// corrupted BLOB comes back as false, never as a bad reference.
//
// Shows: sqlite::Blob fields, BLOB functions in SQL (length, hex, substr,
// ||), corrupting a BLOB with SQL alone, and versioned snapshots.
import sqlite from "..";
import std;

struct Node { word: u8[..12], count: i32, left: Node&<u32>?, right: Node&<u32>? }

fn insert(pool: Node[>..]&, word: const u8[:]) {
    if pool.len == 0 { pool.push(Node { word: word, count: 1 }); return; }
    var cur .= pool[0];
    loop {
        let c = compare(word, cur.word[..]);
        if c == 0 { cur.count += 1; return; }
        let next = if c < 0 { cur.left } else { cur.right };
        if next { cur .= next; continue; }
        if c < 0 { cur.left .= pool.push(Node { word: word, count: 1 }); }
        else { cur.right .= pool.push(Node { word: word, count: 1 }); }
        return;
    }
}

fn count_of(pool: Node[>..]&, word: const u8[:]) -> i32 {
    guard pool.len > 0 else { return 0; }
    var cur .= pool[0];
    loop {
        let c = compare(word, cur.word[..]);
        if c == 0 { return cur.count; }
        let next = if c < 0 { cur.left } else { cur.right };
        guard next else { return 0; }
        cur .= next;
    }
}

// One version of the index, as a row.
struct Snapshot { version: i64, words: i64, image: sqlite::Blob }

fn save(db: sqlite::Db, version: i64, index: Node[>..]&) {
    let image = to_bytes(index);
    let snap = Snapshot { version: version, words: index.len, image: sqlite::blob(image) };
    sqlite::check(db, sqlite::insert(db, "snapshots", snap));
}

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::exec(db, "create table snapshots(version integer primary key, words integer not null, image blob not null)"));

    // Two versions of a word index, each saved whole.
    var index: Node[>..] = [];
    each_word("the goose saw the gander and the gosling") { insert(index, it); };
    save(db, 1, index);
    each_word("the gander chased the goose round the pond") { insert(index, it); };
    save(db, 2, index);

    // An image starts with its byte count as a varint, then the first node:
    // the word's length byte and its bytes.
    print("stored snapshots:");
    sqlite::check(db, sqlite::query(db,
        "select version, words, length(image), hex(substr(image, 1, 6)) from snapshots order by version").each() { row =>
        print("  v", sqlite::int(row, 0), ": ", sqlite::int(row, 1), " words in ", sqlite::int(row, 2),
              " bytes, starting ", sqlite::text(row, 3));
    });

    // Load version 1 back: a verified tree, ready to search.
    let snap, found, good = sqlite::query(db, "select * from snapshots where version = ?").arg(1).one<Snapshot>();
    sqlite::check(db, good);
    assert(found);
    var loaded, valid = from_bytes<Node[>..]>(snap.image.bytes);
    print("\nv1 loaded: ", valid, ", ", loaded.len, " nodes; 'the' x", count_of(loaded, "the"),
          ", 'pond' x", count_of(loaded, "pond"));

    let latest, found2, good2 = sqlite::query(db, "select * from snapshots order by version desc limit 1").one<Snapshot>();
    sqlite::check(db, good2);
    var v2, valid2 = from_bytes<Node[>..]>(latest.image.bytes);
    print("v", latest.version, " loaded: ", valid2, ", ", v2.len, " nodes; 'the' x", count_of(v2, "the"),
          ", 'pond' x", count_of(v2, "pond"));

    // Corrupt one byte of a link, in SQL: substr and || work on bytes.
    sqlite::check(db, sqlite::exec(db, """
        update snapshots
        set image = substr(image, 1, length(image) - 3) || x'C8' || substr(image, length(image) - 1)
        where version = 1
        """));
    let bad, found3, good3 = sqlite::query(db, "select * from snapshots where version = 1").one<Snapshot>();
    sqlite::check(db, good3);
    var broken, valid3 = from_bytes<Node[>..]>(bad.image.bytes);
    print("\nv1 after one byte changed: valid ", valid3, ", ", broken.len, " nodes");

    // A BLOB compares by bytes, so identical images are easy to find.
    sqlite::check(db, sqlite::exec(db, "insert into snapshots select 3, words, image from snapshots where version = 2"));
    var same: i64[>..] = [];
    sqlite::check(db, sqlite::query(db, """
        select b.version from snapshots a join snapshots b on a.image = b.image and a.version < b.version
        """).all(same));
    print("snapshots identical to an earlier one: ", same);
}
