## Negative test: optional block with multiple parameters.
## Expected: must contain exactly one ? parameter outside string literals; found 2

import ".." / "src" / dokime

proc main() =
  let db = connect("tests/validate.db")
  discard query(db, "SELECT id FROM users WHERE [id = ? AND name = ?]", 1'i64, "Alice")

main()
