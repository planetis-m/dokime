## Creates the validation database the tester compiles against, through the
## SQLite library itself, so no `sqlite3` command line tool is needed.

import std/syncio
import ".." / "src" / dokime / sqlite3

const Schema = """
CREATE TABLE users (id INTEGER NOT NULL, name TEXT NOT NULL, age INTEGER NOT NULL) STRICT;
CREATE TABLE profiles (id INTEGER NOT NULL, name TEXT NOT NULL, nickname TEXT, score REAL) STRICT;
CREATE TABLE notes (id INTEGER NOT NULL, title TEXT NOT NULL, body TEXT, tag TEXT) STRICT;
CREATE TABLE items (id INTEGER NOT NULL, name TEXT NOT NULL, price REAL NOT NULL, tag TEXT, qty INTEGER) STRICT;
CREATE TABLE blobs (id INTEGER NOT NULL, data BLOB NOT NULL, extra BLOB, note TEXT NOT NULL) STRICT;
"""

proc main() =
  var db: DbConn = nil
  var path = "tests/validate.db"
  var rc = sqlite3_open_v2(toCString(path), db,
      SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE, nil)
  if rc == SQLITE_OK:
    rc = sqlite3_exec(db, cstring(Schema), nil, nil, nil)
  if rc != SQLITE_OK:
    quit("could not create validation database: " & $sqlite3_errmsg(db))
  discard sqlite3_close_v2(db)

main()
