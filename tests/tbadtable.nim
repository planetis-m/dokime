## Negative test: query references a nonexistent table.
## Expected: dokime: no such table: nonexistent

import ".." / "src" / dokime

proc main() =
  let db = connect("tests/validate.db")
  discard query(db, "SELECT id, name FROM nonexistent WHERE id = ?", 1'i64)

main()
