## Column aliases that declare a type or nullability: `AS "name: TYPE"`,
## `AS "name?"`, `AS "name!"`, for what the schema cannot tell.

import std/[assertions, opt, syncio]
import ".." / "src" / dokime

proc main() {.raises.} =
  let db = connect("tests/talias.db")
  discard exec(db, "DROP TABLE IF EXISTS users")
  discard exec(db, "DROP TABLE IF EXISTS items")
  discard exec(db, "CREATE TABLE IF NOT EXISTS users (id INTEGER NOT NULL, name TEXT NOT NULL, age INTEGER NOT NULL) STRICT")
  discard exec(db, "CREATE TABLE IF NOT EXISTS items (id INTEGER NOT NULL, name TEXT NOT NULL, price REAL NOT NULL, tag TEXT, qty INTEGER) STRICT")
  discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 1'i64, "Alice", 30'i64)
  discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 2'i64, "Bob", 25'i64)
  discard exec(db, "INSERT INTO items VALUES (?, ?, ?, ?, ?)", 1'i64, "Widget", 9.5'f64,
    "gadget", 10'i64)

  # An aggregate the name heuristics cannot type gets its type from the alias.
  let total = query(db, "SELECT SUM(qty) AS \"total!: INTEGER\" FROM items")
  let n: int64 = total.total
  assert n == 10

  let ratio = query(db, "SELECT price / 2 AS \"half: real\" FROM items WHERE id = ?", 1'i64)
  let half: Opt[float64] = ratio.half
  assert half.unsafeGet == 4.75

  # A NOT NULL column on the outer side of a LEFT JOIN can still be NULL.
  var seen: seq[Opt[string]] = @[]
  for row in rows(db, """
      SELECT u.id, i.name AS "item?" FROM users u
      LEFT JOIN items i ON i.id = u.id ORDER BY u.id"""):
    seen.add row.item
  assert seen.len == 2 and seen[0].unsafeGet == "Widget" and seen[1].isNone

  # A `?` inside a quoted alias is not a parameter of an optional clause.
  var older: seq[Opt[string]] = @[]
  for row in rows(db, """
      SELECT i.name AS "item?" FROM users u
      LEFT JOIN items i ON i.id = u.id
      WHERE 1 = 1 [AND u.age >= ?] ORDER BY u.id""", some(28'i64)):
    older.add row.item
  assert older.len == 1 and older[0].unsafeGet == "Widget"

  # A nullable column known to hold a value.
  let tag = query(db, "SELECT tag AS \"tag!\" FROM items WHERE tag IS NOT NULL")
  let t: string = tag.tag
  assert t == "gadget"

  # An unaliased expression with a colon is not an annotation.
  let clock = query(db, "SELECT strftime('%H:%M', '2026-01-01 10:30')")
  assert clock[0].unsafeGet == "10:30"
  close(db)
  echo "All alias tests passed."

try:
  main()
except ErrorCode as e:
  echo "Unexpected ErrorCode: " & $e
  quit(1)
