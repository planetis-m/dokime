## SQL validation against a live SQLite database.
##
## Prepares a SQL statement with the development database pointed to by
## `DOKIME_DATABASE_PATH`, reads back column metadata (name, declared type and
## nullability) and mirrors the result to the offline cache so subsequent
## builds can validate without a database connection.

import std / [envvars, opt, strutils]

import plugins
import cacheio, dynamicquery
import ".." / sqlite3

func isLiteralKind(s: string): Opt[ColumnKind] =
  result = none[ColumnKind]()
  let t = s.strip
  if t.len == 0:
    discard
  elif t.startsWith("'") and t.endsWith("'"):
    result = some(ckText)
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
          return none[ColumnKind]()
        dotSeen = true
        inc i
      else:
        return none[ColumnKind]()
    if hasDigit:
      result = some(ckInteger)

func toColumnKind(typeName: string): Opt[ColumnKind] =
  # A declared type keeps the case it was written in.
  case typeName.toUpperAscii
  of "INTEGER", "INT": result = some(ckInteger)
  of "TEXT", "STRING": result = some(ckText)
  of "REAL", "FLOAT", "DOUBLE": result = some(ckReal)
  of "BLOB": result = some(ckBlob)
  else: result = none[ColumnKind]()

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
  if tableName == nil or originName == nil:
    # An expression: only a literal is certain to be non-null.
    result = isLiteralKind(fromCString(sqlite3_column_name(stmt, col.cint))).isNone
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
          let decltype = sqlite3_column_decltype(stmt, i.cint)
          let kind =
            if alias.typeName.len > 0: toColumnKind(alias.typeName)
            elif decltype != nil: toColumnKind(fromCString(decltype))
            else: isLiteralKind(colName)
          case kind
          of Some(k):
            let nullable =
              case alias.nullability
              of nuNullable: true
              of nuNotNull: false
              of nuInferred: inferNullable(db, stmt, i)
            columns.add ColumnMeta(name: displayName, kind: k, nullable: nullable)
          of None:
            if error.len == 0:
              error =
                if alias.typeName.len > 0:
                  "unknown type in column alias \"" & colName &
                    "\" (use INTEGER, REAL, TEXT or BLOB)"
                else:
                  "column \"" & alias.name & "\" has no declared type; give it one" &
                    " in the alias, as \"" & alias.name & ": INTEGER\" (or REAL, TEXT, BLOB)"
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
