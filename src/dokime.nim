## dokime — Compile-time validated SQL for Nimony.
##
## ```nim
## import dokime
## var db = connect("mydb.sqlite")
## let row = query(db, "SELECT id, name FROM users WHERE id = ?", 42'i64)
## echo row.id     # int64
## echo row.name   # string
## ```

import dokime/private/runtime

export Database, connect, close, execScript, errorMessage, ExecResult, RowSet, items,
  Transaction, begin, commit, rollback, isActive, savepoint, release

template query*(): untyped {.varargs, plugin: "dokime/private/queryplugin".}
  ## Compile-time validated SQL query that returns exactly one row.
  ##
  ## The SQL string is checked against your development database at compile time.
  ## Set `DOKIME_DATABASE_PATH` to point to that database.
  ##
  ## ```nim
  ## let row = query(db, "SELECT id, name FROM users WHERE id = ?", userId)
  ## echo row.id
  ## ```

template queryOne*(): untyped {.varargs, plugin: "dokime/private/queryplugin".}
  ## Alias for `query`.

template queryOpt*(): untyped {.varargs, plugin: "dokime/private/queryplugin".}
  ## Compile-time validated SQL query that may return zero rows.
  ##
  ## Returns `Opt[tuple[...]]`.  Use when the absence of a matching row is
  ## expected and should not raise an error.
  ##
  ## ```nim
  ## let maybe = queryOpt(db, "SELECT name FROM users WHERE id = ?", uid)
  ## if maybe.isSome:
  ##   echo maybe.get.name
  ## ```

template rows*(): untyped {.varargs, plugin: "dokime/private/queryplugin".}
  ## Compile-time validated SQL query that returns all matching rows.
  ##
  ## Returns a value that can be iterated with `for`:
  ##
  ## ```nim
  ## for row in rows(db, "SELECT id, name FROM users"):
  ##   echo row.id, " ", row.name
  ## ```

template exec*(): untyped {.varargs, plugin: "dokime/private/queryplugin".}
  ## Compile-time validated SQL command with no result columns.
  ##
  ## Use for INSERT, UPDATE, DELETE, DDL, BEGIN, COMMIT, and ROLLBACK.
  ## `Opt[T]` parameters bind `none` as SQL `NULL`.
  ## Returns an `ExecResult` with `.changes` (rows affected) and
  ## `.lastRowid` fields.
  ##
  ## ```nim
  ## let result = exec(db, "UPDATE users SET active = 1 WHERE id = ?", uid)
  ## echo result.changes
  ## ```
