## An enum parameter binds as its text; `Opt` of one binds that or NULL.

import std/[assertions, opt, syncio]
import ".." / "src" / dokime

type
  Status = enum
    stOpen = "OPEN"
    stClosed = "CLOSED"

proc main() {.raises.} =
  let db = connect("tests/tenumparams.db")
  discard exec(db, "DROP TABLE IF EXISTS notes")
  discard exec(db, "CREATE TABLE IF NOT EXISTS notes (id INTEGER NOT NULL, title TEXT NOT NULL, body TEXT, tag TEXT) STRICT")

  discard exec(db, "INSERT INTO notes VALUES (?, ?, ?, ?)", 1'i64, stOpen, none[string](),
    none[Status]())
  let opened = query(db, "SELECT title, tag FROM notes WHERE id = ?", 1'i64)
  assert opened.title == "OPEN"
  assert opened.tag.isNone

  discard exec(db, "UPDATE notes SET title = ?, tag = ? WHERE id = ?",
    stClosed, some(stOpen), 1'i64)
  let closed = query(db, "SELECT title, tag FROM notes WHERE title = ?", stClosed)
  assert closed.tag.unsafeGet == "OPEN"

  # An optional clause takes an `Opt` of an enum like any other parameter.
  var ids: seq[int64] = @[]
  for row in rows(db, "SELECT id FROM notes WHERE 1 = 1 [AND title = ?]", some(stOpen)):
    ids.add row.id
  assert ids.len == 0
  for row in rows(db, "SELECT id FROM notes WHERE 1 = 1 [AND title = ?]", some(stClosed)):
    ids.add row.id
  assert ids.len == 1
  close(db)
  echo "All enum parameter tests passed."

try:
  main()
except ErrorCode as e:
  echo "Unexpected ErrorCode: " & $e
  quit(1)
