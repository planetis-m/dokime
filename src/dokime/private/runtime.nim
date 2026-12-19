import std/[opt, strutils]

import ".." / sqlite3
import cacheio

type
  RowSet*[T: tuple] = object
    stmt: sqlite3.Stmt
    rowShape: T

  ExecResult* = object
    changes*: int64
    lastRowid*: int64

  DatabaseObj = object
    conn: sqlite3.DbConn
    txActive: bool

  Transaction* = object
    db: nil Database

  Database* = ref DatabaseObj

template sqliteTransient(): pointer =
  cast[pointer](-1)

proc `=copy`*[T: tuple](dest: var RowSet[T]; src: RowSet[T]) {.error.}
proc `=dup`*[T: tuple](rs: RowSet[T]): RowSet[T] {.error.}

proc `=destroy`(db: DatabaseObj) =
  if db.conn != nil:
    discard sqlite3_close_v2(db.conn)

proc `=wasMoved`(db: var DatabaseObj) =
  db.conn = nil
  db.txActive = false

proc `=destroy`(tx: Transaction) =
  let db = tx.db
  if db != nil and db.conn != nil:
    discard sqlite3_exec(db.conn, cstring("ROLLBACK"), nil, nil, nil)
    db.txActive = false

proc `=wasMoved`(tx: var Transaction) =
  tx.db = nil

proc `=copy`(dest: var Transaction; src: Transaction) {.error.}
proc `=dup`(tx: Transaction): Transaction {.error.}

proc toErrorCode(rc: cint): ErrorCode =
  case rc
  of SQLITE_OK, SQLITE_ROW, SQLITE_DONE:
    result = Success
  of SQLITE_BUSY:
    result = BusyError
  of SQLITE_LOCKED:
    result = LockedError
  of SQLITE_NOMEM:
    result = OutOfMemError
  of SQLITE_READONLY:
    result = ReadonlyProtection
  of SQLITE_INTERRUPT:
    result = InterruptedError
  of SQLITE_IOERR, SQLITE_CANTOPEN, SQLITE_NOLFS:
    result = IOError
  of SQLITE_CORRUPT, SQLITE_NOTADB:
    result = DiskCorruption
  of SQLITE_FULL:
    result = DiskFullError
  of SQLITE_PERM, SQLITE_AUTH:
    result = PermissionDenied
  of SQLITE_NOTFOUND:
    result = NameNotFound
  of SQLITE_TOOBIG:
    result = ContentTooLong
  of SQLITE_RANGE, SQLITE_MISUSE, SQLITE_MISMATCH:
    result = ValueError
  of SQLITE_ABORT:
    result = AbortedOperation
  of SQLITE_PROTOCOL:
    result = ProtocolError
  of SQLITE_CONSTRAINT:
    result = BadOperation
  of SQLITE_SCHEMA, SQLITE_ERROR, SQLITE_INTERNAL, SQLITE_EMPTY, SQLITE_FORMAT:
    result = Failure
  else:
    result = Failure

proc checkSqlite(rc: cint) {.raises.} =
  let err = toErrorCode(rc)
  if err != Success:
    raise err

proc execSql(db: sqlite3.DbConn; sql: cstring) {.raises.} =
  checkSqlite(sqlite3_exec(db, sql, nil, nil, nil))

proc requireOpenDatabase(db: Database): sqlite3.DbConn {.raises.} =
  if db == nil or db.conn == nil:
    raise BadOperation
  if db.txActive:
    raise BadOperation
  result = db.conn

proc requireActiveTransaction(tx: Transaction): sqlite3.DbConn {.raises.} =
  let db = tx.db
  if db == nil or db.conn == nil:
    raise BadOperation
  result = db.conn

proc validSavepointName(name: string): bool =
  if name.len == 0 or name.len > 63:
    return false
  result = isValidIdent(name)

proc savepointSql(name: string; keyword: string): string {.raises.} =
  if not validSavepointName(name):
    raise ValueError
  result = keyword & " " & name

proc isActive*(tx: Transaction): bool =
  let db = tx.db
  result = db != nil and db.conn != nil

