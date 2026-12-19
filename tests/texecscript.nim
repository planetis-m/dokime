## execScript runs several statements; errorMessage gives SQLite's text for
## the failure behind a raised ErrorCode.

import std/[assertions, syncio]
import ".." / "src" / dokime

proc main() {.raises.} =
  let db = connect("tests/texecscript.db")
  execScript(db, """
    DROP TABLE IF EXISTS users;
    CREATE TABLE users (id INTEGER NOT NULL, name TEXT NOT NULL, age INTEGER NOT NULL) STRICT;
    CREATE UNIQUE INDEX users_id ON users(id);
    PRAGMA journal_mode = WAL;
    """)
  discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 1'i64, "Alice", 30'i64)
  var failed = false
  try:
    discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 1'i64, "Bob", 25'i64)
  except ErrorCode as e:
    failed = true
    assert e == BadOperation
    assert errorMessage(db) == "UNIQUE constraint failed: users.id"
  assert failed
  close(db)
  echo "All execScript tests passed."

try:
  main()
except ErrorCode as e:
  echo "Unexpected ErrorCode: " & $e
  quit(1)
