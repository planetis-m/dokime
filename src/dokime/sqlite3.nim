## SQLite3 FFI bindings for Nimony.
##
## Loads libsqlite3 with std/dynlib to avoid C type mismatches between
## Nimony's generated types and sqlite3.h. Types are kept opaque.

import std/[dynlib, syncio]

when defined(windows):
  const SqliteLib = "sqlite3.dll"
elif defined(macosx):
  const SqliteLib = "libsqlite3.dylib"
else:
  const SqliteLib = "libsqlite3.so(|.0)"

let lib = loadLibPattern(SqliteLib)
if lib == nil: quit("could not load " & SqliteLib)

# ---- Opaque handle types ----

type
  Sqlite3Obj* = object
  Sqlite3Stmt* = object

  DbConn* = nil ptr Sqlite3Obj
  Stmt* = nil ptr Sqlite3Stmt

# ---- Result codes ----

const
  SQLITE_OK*: cint         = 0
  SQLITE_ERROR*: cint      = 1
  SQLITE_INTERNAL*: cint   = 2
  SQLITE_PERM*: cint       = 3
  SQLITE_ABORT*: cint      = 4
  SQLITE_BUSY*: cint       = 5
  SQLITE_LOCKED*: cint     = 6
  SQLITE_NOMEM*: cint      = 7
  SQLITE_READONLY*: cint   = 8
  SQLITE_INTERRUPT*: cint  = 9
  SQLITE_IOERR*: cint      = 10
  SQLITE_CORRUPT*: cint    = 11
  SQLITE_NOTFOUND*: cint   = 12
  SQLITE_FULL*: cint       = 13
  SQLITE_CANTOPEN*: cint   = 14
  SQLITE_PROTOCOL*: cint   = 15
  SQLITE_EMPTY*: cint      = 16
  SQLITE_SCHEMA*: cint     = 17
  SQLITE_TOOBIG*: cint     = 18
  SQLITE_CONSTRAINT*: cint = 19
  SQLITE_MISMATCH*: cint   = 20
  SQLITE_MISUSE*: cint     = 21
  SQLITE_NOLFS*: cint      = 22
  SQLITE_AUTH*: cint       = 23
  SQLITE_FORMAT*: cint     = 24
  SQLITE_RANGE*: cint      = 25
  SQLITE_NOTADB*: cint     = 26
  SQLITE_ROW*: cint        = 100
  SQLITE_DONE*: cint       = 101

# --- Fundamental datatypes (sqlite3_column_type) ---

const
  SQLITE_INTEGER*: cint = 1
  SQLITE_FLOAT*: cint   = 2
  SQLITE_TEXT*: cint    = 3
  SQLITE_BLOB*: cint    = 4
  SQLITE_NULL*: cint    = 5

# --- Open flags ---

const
  SQLITE_OPEN_READONLY*: cint  = 0x00000001
  SQLITE_OPEN_READWRITE*: cint = 0x00000002
  SQLITE_OPEN_CREATE*: cint    = 0x00000004

# ---- Connection management ----

let sqlite3_open_v2* = cast[proc (filename: cstring; ppDb: var DbConn; flags: cint;
    zVfs: nil cstring): cint {.cdecl.}](
    lib.symAddr("sqlite3_open_v2"))

let sqlite3_close_v2* = cast[proc (db: DbConn): cint {.cdecl.}](
    lib.symAddr("sqlite3_close_v2"))

let sqlite3_errmsg* = cast[proc (db: DbConn): nil cstring {.cdecl.}](
    lib.symAddr("sqlite3_errmsg"))

# ---- Simple execution (DDL, no params) ----

let sqlite3_exec* = cast[proc (db: DbConn; sql: cstring; callback: nil pointer;
    callbackArg: nil pointer; errmsg: nil ptr cstring): cint {.cdecl.}](
    lib.symAddr("sqlite3_exec"))

# ---- Prepared statements ----

let sqlite3_prepare_v2* = cast[proc (db: DbConn; zSql: cstring; nByte: cint;
    ppStmt: var Stmt; pzTail: nil ptr cstring): cint {.cdecl.}](
    lib.symAddr("sqlite3_prepare_v2"))

let sqlite3_step* = cast[proc (s: Stmt): cint {.cdecl.}](
    lib.symAddr("sqlite3_step"))