proc databaseHandle(db: sqlite3.DbConn): sqlite3.DbConn =
  result = db

proc databaseHandle(db: Database): sqlite3.DbConn {.raises.} =
  result = requireOpenDatabase(db)

proc databaseHandle(tx: Transaction): sqlite3.DbConn {.raises.} =
  result = requireActiveTransaction(tx)

proc connect*(path: sink string): Database {.raises.} =
  var db: sqlite3.DbConn = nil
  let rc = sqlite3_open_v2(toCString(path), db,
      cint(SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE), nil)
  if rc != SQLITE_OK:
    if db != nil:
      discard sqlite3_close_v2(db)
    checkSqlite(rc)
  result = Database(conn: db, txActive: false)

proc close*(db: sqlite3.DbConn) {.raises.} =
  checkSqlite(sqlite3_close_v2(db))

proc close*(db: Database) {.raises.} =
  let conn = requireOpenDatabase(db)
  checkSqlite(sqlite3_close_v2(conn))
  db.conn = nil

proc execScript*(db: Database; sql: string) {.raises.} =
  ## Runs `sql`, one or more statements separated by semicolons, and discards
  ## any rows. Nothing validates it at compile time: it is for a schema
  ## script, the one that also builds the development database.
  var text = sql
  execSql(requireOpenDatabase(db), toCString(text))

proc errorMessage*(db: Database): string =
  ## SQLite's message for the connection's latest failure. Dokime raises only
  ## an `ErrorCode`, so a handler that reports the failure reads the text here.
  result = ""
  if db.conn != nil:
    let msg = sqlite3_errmsg(db.conn)
    if msg != nil:
      result = fromCString(msg)

proc begin*(db: Database): Transaction {.raises.} =
  let conn = requireOpenDatabase(db)
  execSql(conn, cstring("BEGIN"))
  db.txActive = true
  result = Transaction(db: db)

proc commit*(tx: var Transaction) {.raises.} =
  let db = tx.db
  if db == nil or db.conn == nil:
    raise BadOperation
  execSql(db.conn, cstring("COMMIT"))
  db.txActive = false
  tx.db = nil

proc rollback*(tx: var Transaction) {.raises.} =
  let db = tx.db
  if db == nil or db.conn == nil:
    raise BadOperation
  execSql(db.conn, cstring("ROLLBACK"))
  db.txActive = false
  tx.db = nil

proc savepoint*(tx: Transaction; name: string) {.raises.} =
  var sql = savepointSql(name, "SAVEPOINT")
  execSql(requireActiveTransaction(tx), toCString(sql))

proc release*(tx: Transaction; name: string) {.raises.} =
  var sql = savepointSql(name, "RELEASE SAVEPOINT")
  execSql(requireActiveTransaction(tx), toCString(sql))

proc rollback*(tx: Transaction; name: string) {.raises.} =
  var sql = savepointSql(name, "ROLLBACK TO SAVEPOINT")
  execSql(requireActiveTransaction(tx), toCString(sql))

proc prepareStmtBytes(db: sqlite3.DbConn; sql: cstring;
    sqlLen: int): sqlite3.Stmt {.raises.} =
  var stmt: sqlite3.Stmt = nil
  let rc = sqlite3_prepare_v2(db, sql, sqlLen.cint, stmt, nil)
  checkSqlite(rc)
  result = stmt

template prepareStmt*(target: untyped; sql: typed; sqlLen: int): untyped =
  prepareStmtBytes(databaseHandle(target), cstring(sql), sqlLen)

proc finalizeStmtCode*(stmt: sqlite3.Stmt): cint =
  result = sqlite3_finalize(stmt)

proc stepStmtCode*(stmt: sqlite3.Stmt): cint =
  result = sqlite3_step(stmt)

proc stepReturnedRow*(rc: cint): bool =
  result = rc == SQLITE_ROW

proc checkFinalizeCode*(rc: cint) {.raises.} =
  if rc != SQLITE_OK:
    checkSqlite(rc)

proc checkStepCode*(rc: cint) {.raises.} =
  if rc != SQLITE_ROW and rc != SQLITE_DONE:
    checkSqlite(rc)

