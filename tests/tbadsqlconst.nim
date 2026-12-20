## Negative test: the SQL argument is a constant, not a string literal.
## Expected: dokime compile error "the SQL must be a string literal".

import ".." / "src" / dokime

const Sql = "SELECT id FROM users"

proc main() =
  let db = connect("tests/validate.db")
  discard query(db, Sql)

main()
