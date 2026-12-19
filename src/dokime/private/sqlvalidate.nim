## SQL validation against a live SQLite database.
##
## Prepares a SQL statement with the development database pointed to by
## `DOKIME_DATABASE_PATH`, reads back column metadata (name, declared type and
## nullability) and mirrors the result to the offline cache so subsequent
## builds can validate without a database connection.

import std / [envvars, strutils]

import plugins
import cacheio, dynamicquery
import ".." / sqlite3

func isLiteralKind(s: string): ColumnKind =
  result = ckNull
  let t = s.strip
  if t.len == 0:
    discard
  elif t.startsWith("'") and t.endsWith("'"):
    result = ckText
  else:
    var i = 0
    if t[i] == '-':
      inc i
    var dotSeen = false
    var hasDigit = false
    while i < t.len:
      case t[i]
      of '0'..'9':
        hasDigit = true
        inc i
      of '.':
        if dotSeen:
          return ckNull
        dotSeen = true
        inc i
      else:
        return ckNull
    result = if hasDigit: ckInteger else: ckNull

func isKnownNotNull(colName: string): bool =
  let n = colName.toLowerAscii
  if n.startsWith("count(") or n.startsWith("exists(") or
     n.startsWith("typeof(") or n.startsWith("quote(") or
     n.startsWith("zeroblob(") or n.startsWith("randomblob(") or
     n.startsWith("random(") or n.startsWith("row_number(") or
     n.startsWith("rank(") or n.startsWith("dense_rank(") or
     n.startsWith("ntile(") or n.startsWith("percent_rank(") or
     n.startsWith("cume_dist(") or
     n.startsWith("sqlite_version(") or n.startsWith("sqlite_source_id(") or
     n.startsWith("last_insert_rowid(") or n.startsWith("changes(") or
     n.startsWith("total_changes(") or n.startsWith("char("):
    result = true
  elif n == "current_date" or n == "current_time" or n == "current_timestamp":
    result = true
  elif isLiteralKind(colName) != ckNull:
    result = true
  else:
    result = false

func toColumnKind(typeName: string): ColumnKind =
  # A declared type keeps the case it was written in.
  case typeName.toUpperAscii
  of "INTEGER", "INT": result = ckInteger
  of "TEXT", "STRING": result = ckText
  of "REAL", "FLOAT", "DOUBLE": result = ckReal
  of "BLOB": result = ckBlob
  else: result = ckNull

func inferExprKind(colName: string): ColumnKind =
  let n = colName.toLowerAscii
  if n.startsWith("count(") or n.startsWith("exists(") or n.startsWith("random(") or
     n.startsWith("row_number(") or n.startsWith("rank(") or
     n.startsWith("dense_rank(") or n.startsWith("ntile(") or
     n.startsWith("length(") or
     n.startsWith("instr(") or n.startsWith("unicode(") or
     n.startsWith("changes(") or n.startsWith("total_changes(") or
     n.startsWith("last_insert_rowid("):
    result = ckInteger
  elif n.startsWith("percent_rank(") or n.startsWith("cume_dist(") or
      n.startsWith("avg(") or n.startsWith("total(") or
      n.startsWith("round(") or n.startsWith("julianday("):
    result = ckReal
  elif n.startsWith("typeof(") or n.startsWith("quote(") or
      n.startsWith("upper(") or n.startsWith("lower(") or
      n.startsWith("trim(") or n.startsWith("ltrim(") or
      n.startsWith("rtrim(") or n.startsWith("substr(") or
      n.startsWith("replace(") or n.startsWith("hex(") or
      n.startsWith("strftime(") or n.startsWith("date(") or
      n.startsWith("datetime(") or n.startsWith("time(") or
      n.startsWith("soundex(") or n.startsWith("printf(") or
      n.startsWith("format(") or n.startsWith("sqlite_version(") or
      n.startsWith("sqlite_source_id(") or n.startsWith("char("):
    result = ckText
  elif n.startsWith("zeroblob(") or n.startsWith("randomblob("):
    result = ckBlob
  elif n == "current_date" or n == "current_time" or n == "current_timestamp":
    result = ckText
  else:
    result = isLiteralKind(colName)

type
  Nullability = enum
    nuInferred, nuNullable, nuNotNull

  ColumnAlias = object
    ## A result column name read as `name`, `name?`, `name!`, each optionally
    ## followed by `: TYPE`, as in `AS "score: REAL"` or `AS "org_id?"`.
    name: string
    typeName: string          ## "" when the alias declares no type
    nullability: Nullability

func parseAlias(colName: string): ColumnAlias =
  # Only a name part that is an identifier makes an annotation, so an
  # unaliased expression such as `strftime('%H:%M', t)` keeps its name.
  result = ColumnAlias(name: colName, typeName: "", nullability: nuInferred)
  let colon = colName.find(':')
  var name = if colon >= 0: colName.substr(0, colon - 1).strip else: colName
  var nullability = nuInferred
  if name.endsWith('?'):
    nullability = nuNullable
    name.setLen(name.len - 1)
  elif name.endsWith('!'):
    nullability = nuNotNull
    name.setLen(name.len - 1)
  if isValidIdent(name) and (colon >= 0 or nullability != nuInferred):
    let typeName = if colon >= 0: colName.substr(colon + 1).strip else: ""
    result = ColumnAlias(name: name, typeName: typeName, nullability: nullability)