proc requireStepRow*(rc: cint) {.raises.} =
  if rc != SQLITE_ROW:
    raise BadOperation

proc bindInt64(stmt: sqlite3.Stmt; idx: int; value: int64) {.raises.} =
  checkSqlite(sqlite3_bind_int64(stmt, idx.cint, value))

proc bindText(stmt: sqlite3.Stmt; idx: int; value: string) {.raises.} =
  var v = value
  checkSqlite(sqlite3_bind_text(stmt, idx.cint, toCString(v),
      value.len.cint, sqliteTransient()))

proc bindFloat64(stmt: sqlite3.Stmt; idx: int; value: float64) {.raises.} =
  checkSqlite(sqlite3_bind_double(stmt, idx.cint, value))

proc bindBlob(stmt: sqlite3.Stmt; idx: int; value: seq[byte]) {.raises.} =
  # A zero-length BLOB still needs a non-nil pointer, or SQLite binds NULL.
  var empty = 0'u8
  let data = if value.len > 0: pointer(addr value[0]) else: pointer(addr empty)
  checkSqlite(sqlite3_bind_blob(stmt, idx.cint, data, value.len.cint,
      sqliteTransient()))

proc bindNull*(stmt: sqlite3.Stmt; idx: int) {.raises.} =
  checkSqlite(sqlite3_bind_null(stmt, idx.cint))

proc bindParam*(stmt: sqlite3.Stmt; idx: int; value: int64) {.raises.} =
  bindInt64(stmt, idx, value)

proc bindParam*(stmt: sqlite3.Stmt; idx: int; value: string) {.raises.} =
  bindText(stmt, idx, value)

proc bindParam*(stmt: sqlite3.Stmt; idx: int; value: float64) {.raises.} =
  bindFloat64(stmt, idx, value)

proc bindParam*(stmt: sqlite3.Stmt; idx: int; value: seq[byte]) {.raises.} =
  bindBlob(stmt, idx, value)

proc bindParam*[T](stmt: sqlite3.Stmt; idx: int; value: Opt[T]) {.raises, untyped.} =
  if value.isSome:
    bindParam(stmt, idx, value.unsafeGet)
  else:
    bindNull(stmt, idx)

proc emptyStmt*(): sqlite3.Stmt =
  result = nil

proc bindNextParam*(stmt: sqlite3.Stmt; idx: var int; value: int64) {.raises.} =
  bindParam(stmt, idx, value)
  inc idx

proc bindNextParam*(stmt: sqlite3.Stmt; idx: var int; value: string) {.raises.} =
  bindParam(stmt, idx, value)
  inc idx

proc bindNextParam*(stmt: sqlite3.Stmt; idx: var int; value: float64) {.raises.} =
  bindParam(stmt, idx, value)
  inc idx

proc bindNextParam*(stmt: sqlite3.Stmt; idx: var int; value: seq[byte]) {.raises.} =
  bindParam(stmt, idx, value)
  inc idx

proc bindNextParam*[T](stmt: sqlite3.Stmt; idx: var int; value: Opt[T]) {.raises, untyped.} =
  bindParam(stmt, idx, value)
  inc idx

proc columnInt64*(stmt: sqlite3.Stmt; col: int): int64 =
  result = sqlite3_column_int64(stmt, col.cint)

proc columnString*(stmt: sqlite3.Stmt; col: int): string =
  # The length comes from SQLite, so text with a zero byte is read whole.
  let cstr = sqlite3_column_text(stmt, col.cint)
  if cstr != nil:
    result = fromCString(cstr, sqlite3_column_bytes(stmt, col.cint).int)
  else:
    result = ""

proc columnFloat64*(stmt: sqlite3.Stmt; col: int): float64 =
  result = sqlite3_column_double(stmt, col.cint)

proc columnBlob*(stmt: sqlite3.Stmt; col: int): seq[byte] =
  let data = sqlite3_column_blob(stmt, col.cint)
  let n = sqlite3_column_bytes(stmt, col.cint).int
  result = newSeq[byte](n)
  if n > 0 and data != nil:
    copyMem(addr result[0], data, n)