let sqlite3_finalize* = cast[proc (s: Stmt): cint {.cdecl.}](
    lib.symAddr("sqlite3_finalize"))

let sqlite3_reset* = cast[proc (s: Stmt): cint {.cdecl.}](
    lib.symAddr("sqlite3_reset"))

let sqlite3_stmt_readonly* = cast[proc (s: Stmt): cint {.cdecl.}](
    lib.symAddr("sqlite3_stmt_readonly"))

# ---- Parameter binding ----

let sqlite3_bind_parameter_count* = cast[proc (s: Stmt): cint {.cdecl.}](
    lib.symAddr("sqlite3_bind_parameter_count"))

let sqlite3_bind_int64* = cast[proc (s: Stmt, idx: cint, value: int64): cint {.cdecl.}](
    lib.symAddr("sqlite3_bind_int64"))

let sqlite3_bind_text* = cast[proc (s: Stmt, idx: cint, text: cstring, n: cint,
    destructor: nil pointer): cint {.cdecl.}](
    lib.symAddr("sqlite3_bind_text"))

let sqlite3_bind_double* = cast[proc (s: Stmt, idx: cint, value: float64): cint {.cdecl.}](
    lib.symAddr("sqlite3_bind_double"))

let sqlite3_bind_null* = cast[proc (s: Stmt, idx: cint): cint {.cdecl.}](
    lib.symAddr("sqlite3_bind_null"))

let sqlite3_bind_blob* = cast[proc (s: Stmt, idx: cint, data: pointer, n: cint,
    destructor: nil pointer): cint {.cdecl.}](
    lib.symAddr("sqlite3_bind_blob"))

# ---- Column metadata ----

let sqlite3_column_count* = cast[proc (s: Stmt): cint {.cdecl.}](
    lib.symAddr("sqlite3_column_count"))

let sqlite3_column_type* = cast[proc (s: Stmt, col: cint): cint {.cdecl.}](
    lib.symAddr("sqlite3_column_type"))

let sqlite3_column_name* = cast[proc (s: Stmt, col: cint): nil cstring {.cdecl.}](
    lib.symAddr("sqlite3_column_name"))

let sqlite3_column_decltype* = cast[proc (s: Stmt, col: cint): nil cstring {.cdecl.}](
    lib.symAddr("sqlite3_column_decltype"))

let sqlite3_column_database_name* = cast[proc (s: Stmt, col: cint): nil cstring {.cdecl.}](
    lib.symAddr("sqlite3_column_database_name"))

let sqlite3_column_table_name* = cast[proc (s: Stmt, col: cint): nil cstring {.cdecl.}](
    lib.symAddr("sqlite3_column_table_name"))

let sqlite3_column_origin_name* = cast[proc (s: Stmt, col: cint): nil cstring {.cdecl.}](
    lib.symAddr("sqlite3_column_origin_name"))

let sqlite3_table_column_metadata* = cast[proc (db: DbConn; dbName: nil cstring;
    tableName: cstring; columnName: cstring; dataType: nil ptr cstring;
    collSeq: nil ptr cstring; notNull: var cint; primaryKey: var cint;
    autoInc: var cint): cint {.cdecl.}](
    lib.symAddr("sqlite3_table_column_metadata"))

let sqlite3_column_int64* = cast[proc (s: Stmt, col: cint): int64 {.cdecl.}](
    lib.symAddr("sqlite3_column_int64"))

let sqlite3_column_text* = cast[proc (s: Stmt, col: cint): nil cstring {.cdecl.}](
    lib.symAddr("sqlite3_column_text"))

let sqlite3_column_double* = cast[proc (s: Stmt, col: cint): float64 {.cdecl.}](
    lib.symAddr("sqlite3_column_double"))

let sqlite3_column_blob* = cast[proc (s: Stmt, col: cint): nil pointer {.cdecl.}](
    lib.symAddr("sqlite3_column_blob"))

let sqlite3_column_bytes* = cast[proc (s: Stmt, col: cint): cint {.cdecl.}](
    lib.symAddr("sqlite3_column_bytes"))

# ---- Misc ----

let sqlite3_changes* = cast[proc (db: DbConn): cint {.cdecl.}](
    lib.symAddr("sqlite3_changes"))

let sqlite3_last_insert_rowid* = cast[proc (db: DbConn): int64 {.cdecl.}](
    lib.symAddr("sqlite3_last_insert_rowid"))
