## Shared implementation for dokime query template plugins.
##
## Parses a `query`/`queryMaybe`/`queryAll`/`exec` invocation, validates the SQL
## (either against the live database via `sqlvalidate` or against the cached
## column metadata), and emits the corresponding NIF tree that prepares,
## binds, steps and decodes the statement at runtime.

import std / [opt, result]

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
    info: LineInfo            ## the call's, for every node not tied to an argument
    dbExpr: NifCursor
    sql: string
    parsedSql: ParsedSql
    params: seq[NifCursor]

# ---------------------------------------------------------------------------
# Column type emission
# ---------------------------------------------------------------------------

# int64 | string | float64 | (at seq byte)
proc addAtomType(t: var NifBuilder; col: ColumnMeta) {.ensuresNif: addedExpr(t).} =
  case col.kind
  of ckInteger:
    t.addIdent("int64")
  of ckText:
    t.addIdent("string")
  of ckReal:
    t.addIdent("float64")
  of ckBlob:
    t.withTree(AtX, NoLineInfo):
      t.addIdent("seq")
      t.addIdent("byte")

# (at Opt TYPE) | TYPE
proc emitValueType(t: var NifBuilder; col: ColumnMeta) {.ensuresNif: addedAny(t).} =
  if col.nullable:
    t.withTree(AtX, NoLineInfo):
      t.bindSym("Opt")
      t.addAtomType(col)
  else:
    t.addAtomType(col)

# (tuple (kv NAME TYPE)*)
proc emitRowType(t: var NifBuilder; columns: seq[ColumnMeta]) {.ensuresNif: addedStmt(t).} =
  t.withTree(TupleT, NoLineInfo):
    for col in columns:
      t.withTree(KvX, NoLineInfo):
        t.addIdent(col.name)
        t.emitValueType(col)

# ---------------------------------------------------------------------------
# Parameter and variant emission
# ---------------------------------------------------------------------------

# (let __dokime_param_I . . PARAM)*
proc emitParamLocals(t: var NifBuilder; input: QueryInput; params: seq[SymId]) =
  for i, paramCursor in input.params:
    t.withTree(LetS, input.info):
      t.addSymDef(params[i])
      t.addEmptyNode3()
      t.addSubtree(paramCursor)

# (var __dokime_stmt . . (call prepareStmt DB SQL))
# (call bindParam __dokime_stmt (i+1) PARAM)*
proc emitStaticPrepareAndBinds(t: var NifBuilder; input: QueryInput; stmt: SymId) =
  t.withTree(VarS, input.info):
    t.addSymDef(stmt)
    t.addEmptyNode3()
    t.withTree(CallX, input.info):
      t.bindSym("prepareStmt")
      t.addSubtree(input.dbExpr)
      t.addStrLit(input.sql)

  for i, paramCursor in input.params:
    t.withTree(CallX, paramCursor.info):
      t.bindSym("bindParam")
      t.addSymUse(stmt)
      t.addIntLit(i + 1)
      t.addSubtree(paramCursor)

# (var __dokime_variant . . int 0)
# (if (elif (call isSome __dokime_param_I)
#          (stmts (asgn __dokime_variant (bitor int __dokime_variant BIT))))*
proc emitVariantMask(t: var NifBuilder; input: QueryInput;
    params: seq[SymId]; variant: SymId) =
  t.withTree(VarS, input.info):
    t.addSymDef(variant)
    t.addEmptyNode3()
    t.addIntLit(0)

  for part in input.parsedSql.parts:
    if part.isOptional:
      let paramIndex = part.paramIndex
      t.withTree(IfS, input.info):
        t.withTree(ElifU, input.info):
          t.withTree(CallX, input.info):
            t.bindSym("isSome")
            t.addSymUse(params[paramIndex])
          t.withTree(StmtsS, input.info):
            # (asgn __dokime_variant (bitor int __dokime_variant BIT))
            t.withTree(AsgnS, input.info):
              t.addSymUse(variant)
              t.withTree(BitorX, input.info):
                t.addIdent("int")
                t.addSymUse(variant)
                t.addIntLit(1 shl part.clauseIndex)

# (call bindParam __dokime_stmt __dokime_bind
#   (call unsafeGet __dokime_param_I) | __dokime_param_I)
# (call inc __dokime_bind)
# `info` is the argument's, so a type mismatch points at it.
proc emitBindNext(t: var NifBuilder; stmt, bindIndex, param: SymId;
    optional: bool; info: LineInfo) =
  t.withTree(CallX, info):
    t.bindSym("bindParam")
    t.addSymUse(stmt)
    t.addSymUse(bindIndex)
    if optional:
      t.withTree(CallX, info):
        t.bindSym("unsafeGet")
        t.addSymUse(param)
    else:
      t.addSymUse(param)
  t.withTree(CallX, info):
    t.addIdent("inc")
    t.addSymUse(bindIndex)