proc columnOptInt64*(stmt: sqlite3.Stmt; col: int): Opt[int64] =
  if sqlite3_column_type(stmt, col.cint) == SQLITE_NULL:
    result = none[int64]()
  else:
    result = some(columnInt64(stmt, col))

proc columnOptString*(stmt: sqlite3.Stmt; col: int): Opt[string] =
  if sqlite3_column_type(stmt, col.cint) == SQLITE_NULL:
    result = none[string]()
  else:
    result = some(columnString(stmt, col))

proc columnOptFloat64*(stmt: sqlite3.Stmt; col: int): Opt[float64] =
  if sqlite3_column_type(stmt, col.cint) == SQLITE_NULL:
    result = none[float64]()
  else:
    result = some(columnFloat64(stmt, col))

proc columnOptBlob*(stmt: sqlite3.Stmt; col: int): Opt[seq[byte]] =
  if sqlite3_column_type(stmt, col.cint) == SQLITE_NULL:
    result = none[seq[byte]]()
  else:
    result = some(columnBlob(stmt, col))

proc initRows*[T: tuple](stmt: sqlite3.Stmt; rowShape: T): RowSet[T] =
  result = RowSet[T](stmt: stmt, rowShape: rowShape)

proc assignColumn(field: var int64; stmt: sqlite3.Stmt; col: int) =
  field = columnInt64(stmt, col)

proc assignColumn(field: var string; stmt: sqlite3.Stmt; col: int) =
  field = columnString(stmt, col)

proc assignColumn(field: var float64; stmt: sqlite3.Stmt; col: int) =
  field = columnFloat64(stmt, col)

proc assignColumn(field: var seq[byte]; stmt: sqlite3.Stmt; col: int) =
  field = columnBlob(stmt, col)

proc assignColumn(field: var Opt[int64]; stmt: sqlite3.Stmt; col: int) =
  field = columnOptInt64(stmt, col)

proc assignColumn(field: var Opt[string]; stmt: sqlite3.Stmt; col: int) =
  field = columnOptString(stmt, col)

proc assignColumn(field: var Opt[float64]; stmt: sqlite3.Stmt; col: int) =
  field = columnOptFloat64(stmt, col)

proc assignColumn(field: var Opt[seq[byte]]; stmt: sqlite3.Stmt; col: int) =
  field = columnOptBlob(stmt, col)

proc decodeRow[T: tuple](rows: RowSet[T]): T =
  result = rows.rowShape
  var col = 0
  for field in fields(result):
    assignColumn(field, rows.stmt, col)
    inc col

iterator items*[T: tuple](rows: sink RowSet[T]): T {.sideEffect, raises.} =
  var
    stepRc = SQLITE_OK
    finalizeRc = SQLITE_OK
    exhausted = false
  try:
    while true:
      stepRc = stepStmtCode(rows.stmt)
      if stepRc == SQLITE_ROW:
        yield decodeRow(rows)
      else:
        exhausted = true
        break
  finally:
    finalizeRc = finalizeStmtCode(rows.stmt)
  if exhausted:
    checkStepCode(stepRc)
    checkFinalizeCode(finalizeRc)

proc execStmtForDb(db: sqlite3.DbConn; stmt: sqlite3.Stmt): ExecResult {.raises.} =
  result = ExecResult(changes: 0, lastRowid: 0)
  let readOnly = sqlite3_stmt_readonly(stmt) != 0
  let stepRc = stepStmtCode(stmt)
  var
    resultChanges: int64 = 0
    resultLastInsertRowid: int64 = 0

  if stepRc == SQLITE_ROW or stepRc == SQLITE_DONE:
    if readOnly:
      resultChanges = 0
    else:
      resultChanges = sqlite3_changes(db).int64
    resultLastInsertRowid = sqlite3_last_insert_rowid(db)

  let finalizeRc = finalizeStmtCode(stmt)
  checkStepCode(stepRc)
  checkFinalizeCode(finalizeRc)

  result = ExecResult(
    changes: resultChanges,
    lastRowid: resultLastInsertRowid)

template execStmt*(target: untyped; stmt: sqlite3.Stmt): untyped =
  execStmtForDb(databaseHandle(target), stmt)
