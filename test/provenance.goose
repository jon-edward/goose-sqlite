// A slice read through two references has no exact source, so the
// compiler assumes it may point into any global u8[>..]. A library call
// that shrank such a global would fail to compile here (§5.1). Both
// shapes come from a user report against v1.0.0.
import sqlite from "..";

struct Sub { name: u8[..32] = "sub" }
struct App { db: sqlite::Db = sqlite::Db { .. }, sub: Sub& }
struct Stage { app: App& }

fn handle(db: sqlite::Db, name: const u8[:]) -> bool {
    let ok = sqlite::exec(db, "SELECT 1;");
    return ok && name.len > 0;
}

fn dispatch(stage: Stage&) -> bool {
    return handle(stage.app.db, stage.app.sub.name[..]);
}

// The slice bound to a local before the call.
fn dispatch_local(stage: Stage&) -> bool {
    let name = stage.app.sub.name[..];
    let ok = sqlite::exec(stage.app.db, "SELECT 1;");
    let bad = sqlite::exec(stage.app.db, "SELECT * FROM missing;");
    return ok && !bad && name.len > 0;
}

fn main() {
    let db, ok = sqlite::open(":memory:");
    defer sqlite::close(db);
    sqlite::check(db, ok);
    var sub = Sub { .. };
    var app = App { db: db, sub: sub };
    var stage = Stage { app: app };
    assert(dispatch(stage));
    assert(dispatch_local(stage));

    // A long message, then a short one: no leftover bytes from the first.
    var long_name: u8[>..] = [];
    for i in 300 { long_name.push('x'); }
    assert(!sqlite::exec(db, str("select * from ", long_name)));
    assert(sqlite::error(db).message.len > 300);
    assert(!sqlite::exec(db, "select * from t"));
    assert(sqlite::error(db).message == "no such table: t");
    print("provenance: ok");
}