# (let __dokime_param_I . . PARAM)*
# VARIANT_MASK
# (var __dokime_stmt . .
#   (call prepareStmt DB (at (bracket SQL_VARIANT*) __dokime_variant)))
# (var __dokime_bind . . 1)
# BIND_NEXT                                                  -- required parameter
# (if (elif (call isSome __dokime_param_I) (stmts BIND_NEXT))) -- optional parameter
proc emitDynamicPrepareAndBinds(t: var NifBuilder; input: QueryInput; stmt: SymId) =
  var params: seq[SymId] = @[]
  for _ in input.params:
    params.add genSym()
  t.emitParamLocals(input, params)

  let variant = genSym()
  t.emitVariantMask(input, params, variant)

  t.withTree(VarS, input.info):
    t.addSymDef(stmt)
    t.addEmptyNode3()
    t.withTree(CallX, input.info):
      t.bindSym("prepareStmt")
      t.addSubtree(input.dbExpr)
      t.withTree(AtX, input.info):
        t.withTree(BracketX, input.info):
          for mask in 0..<input.parsedSql.variantCount:
            t.addStrLit(input.parsedSql.renderVariant(mask))
        t.addSymUse(variant)

  let bindIndex = genSym()
  t.withTree(VarS, input.info):
    t.addSymDef(bindIndex)
    t.addEmptyNode3()
    t.addIntLit(1)

  for i, clauseIndex in input.parsedSql.params:
    if clauseIndex < 0:
      t.emitBindNext(stmt, bindIndex, params[i], false, input.params[i].info)
    else:
      t.withTree(IfS, input.info):
        t.withTree(ElifU, input.info):
          t.withTree(CallX, input.info):
            t.bindSym("isSome")
            t.addSymUse(params[i])
          t.withTree(StmtsS, input.info):
            t.emitBindNext(stmt, bindIndex, params[i], true, input.params[i].info)

# ---------------------------------------------------------------------------
# Query runtime expansion
# ---------------------------------------------------------------------------

# Walks the `(db, "SQL", params...)` argument list and produces a QueryInput.
proc parseQueryInput(inp: NifCursor; mode: QueryMode): Result[QueryInput, string] =
  var dbExpr = inp
  var sql = ""
  var literal = true
  var params: seq[NifCursor] = @[]
  var argIndex = 0
  var child = inp
  while child.hasMore:
    case argIndex
    of 0: dbExpr = child
    of 1:
      # A string literal, or one with a suffix: (suf "SQL" R).
      var text = child
      if child.exprKind == SufX:
        text = firstChild(child)
      if text.kind == StrLit:
        sql = text.stringValue
      else:
        literal = false
    else:
      params.add(child)
    skip child
    inc argIndex

  if not literal:
    result = err("dokime: the SQL must be a string literal")
  elif sql.len == 0:
    result = err("dokime: expected " & $mode & "(db, \"SQL\", params...)")
  else:
    case parseDynamicSql(sql)
    of Ok(parsed):
      result = ok(QueryInput(info: inp.info, dbExpr: dbExpr, sql: sql, parsedSql: parsed,
          params: params))
    of Err(e):
      result = err("dokime: " & e)

# Runs the compile-time SQL validation appropriate for static or dynamic queries
# and returns the validated column/parameter metadata.
proc validateQuery(query: QueryInput): Result[SqlMeta, string] =
  let checked =
    if query.parsedSql.hasDynamicParts:
      validateDynamicSql(query.parsedSql)
    else:
      validateSql(query.sql)
  case checked
  of Err(e):
    result = err("dokime: " & e)
  of Ok(meta):
    if meta.params != query.params.len:
      result = err("dokime: expected " & $meta.params & " SQL parameter(s), got " &
          $query.params.len)
    else:
      result = ok(meta)

# (block .
#   (stmts
#     PREPARE_AND_BINDS
#     (call (at stepOne ROW_TYPE) __dokime_stmt)))           -- qmOne
#     ...or (call (at stepOpt ROW_TYPE) __dokime_stmt)        -- qmOpt
#     ...or (call (at initRows ROW_TYPE) __dokime_stmt)       -- qmRows
#     ...or (call execStmt DB __dokime_stmt)                  -- qmExec
proc buildTree(query: QueryInput; columns: seq[ColumnMeta]; mode: QueryMode): NifBuilder =
  let stmt = genSym()
  result = createTree()
  result.withTree(BlockS, query.info):
    result.addEmptyNode()
    result.withTree(StmtsS, query.info):
      if query.parsedSql.hasDynamicParts:
        result.emitDynamicPrepareAndBinds(query, stmt)
      else:
        result.emitStaticPrepareAndBinds(query, stmt)
      result.withTree(CallX, query.info):
        case mode
        of qmExec:
          result.bindSym("execStmt")
          result.addSubtree(query.dbExpr)
        of qmOne, qmOpt, qmRows:
          result.withTree(AtX, query.info):
            case mode
            of qmOne: result.bindSym("stepOne")
            of qmOpt: result.bindSym("stepOpt")
            else: result.bindSym("initRows")
            result.emitRowType(columns)
        result.addSymUse(stmt)

proc generate*(inp: NifCursor; mode: QueryMode): NifBuilder =
  case parseQueryInput(inp, mode)
  of Err(e):
    result = errorTree(e, inp.info)
  of Ok(query):
    case validateQuery(query)
    of Err(e):
      result = errorTree(e, inp.info)
    of Ok(meta):
      if mode == qmExec and meta.columns.len > 0:
        result = errorTree("dokime: exec requires command SQL with no result columns", inp.info)
      elif mode != qmExec and meta.columns.len == 0:
        result = errorTree(
            "dokime: " & $mode & " requires row-returning SQL; use exec for command SQL", inp.info)
      else:
        result = buildTree(query, meta.columns, mode)

proc transform(root: NifCursor): NifBuilder =
  let mode =
    case pluginName(root)
    of "query": qmOne
    of "queryOpt": qmOpt
    of "rows": qmRows
    of "exec": qmExec
    else:
      return errorTree("dokime: unsupported query plugin", root)
  result = generate(callArgs(root), mode)

let pluginInput = loadPluginInput()
saveTree transform(pluginInput)
