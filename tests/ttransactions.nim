## transaction(db): commits when the body finishes, rolls back when it raises
## or returns early; savepoints run through exec.

import std/[assertions, syncio]
import ".." / "src" / dokime

proc exists(db: Database; id: int64): bool {.raises.} =
  result = queryOpt(db, "SELECT id FROM users WHERE id = ?", id).isSome

proc insertThenReturn(db: Database) {.raises.} =
  transaction(db):
    discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 3'i64, "Lin", 29'i64)
    return

proc main() {.raises.} =
  let db = connect("tests/ttransactions.db")
  discard exec(db, "DROP TABLE IF EXISTS users")
  discard exec(db, "CREATE TABLE IF NOT EXISTS users (id INTEGER NOT NULL, name TEXT NOT NULL, age INTEGER NOT NULL) STRICT")

  block commit_persists:
    transaction(db):
      discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 1'i64, "Ada", 36'i64)
      let row = query(db, "SELECT name FROM users WHERE id = ?", 1'i64)
      assert row.name == "Ada"
    assert exists(db, 1'i64)

  block raise_rolls_back:
    var raised = false
    try:
      transaction(db):
        discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 2'i64, "Grace", 40'i64)
        raise ValueError
    except ErrorCode as e:
      assert e == ValueError
      raised = true
    assert raised
    assert not exists(db, 2'i64)

  block return_rolls_back:
    insertThenReturn(db)
    assert not exists(db, 3'i64)

  block savepoint_rollback:
    transaction(db):
      discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 4'i64, "Edsger", 42'i64)
      discard exec(db, "SAVEPOINT after_edsger")
      discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 5'i64, "Barbara", 38'i64)
      discard exec(db, "ROLLBACK TO after_edsger")
      discard exec(db, "RELEASE after_edsger")
    assert exists(db, 4'i64)
    assert not exists(db, 5'i64)

  block nested_begin_raises_and_rolls_back:
    var raised = false
    try:
      transaction(db):
        discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 6'i64, "Niklaus", 50'i64)
        transaction(db):
          discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 7'i64, "Tony", 60'i64)
    except ErrorCode:
      raised = true
    assert raised
    assert not exists(db, 6'i64)
    assert not exists(db, 7'i64)

  block next_transaction_after_rollback:
    transaction(db):
      discard exec(db, "INSERT INTO users VALUES (?, ?, ?)", 8'i64, "Frances", 45'i64)
    assert exists(db, 8'i64)

  close(db)
  echo "All transaction tests passed."

try:
  main()
except ErrorCode as e:
  echo "Unexpected ErrorCode: " & $e
  quit(1)
