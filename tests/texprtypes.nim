## Expression columns: an alias gives an expression its type, and `!` makes it
## plain; a literal is an expression too.

import std/[assertions, opt, syncio]
import ".." / "src" / dokime

proc main() {.raises.} =
  let db = connect("tests/texprtypes.db")
  discard exec(db, "DROP TABLE IF EXISTS items")
  discard exec(db, "CREATE TABLE IF NOT EXISTS items (id INTEGER NOT NULL, name TEXT NOT NULL, price REAL NOT NULL, tag TEXT, qty INTEGER) STRICT")
  discard exec(db, "INSERT INTO items VALUES (?, ?, ?, ?, ?)", 1'i64, "Widget", 9.5'f64,
    "gadget", 10'i64)
  discard exec(db, "INSERT INTO items VALUES (?, ?, ?, NULL, ?)", 2'i64, "Gadget", 2.5'f64,
    5'i64)

  let counted = query(db, "SELECT COUNT(*) AS \"n!: INTEGER\" FROM items")
  let n: int64 = counted.n
  assert n == 2

  let avg = query(db, "SELECT AVG(price) AS \"avg: REAL\" FROM items")
  let a: Opt[float64] = avg.avg
  assert a.unsafeGet == 6.0

  let upper = query(db, "SELECT UPPER(name) AS \"upper: TEXT\" FROM items WHERE id = ?", 1'i64)
  let u: Opt[string] = upper.upper
  assert u.unsafeGet == "WIDGET"

  let zeros = query(db, "SELECT zeroblob(2) AS \"z!: BLOB\"")
  let z: seq[byte] = zeros.z
  assert z == @[0'u8, 0]

  let literals = query(db, "SELECT 1 AS \"one!: INTEGER\", 'x' AS \"x!: TEXT\"")
  let one: int64 = literals[0]
  let x: string = literals[1]
  assert one == 1 and x == "x"

  close(db)
  echo "All expression type tests passed."

try:
  main()
except ErrorCode as e:
  echo "Unexpected ErrorCode: " & $e
  quit(1)
