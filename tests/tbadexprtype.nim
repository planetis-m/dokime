## An expression column with neither a declared type nor a typed alias fails
## to compile.
## Expected: dokime compile error `column "n" has no declared type`.

import std/syncio
import ".." / "src" / dokime

proc main() {.raises.} =
  let db = connect("tests/validate.db")
  let row = query(db, "SELECT COUNT(*) AS n FROM users")
  echo row.n

try:
  main()
except ErrorCode:
  quit(1)
