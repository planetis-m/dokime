## Negative test: optional block introduces a column error in one variant.
## Expected: dokime: no such column: nonexistent in optional SQL variant 1

import ".." / "src" / dokime

proc main() =
  let db = connect("tests/validate.db")
  discard query(db, "SELECT id FROM users WHERE 1=1 [AND nonexistent = ?]", 1'i64)

main()