proc inferNullable(db: sqlite3.DbConn; stmt: sqlite3.Stmt; col: int): bool =
  let tableName = sqlite3_column_table_name(stmt, col.cint)
  let originName = sqlite3_column_origin_name(stmt, col.cint)
  if tableName == nil:
    result = not isKnownNotNull(fromCString(sqlite3_column_name(stmt, col.cint)))
  elif originName == nil:
    result = not isKnownNotNull(fromCString(sqlite3_column_name(stmt, col.cint)))
  else:
    var
      notNull: cint = 0
      primaryKey: cint = 0
      autoInc: cint = 0
    let rc = sqlite3_table_column_metadata(db, nil, tableName, originName,
        nil, nil, notNull, primaryKey, autoInc)
    if rc != SQLITE_OK:
      result = true
    else:
      result = notNull == 0 and primaryKey == 0

proc validateSql*(sql: string): SqlMeta =
  var dbPath = getEnv("DOKIME_DATABASE_PATH")
  if dbPath.len == 0:
    # The compiler memoizes a plugin run by its input; naming the file read
    # makes a changed cache entry or database rerun the validation.
    dependsOn(cacheFilePath(sql))
    result = readCache(sql)
  else:
    dependsOn(dbPath)
    var db: sqlite3.DbConn = nil
    let rc = sqlite3_open_v2(toCString(dbPath), db, SQLITE_OPEN_READWRITE, nil)
    if rc != SQLITE_OK:
      let msg =
        if db != nil: fromCString(sqlite3_errmsg(db))
        else: "open failed"
      result = SqlMeta(error: "cannot open database: " & msg)
    else:
      var stmt: sqlite3.Stmt = nil
      var s = sql
      let prepRc = sqlite3_prepare_v2(db, toCString(s), sql.len.cint, stmt, nil)
      if prepRc != SQLITE_OK:
        let errMsg = fromCString(sqlite3_errmsg(db))
        discard sqlite3_close_v2(db)
        result = SqlMeta(error: errMsg)
      else:
        let params = sqlite3_bind_parameter_count(stmt).int
        let count = sqlite3_column_count(stmt)
        var columns: seq[ColumnMeta] = @[]
        var error = ""
        for i in 0..<count.int:
          let colName = fromCString(sqlite3_column_name(stmt, i.cint))
          let alias = parseAlias(colName)
          let displayName =
            if isValidIdent(alias.name): alias.name else: "col_" & $i
          var kind = ckNull
          if alias.typeName.len > 0:
            kind = toColumnKind(alias.typeName)
            if kind == ckNull and error.len == 0:
              error = "unknown type in column alias \"" & colName &
                "\" (use INTEGER, REAL, TEXT or BLOB)"
          else:
            let decltype = sqlite3_column_decltype(stmt, i.cint)
            let typeStr = if decltype != nil: fromCString(decltype) else: ""
            kind = toColumnKind(typeStr)
            if kind == ckNull:
              kind = inferExprKind(colName)
          let nullable =
            case alias.nullability
            of nuNullable: true
            of nuNotNull: false
            of nuInferred: inferNullable(db, stmt, i)
          columns.add ColumnMeta(name: displayName, kind: kind, nullable: nullable)
        discard sqlite3_finalize(stmt)
        discard sqlite3_close_v2(db)
        if error.len > 0:
          result = SqlMeta(error: error)
        else:
          writeCache(sql, columns, params)
          result = SqlMeta(columns: columns, params: params)

func sameColumns(a, b: seq[ColumnMeta]): bool =
  if a.len != b.len:
    return false
  for i in 0..<a.len:
    if a[i].name != b[i].name:
      return false
    if a[i].kind != b[i].kind:
      return false
    if a[i].nullable != b[i].nullable:
      return false
  result = true

proc validateDynamicSql*(parsed: ParsedSql): SqlMeta =
  var expectedColumns: seq[ColumnMeta] = @[]

  for mask in 0..<parsed.variantCount:
    let sql = parsed.renderVariant(mask)
    let entry = validateSql(sql)
    if entry.error.len > 0:
      return SqlMeta(error: entry.error & " in optional SQL variant " & $mask & ": " & sql)
    if entry.params != parsed.variantParamCount(mask):
      return SqlMeta(error: "parameter count mismatch in optional SQL variant")

    if mask == 0:
      expectedColumns = entry.columns
    elif not sameColumns(expectedColumns, entry.columns):
      return SqlMeta(error: "optional SQL variants must return the same columns")

  result = SqlMeta(columns: expectedColumns, params: parsed.params.len)
