// JSON documents in SQLite. Goose writes each order as JSON; SQLite stores
// it, indexes a field of it, takes it apart and builds a new JSON report,
// which Goose reads back into its own structs.
//
// Shows: the json writer and reader of the Goose stdlib, the ->> operator
// (SQLite 3.38), a generated column with an index on it, json_each to turn
// an array into rows, json_set to edit a document in place, and
// json_group_array / json_object to build JSON in SQL.
import sqlite from "..";
import json;

struct Item { sku: u8[..16], qty: i64, price: f64 }

// One order as JSON: {"id":1,"customer":"ada","items":[...],"tags":[...]}
fn order_json(out: u8[>..]&, id: i64, customer: const u8[:], items: Item[:], tags: const u8[:][:]) {
    out.push('{');
    json::format_key(out, "id");
    json::format_int(out, id);
    out.push(',');
    json::format_key(out, "customer");
    json::format_string(out, customer);
    out.push(',');
    json::format_key(out, "items");
    out.push('[');
    for it, i in items {
        if i > 0 { out.push(','); }
        out.push('{');
        json::format_key(out, "sku");
        json::format_string(out, it.sku);
        out.push(',');
        json::format_key(out, "qty");
        json::format_int(out, it.qty);
        out.push(',');
        json::format_key(out, "price");
        json::format_number(out, it.price);
        out.push('}');
    }
    out.append("],");
    json::format_key(out, "tags");
    out.push('[');
    for t, i in tags {
        if i > 0 { out.push(','); }
        json::format_string(out, t);
    }
    out.append("]}");
}

fn add(db: sqlite::Db, id: i64, customer: const u8[:], items: Item[:], tags: const u8[:][:]) {
    var doc: u8[>..] = [];
    order_json(doc, id, customer, items, tags);
    sqlite::check(db, sqlite::query(db, "insert into orders(doc) values(?)").arg(doc).exec());
}

// The report SQL builds, read back with the stdlib's streaming reader.
struct Spend { customer: u8[..16], orders: i64, spent: f64 }

fn read_report(text: const u8[:]) -> Spend[>..] {
    var r = json::reader(text);
    var out: Spend[>..] = [];
    json::each_element(r) {
        var s = Spend { .. };
        var scratch: u8[>..] = [];
        json::each_member(r) { key =>
            if key == "customer" { s.customer.append(json::read_string(r, scratch)); }
            else if key == "orders" { s.orders = json::read_int(r); }
            else if key == "spent" { s.spent = json::read_number(r); }
            else { json::skip(r); }
        };
        out.push(s);
    };
    if !json::finish(r) { abort(json::message(r)); }
    return out;
}

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);

    // The document is the row. customer is computed from it, and indexed,
    // so a lookup by customer does not parse every document.
    sqlite::check(db, sqlite::exec(db, """
        create table orders(
            doc text not null check (json_valid(doc)),
            customer text generated always as (doc ->> '$.customer') virtual
        );
        create index orders_customer on orders(customer);
        """));

    add(db, 1, "ada", [Item { "bolt", 3, 0.25 }, Item { "nut", 10, 0.05 }], ["rush"]);
    add(db, 2, "grace", [Item { "gear", 1, 12.5 }, Item { "bolt", 4, 0.25 }], []);
    add(db, 3, "ada", [Item { "spring", 6, 0.8 }], ["gift", "rush"]);
    add(db, 4, "linus", [Item { "nut", 100, 0.05 }, Item { "gear", 2, 12.5 }], ["bulk"]);

    // The check constraint rejects text that is not JSON.
    print("invalid JSON rejected: ", !sqlite::exec(db, "insert into orders(doc) values('{not json')"));

    // json_each turns each order's items array into rows.
    print("\norder totals:");
    sqlite::check(db, sqlite::query(db, """
        select doc ->> '$.id', customer, round(sum((i.value ->> 'qty') * (i.value ->> 'price')), 2)
        from orders, json_each(orders.doc, '$.items') as i
        group by orders.rowid order by 1
        """).each() { row =>
        print("  #", sqlite::int(row, 0), " ", sqlite::text(row, 1), ": ", sqlite::real(row, 2));
    });

    print("\nunits sold per SKU:");
    sqlite::check(db, sqlite::query(db, """
        select i.value ->> 'sku' as sku, sum(i.value ->> 'qty') as units
        from orders, json_each(orders.doc, '$.items') as i
        group by sku order by units desc, sku
        """).each() { row =>
        print("  ", sqlite::text(row, 0), " ", sqlite::int(row, 1));
    });

    // A filter on an array member.
    var rush: i64[>..] = [];
    sqlite::check(db, sqlite::query(db, """
        select doc ->> '$.id' from orders
        where exists (select 1 from json_each(orders.doc, '$.tags') where value = ?)
        order by 1
        """).arg("rush").all(rush));
    print("\norders tagged rush: ", rush);

    // Edit a document in place: append a tag to every order of one customer.
    sqlite::check(db, sqlite::query(db,
        "update orders set doc = json_set(doc, '$.tags[#]', ?) where customer = ?")
        .arg("vip").arg("ada").exec());
    print("rows updated: ", sqlite::changes(db));
    var tags: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, "select doc -> '$.tags' from orders where doc ->> '$.id' = 3").value_text(tags));
    print("order 3 tags now: ", tags);

    // SQL builds a JSON report; Goose parses it into structs.
    var report: u8[>..] = [];
    sqlite::check(db, sqlite::query(db, """
        select json_group_array(json_object('customer', customer, 'orders', n, 'spent', spent))
        from (
            select customer, count(distinct orders.rowid) as n,
                   round(sum((i.value ->> 'qty') * (i.value ->> 'price')), 2) as spent
            from orders, json_each(orders.doc, '$.items') as i
            group by customer order by spent desc
        )
        """).value_text(report));
    print("\nreport JSON: ", report);
    for s in read_report(report) {
        print("  ", s.customer, " placed ", s.orders, " order(s), spent ", s.spent);
    }
}
