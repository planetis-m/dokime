## Offline cache I/O for dokime query plugins: one JSON file per SQL text.

import std/[dirs, hashes, json, jsonfmt, os, strutils, syncio]

const DefaultCacheRoot* = ".dokime"

type
  ColumnKind* = enum
    ckInteger, ckText, ckReal, ckBlob

  ColumnMeta* = object
    name*: string
    kind*: ColumnKind
    nullable*: bool

  SqlMeta* = object
    columns*: seq[ColumnMeta]
    params*: int
    error*: string

  CacheEntry = object
    sql: string
    params: int
    columns: seq[ColumnMeta]

proc cacheQueriesDir(): string =
  result = DefaultCacheRoot / "queries"

func isValidIdent*(name: string): bool =
  if name.len == 0 or name[0] notin IdentStartChars:
    return false
  for ch in name:
    if ch notin IdentChars:
      return false
  result = true

proc cacheFileName(sql: string): string =
  result = $hash(sql) & ".json"

proc cacheFilePath*(sql: string): string =
  result = cacheQueriesDir() / cacheFileName(sql)

proc writeCache*(sql: string; columns: seq[ColumnMeta]; params: int) =
  try:
    let dir = cacheQueriesDir()
    dirs.createDir(dirs.path(dir))
    writeFile(cacheFilePath(sql), $(%CacheEntry(sql: sql, params: params, columns: columns)))
  except:
    discard

proc readCache*(sql: string): SqlMeta =
  let path = cacheFilePath(sql)
  if not fileExists(path):
    result = SqlMeta(
      error: "offline cache entry not found for this SQL; build once with DOKIME_DATABASE_PATH set")
  else:
    try:
      var tree = parseJson(readFile(path), path)
      if tree.hasError:
        result = SqlMeta(error: "cannot read offline cache entry: " & tree.errorMsg)
      else:
        let entry = fromJson(tree, CacheEntry)
        if entry.sql != sql:
          result = SqlMeta(error: "cache SQL does not match query text")
        else:
          result = SqlMeta(columns: entry.columns, params: entry.params)
    except ErrorCode as e:
      result = SqlMeta(error: "cannot read offline cache entry: " & $e)
