## Shared implementation for dokime query template plugins.
##
## Parses a `query`/`queryMaybe`/`queryAll`/`exec` invocation, validates the SQL
## (either against the live database via `sqlvalidate` or against the cached
## column metadata), and emits the corresponding NIF tree that prepares,
## binds, steps and decodes the statement at runtime.

import std / opt

import plugins
import cacheio, dynamicquery, runtime, sqlvalidate
import ".." / sqlite3

type
  QueryMode* = enum
    qmOne = "query"
    qmOpt = "queryOpt"
    qmRows = "rows"
    qmExec = "exec"

  QueryInput = object
    dbExpr: NifCursor
    sql: string
    parsedSql: ParsedSql
    params: seq[NifCursor]
    error: string

# ---------------------------------------------------------------------------
# Column type emission
# ---------------------------------------------------------------------------

# int64 | string | float64 | (at seq byte)
proc addAtomType(t: var NifBuilder; col: ColumnMeta)
    {.ensuresNif: addedExpr(t).} =
  case col.kind
  of ckInteger:
    t.addIdent("int64")
  of ckText, ckNull:
    t.addIdent("string")
  of ckReal:
    t.addIdent("float64")
  of ckBlob:
    t.withTree(AtX, NoLineInfo):
      t.addIdent("seq")
      t.addIdent("byte")

# (at Opt TYPE) | TYPE
proc emitValueType(t: var NifBuilder; col: ColumnMeta)
    {.ensuresNif: addedAny(t).} =
  if col.nullable:
    t.withTree(AtX, NoLineInfo):
      t.bindSym("Opt")
      t.addAtomType(col)
  else:
    t.addAtomType(col)

# (tuple (kv NAME TYPE)*)
proc emitRowType(t: var NifBuilder; columns: seq[ColumnMeta])
    {.ensuresNif: addedStmt(t).} =
  t.withTree(TupleT, NoLineInfo):
    for col in columns:
      t.withTree(KvX, NoLineInfo):
        t.addIdent(col.name)
        t.emitValueType(col)

# ---------------------------------------------------------------------------
# Parameter and variant emission
# ---------------------------------------------------------------------------

# (let __dokime_param_I . . PARAM)*
proc emitParamLocals(t: var NifBuilder; input: QueryInput;
    params: seq[SymId]) =
  for i, paramCursor in input.params:
    t.withTree(LetS, NoLineInfo):
      t.addSymDef(params[i])
      t.addEmptyNode3()
      t.addSubtree(paramCursor)

# (var __dokime_stmt . . (call prepareStmt DB SQL))
# (call bindParam __dokime_stmt (i+1) PARAM)*
proc emitStaticPrepareAndBinds(t: var NifBuilder; input: QueryInput;
    stmt: SymId) =
  t.withTree(VarS, NoLineInfo):
    t.addSymDef(stmt)
    t.addEmptyNode3()
    t.withTree(CallX, NoLineInfo):
      t.bindSym("prepareStmt")
      t.addSubtree(input.dbExpr)
      t.addStrLit(input.sql)

  for i, paramCursor in input.params:
    t.withTree(CallX, NoLineInfo):
      t.bindSym("bindParam")
      t.addSymUse(stmt)
      t.addIntLit(i + 1)
      t.addSubtree(paramCursor)

# (var __dokime_variant . . int 0)
# (if (elif (call isSome __dokime_param_I)
#          (stmts (asgn __dokime_variant (bitor int __dokime_variant BIT))))*
proc emitVariantMask(t: var NifBuilder; input: QueryInput;
    params: seq[SymId]; variant: SymId) =
  t.withTree(VarS, NoLineInfo):
    t.addSymDef(variant)
    t.addEmptyNode3()
    t.addIntLit(0)

  for part in input.parsedSql.parts:
    if part.isOptional:
      let paramIndex = part.paramIndex
      t.withTree(IfS, NoLineInfo):
        t.withTree(ElifU, NoLineInfo):
          t.withTree(CallX, NoLineInfo):
            t.bindSym("isSome")
            t.addSymUse(params[paramIndex])
          t.withTree(StmtsS, NoLineInfo):
            # (asgn __dokime_variant (bitor int __dokime_variant BIT))
            t.withTree(AsgnS, NoLineInfo):
              t.addSymUse(variant)
              t.withTree(BitorX, NoLineInfo):
                t.addIdent("int")
                t.addSymUse(variant)
                t.addIntLit(1 shl part.clauseIndex)

# (call bindParam __dokime_stmt __dokime_bind
#   (call unsafeGet __dokime_param_I) | __dokime_param_I)
# (call inc __dokime_bind)
proc emitBindNext(t: var NifBuilder; stmt, bindIndex, param: SymId;
    optional: bool) =
  t.withTree(CallX, NoLineInfo):
    t.bindSym("bindParam")
    t.addSymUse(stmt)
    t.addSymUse(bindIndex)
    if optional:
      t.withTree(CallX, NoLineInfo):
        t.bindSym("unsafeGet")
        t.addSymUse(param)
    else:
      t.addSymUse(param)
  t.withTree(CallX, NoLineInfo):
    t.addIdent("inc")
    t.addSymUse(bindIndex)

