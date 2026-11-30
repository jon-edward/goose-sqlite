// SQL that computes: window functions, recursive common table expressions,
// and a Mandelbrot set drawn by one SELECT.
//
// Shows: running totals, rank, lag, moving averages and per-group shares
// with OVER (...), the WINDOW clause, a recursive CTE that walks a tree, one
// that fills in missing dates, and one that iterates a function.
import sqlite from "..";
import std;

// v with one decimal, right-aligned in width columns
fn num(out: u8[>..]&, v: f64, width: i64) {
    var t: u8[>..] = [];
    format_flt(t, v, 1);
    for i in width - t.len { out.push(' '); }
    out.append(t);
}

struct Sale { day: u8[..10], region: u8[..8], amount: f64 }
struct Person { id: i64, name: u8[..12], boss: sqlite::Null<i64> }

fn main() {
    let db, ok = sqlite::open_memory();
    defer sqlite::close(db);
    sqlite::check(db, ok);
    sqlite::check(db, sqlite::create_table<Sale>(db, "sales"));
    sqlite::check(db, sqlite::create_table<Person>(db, "people"));

    let sales = [
        Sale { "2026-03-01", "north", 120.0 }, Sale { "2026-03-01", "south", 80.0 },
        Sale { "2026-03-02", "north", 95.0 },  Sale { "2026-03-02", "south", 130.0 },
        Sale { "2026-03-04", "north", 160.0 }, Sale { "2026-03-04", "south", 70.0 },
        Sale { "2026-03-05", "north", 110.0 }, Sale { "2026-03-05", "south", 140.0 },
    ];
    sqlite::check(db, sqlite::insert_all(db, "sales", sales));

    // One pass over the rows; each OVER clause sees its own window of them.
    print("day         region  amount  running  rank  vs prev  3-day avg  share of day");
    sqlite::check(db, sqlite::query(db, """
        select day, region, amount,
               sum(amount) over (partition by region order by day) as running,
               rank() over (partition by day order by amount desc) as rank,
               amount - lag(amount) over r as change,
               round(avg(amount) over (r rows between 2 preceding and current row), 1) as avg3,
               round(100.0 * amount / sum(amount) over (partition by day), 1) as share
        from sales
        window r as (partition by region order by day)
        order by day, region
        """).each() { row =>
        var line: u8[>..] = [];
        format(line, sqlite::text(row, 0), "  ", sqlite::text(row, 1));
        while line.len < 20 { line.push(' '); }
        num(line, sqlite::real(row, 2), 6);
        line.append("  ");
        num(line, sqlite::real(row, 3), 7);
        format(line, "  ", sqlite::int(row, 4), "     ");
        if sqlite::is_null(row, 5) { line.append("     -"); } else { num(line, sqlite::real(row, 5), 6); }
        line.append("  ");
        num(line, sqlite::real(row, 6), 9);
        line.append("  ");
        num(line, sqlite::real(row, 7), 6);
        line.append("%");
        print(line);
    });

    // A recursive CTE makes the missing dates, so a day with no sales shows up.
    print("\ndaily totals, gaps filled:");
    sqlite::check(db, sqlite::query(db, """
        with recursive days(d) as (
            select min(day) from sales
            union all
            select date(d, '+1 day') from days where d < (select max(day) from sales)
        )
        select d, coalesce(sum(amount), 0) from days left join sales on sales.day = days.d
        group by d order by d
        """).each() { row =>
        print("  ", sqlite::text(row, 0), "  ", sqlite::real(row, 1));
    });

    // A recursive CTE walks a tree: every person under their boss, depth first.
    let people = [
        Person { 1, "Ada", sqlite::none<i64>() }, Person { 2, "Grace", sqlite::some(1) },
        Person { 3, "Linus", sqlite::some(1) },   Person { 4, "Barbara", sqlite::some(2) },
        Person { 5, "Ken", sqlite::some(3) },     Person { 6, "Dennis", sqlite::some(3) },
        Person { 7, "Frances", sqlite::some(4) },
    ];
    sqlite::check(db, sqlite::insert_all(db, "people", people));
    print("\norg chart:");
    sqlite::check(db, sqlite::query(db, """
        with recursive tree(id, name, depth, path) as (
            select id, name, 0, name from people where boss is null
            union all
            select p.id, p.name, t.depth + 1, t.path || ' > ' || p.name
            from people p join tree t on p.boss = t.id
            order by 3 desc
        )
        select depth, name, path from tree
        """).each() { row =>
        var line: u8[>..] = [];
        for i in sqlite::int(row, 0) { line.append("    "); }
        format(line, sqlite::text(row, 1), "    (", sqlite::text(row, 2), ")");
        print("  ", line);
    });

    // The Mandelbrot set, from one SELECT: a recursive CTE iterates
    // z = z^2 + c for every point of a grid, and group_concat draws it.
    print("\nthe Mandelbrot set, in SQL:");
    sqlite::check(db, sqlite::query(db, """
        with recursive
            xs(x) as (select -2.2 union all select x + 0.05 from xs where x < 0.75),
            ys(y) as (select -1.2 union all select y + 0.1 from ys where y < 1.15),
            z(cx, cy, zx, zy, n) as (
                select x, y, 0.0, 0.0, 0 from xs, ys
                union all
                select cx, cy, zx * zx - zy * zy + cx, 2.0 * zx * zy + cy, n + 1
                from z where zx * zx + zy * zy < 4.0 and n < 30
            ),
            depth(cx, cy, n) as (select cx, cy, max(n) from z group by cx, cy)
        select group_concat(case when n >= 30 then '@' else substr(' .:-=+*%#', 1 + n * 9 / 30, 1) end, '') from (
            select cx, cy, n from depth order by cy, cx
        ) group by cy order by cy
        """).each() { row => print("  ", sqlite::text(row, 0)); });
}
