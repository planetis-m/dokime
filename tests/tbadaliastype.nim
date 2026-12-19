## A column alias that names no SQLite type fails to compile.

import std/syncio
import ".." / "src" / dokime

proc main() {.raises.} =
  let db = connect("tests/tbadaliastype.db")
  let row = query(db, "SELECT age AS \"age: NUMBER\" FROM users")
  echo row.age

try:
  main()
except ErrorCode:
  quit(1)
