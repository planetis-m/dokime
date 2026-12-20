## BLOB columns decode to seq[byte] and seq[byte] parameters bind as BLOBs,
## zero bytes included; text with a zero byte is read whole.

import std/[assertions, opt, syncio]
import ".." / "src" / dokime

proc main() {.raises.} =
  let db = connect("tests/tblob.db")
  discard exec(db, "DROP TABLE IF EXISTS blobs")
  discard exec(db, "CREATE TABLE IF NOT EXISTS blobs (id INTEGER NOT NULL, data BLOB NOT NULL, extra BLOB, note TEXT NOT NULL) STRICT")
  let bytes = @[0'u8, 1, 0, 255]
  discard exec(db, "INSERT INTO blobs VALUES (?, ?, ?, ?)", 1'i64, bytes,
    none[seq[byte]](), "a\0b")
  discard exec(db, "INSERT INTO blobs VALUES (?, ?, ?, ?)", 2'i64, newSeq[byte](0),
    some(@[7'u8]), "")

  let one = query(db, "SELECT data, extra, note FROM blobs WHERE id = ?", 1'i64)
  assert one.data == bytes
  assert one.extra.isNone
  assert one.note == "a\0b"

  let two = query(db, "SELECT data, extra FROM blobs WHERE id = ?", 2'i64)
  assert two.data.len == 0
  assert two.extra.isSome and two.extra.unsafeGet == @[7'u8]

  # An empty BLOB is a BLOB, not NULL.
  let kind = query(db, "SELECT typeof(data) AS \"kind!: TEXT\" FROM blobs WHERE id = ?", 2'i64)
  assert kind.kind == "blob"

  var total = 0
  for row in rows(db, "SELECT data FROM blobs ORDER BY id"):
    total = total + row.data.len
  assert total == 4
  close(db)
  echo "All BLOB tests passed."

try:
  main()
except ErrorCode as e:
  echo "Unexpected ErrorCode: " & $e
  quit(1)
