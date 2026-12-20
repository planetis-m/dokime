## Negative test: parameter count mismatch (too few parameters).
## Expected: dokime: expected 2 SQL parameter(s), got 1

import ".." / "src" / dokime

proc main() =
  let db = connect("tests/validate.db")
  discard query(db, "SELECT id, name FROM users WHERE id = ? AND age = ?", 1'i64)

main()