# (let __dokime_param_I . . PARAM)*
# VARIANT_MASK
# (var __dokime_stmt . .
#   (call prepareStmt DB (at (bracket SQL_VARIANT*) __dokime_variant)))
# (var __dokime_bind . . 1)
# BIND_NEXT                                                  -- required parameter
# (if (elif (call isSome __dokime_param_I) (stmts BIND_NEXT))) -- optional parameter
proc emitDynamicPrepareAndBinds(t: var NifBuilder; input: QueryInput;
    stmt: SymId) =
  var params: seq[SymId] = @[]
  for _ in input.params:
    params.add genSym()
  t.emitParamLocals(input, params)

  let variant = genSym()
  t.emitVariantMask(input, params, variant)

  t.withTree(VarS, NoLineInfo):
    t.addSymDef(stmt)
    t.addEmptyNode3()
    t.withTree(CallX, NoLineInfo):
      t.bindSym("prepareStmt")
      t.addSubtree(input.dbExpr)
      t.withTree(AtX, NoLineInfo):
        t.withTree(BracketX, NoLineInfo):
          for mask in 0..<input.parsedSql.variantCount:
            t.addStrLit(input.parsedSql.renderVariant(mask))
        t.addSymUse(variant)

  let bindIndex = genSym()
  t.withTree(VarS, NoLineInfo):
    t.addSymDef(bindIndex)
    t.addEmptyNode3()
    t.addIntLit(1)

  for i, clauseIndex in input.parsedSql.params:
    if clauseIndex < 0:
      t.emitBindNext(stmt, bindIndex, params[i], false)
    else:
      t.withTree(IfS, NoLineInfo):
        t.withTree(ElifU, NoLineInfo):
          t.withTree(CallX, NoLineInfo):
            t.bindSym("isSome")
            t.addSymUse(params[i])
          t.withTree(StmtsS, NoLineInfo):
            t.emitBindNext(stmt, bindIndex, params[i], true)

# ---------------------------------------------------------------------------
# Query runtime expansion
# ---------------------------------------------------------------------------

# Walks the `(db, "SQL", params...)` argument list and produces a QueryInput.
# Sets `.error` on failure.
proc parseQueryInput(inp: NifCursor; mode: QueryMode): QueryInput =
  var dbExpr: NifCursor
  var sql = ""
  var params: seq[NifCursor] = @[]
  var argIndex = 0
  var child = inp
  while child.hasMore:
    case argIndex
    of 0: dbExpr = child
    of 1:
      if child.kind == StrLit:
        sql = child.stringValue
      else:
        var inner = firstChild(child)
        sql = inner.stringValue
    else:
      params.add(child)
    skip child
    inc argIndex

  if sql.len == 0:
    result = QueryInput(error: "dokime: expected " & $mode & "(db, \"SQL\", params...)")
  else:
    result = QueryInput(dbExpr: dbExpr, sql: sql, parsedSql: parseDynamicSql(sql), params: params)
    if result.parsedSql.error.len > 0:
      result.error = "dokime: " & result.parsedSql.error

# Runs the compile-time SQL validation appropriate for static or dynamic queries
# and returns the validated column/parameter metadata with `.error` set on failure.
proc validateQuery(query: QueryInput): SqlMeta =
  result =
    if query.parsedSql.hasDynamicParts:
      validateDynamicSql(query.parsedSql)
    else:
      validateSql(query.sql)
  if result.error.len > 0:
    result.error = "dokime: " & result.error
  elif result.params != query.params.len:
    result.error = "dokime: expected " & $result.params & " SQL parameter(s), got " &
        $query.params.len

# (block .
#   (stmts
#     PREPARE_AND_BINDS
#     (call (at stepOne ROW_TYPE) __dokime_stmt)))           -- qmOne
#     ...or (call (at stepOpt ROW_TYPE) __dokime_stmt)        -- qmOpt
#     ...or (call (at initRows ROW_TYPE) __dokime_stmt)       -- qmRows
#     ...or (call execStmt DB __dokime_stmt)                  -- qmExec
proc buildTree(query: QueryInput; columns: seq[ColumnMeta];
    mode: QueryMode; info: LineInfo): NifBuilder =
  let stmt = genSym()
  result = createTree()
  result.withTree(BlockS, info):
    result.addEmptyNode()
    result.withTree(StmtsS, info):
      if query.parsedSql.hasDynamicParts:
        result.emitDynamicPrepareAndBinds(query, stmt)
      else:
        result.emitStaticPrepareAndBinds(query, stmt)
      result.withTree(CallX, NoLineInfo):
        case mode
        of qmExec:
          result.bindSym("execStmt")
          result.addSubtree(query.dbExpr)
        of qmOne, qmOpt, qmRows:
          result.withTree(AtX, NoLineInfo):
            case mode
            of qmOne: result.bindSym("stepOne")
            of qmOpt: result.bindSym("stepOpt")
            else: result.bindSym("initRows")
            result.emitRowType(columns)
        result.addSymUse(stmt)

proc generate*(inp: NifCursor; mode: QueryMode): NifBuilder =
  let query = parseQueryInput(inp, mode)
  if query.error.len > 0:
    result = errorTree(query.error, inp.info)
  else:
    let meta = validateQuery(query)
    if meta.error.len > 0:
      result = errorTree(meta.error, inp.info)
    elif mode == qmExec and meta.columns.len > 0:
      result = errorTree("dokime: exec requires command SQL with no result columns", inp.info)
    elif mode != qmExec and meta.columns.len == 0:
      result = errorTree(
          "dokime: " & $mode & " requires row-returning SQL; use exec for command SQL", inp.info)
    else:
      result = buildTree(query, meta.columns, mode, inp.info)

proc transform(root: NifCursor): NifBuilder =
  let mode =
    case pluginName(root)
    of "query", "queryOne": qmOne
    of "queryOpt": qmOpt
    of "rows": qmRows
    of "exec": qmExec
    else:
      return errorTree("dokime: unsupported query plugin", root)
  result = generate(callArgs(root), mode)

let pluginInput = loadPluginInput()
saveTree transform(pluginInput)
