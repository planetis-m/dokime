## Negative test: parameter count mismatch (too many parameters).
## Expected: dokime: expected 1 SQL parameter(s), got 2

import ".." / "src" / dokime

proc main() =
  let db = connect("tests/validate.db")
  discard query(db, "SELECT id, name FROM users WHERE id = ?", 1'i64, 2'i64)

main()
