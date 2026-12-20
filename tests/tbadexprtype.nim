## An expression column with neither a declared type nor a typed alias fails
## to compile.
## Expected: dokime: column "n" has no declared type; give it a typed alias such as AS "n: INTEGER"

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
