## Parser and variant helpers for dokime optional SQL clauses.
##

import std/result

func skipQuoted(sql: string; start: int): int =
  # Skips a string literal ('...') or a quoted identifier ("..." or `...`),
  # where a doubled quote stands for itself; a `?`, `[` or `]` inside is text.
  let quote = sql[start]
  result = start + 1
  while result < sql.len:
    if sql[result] == quote:
      if result + 1 < sql.len and sql[result + 1] == quote:
        inc result, 2
      else:
        inc result
        return
    else:
      inc result

const MaxOptionalParts* = 8

type
  SqlPart* = object
    text*: string
    isOptional*: bool
    clauseIndex*: int
    paramIndex*: int

  ParsedSql* = object
    parts*: seq[SqlPart]
    params*: seq[int]
    clauseCount*: int

func hasDynamicParts*(sql: ParsedSql): bool =
  result = sql.clauseCount > 0

func skipComment(sql: string; start: int): int =
  if start + 1 < sql.len and sql[start] == '-' and sql[start + 1] == '-':
    result = start + 2
    while result < sql.len and sql[result] != '\n':
      inc result
  else:
    result = start

# Adds `text` as a part, unless it is empty, and returns how many `?`
# parameters it holds.
proc addPart(parsed: var ParsedSql; text: string; isOptional: bool;
    clauseIndex: int): int =
  if text.len == 0:
    return 0

  let paramBase = parsed.params.len
  var paramCount = 0
  var paramIndex = 0
  var i = 0
  while i < text.len:
    case text[i]
    of '\'', '"', '`':
      i = text.skipQuoted(i)
    of '-':
      let after = text.skipComment(i)
      if after > i:
        i = after
      else:
        inc i
    of '?':
      paramIndex = paramBase + paramCount
      inc paramCount
      parsed.params.add(if isOptional: clauseIndex else: -1)
      inc i
    else:
      inc i

  parsed.parts.add SqlPart(
    text: text,
    isOptional: isOptional,
    clauseIndex: clauseIndex,
    paramIndex: paramIndex)
  result = paramCount

func findOptionalClose(sql: string; start: int): Result[int, string] =
  var pos = start + 1
  while pos < sql.len:
    case sql[pos]
    of '\'', '"', '`':
      pos = sql.skipQuoted(pos)
    of '-':
      let after = sql.skipComment(pos)
      if after > pos:
        pos = after
      else:
        inc pos
    of '[':
      return err("nested optional SQL blocks are not supported")
    of ']':
      return ok(pos)
    else:
      inc pos

  result = err("unterminated optional SQL block")

proc parseDynamicSql*(sql: string): Result[ParsedSql, string] =
  var parsed = default(ParsedSql)
  var
    i = 0
    textStart = 0

  while i < sql.len:
    case sql[i]
    of '\'', '"', '`':
      i = sql.skipQuoted(i)
    of '-':
      let after = sql.skipComment(i)
      if after > i:
        i = after
      else:
        inc i
    of '[':
      discard parsed.addPart(substr(sql, textStart, i - 1), false, -1)

      case sql.findOptionalClose(i)
      of Err(e):
        return err(e)
      of Ok(close):
        let clause = substr(sql, i + 1, close - 1)
        let found = parsed.addPart(clause, true, parsed.clauseCount)
        if clause.len > 0 and found != 1:
          return err("optional SQL blocks must contain exactly one ? parameter" &
            " outside string literals; found " & $found)
        inc parsed.clauseCount
        i = close + 1
        textStart = i
    of ']':
      return err("unmatched ] in SQL string")
    else:
      inc i

  discard parsed.addPart(substr(sql, textStart, sql.len - 1), false, -1)

  if parsed.clauseCount > MaxOptionalParts:
    result = err("optional SQL blocks are limited to " & $MaxOptionalParts & " per query")
  else:
    result = ok(parsed)

func variantCount*(sql: ParsedSql): int =
  result = 1 shl sql.clauseCount

func clauseActive*(mask: int; clauseIndex: int): bool =
  result = (mask and (1 shl clauseIndex)) != 0

func includesPart(mask: int; part: SqlPart): bool =
  result = not part.isOptional or mask.clauseActive(part.clauseIndex)

func renderVariant*(sql: ParsedSql; mask: int): string =
  result = ""
  for part in sql.parts:
    if mask.includesPart(part):
      result.add part.text

func variantParamCount*(sql: ParsedSql; mask: int): int =
  result = 0
  for clauseIndex in sql.params:
    if clauseIndex < 0 or mask.clauseActive(clauseIndex):
      inc result
