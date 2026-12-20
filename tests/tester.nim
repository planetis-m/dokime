## Central test runner for dokime.
##
## Creates the validation database, compiles and runs each positive test with
## nimony, and verifies that each negative test fails to compile with the text
## its `## Expected: ` line states.
##
## Run from the project root:
##   nim c -r tests/tester.nim

import std/[assertions, os, osproc, strutils]

const ValidateDb = "tests/validate.db"
const ValidateCache = ".dokime"
const NimonyCache = "tests/.nimony-cache"
const ExpectedPrefix = "## Expected: "

const Positive = [
  "tffi.nim",
  "tquickstart.nim",
  "tphase5.nim",
  "texecute.nim",
  "ttransactions.nim",
  "tdynamicclauses.nim",
  "tquerycardinality.nim",
  "tnullable.nim",
  "tnullableparams.nim",
  "tenumparams.nim",
  "trows.nim",
  "tnormalize.nim",
  "texprtypes.nim",
  "tblob.nim",
  "talias.nim",
  "texecscript.nim"
]

const Negative = [
  "tbadquery.nim",
  "tbadtable.nim",
  "ttypemismatch.nim",
  "tbadparam.nim",
  "tbadparamextra.nim",
  "tbadexec.nim",
  "tbadcommand.nim",
  "tbademptysql.nim",
  "tbadnested.nim",
  "tbadunterminated.nim",
  "tbadunmatched.nim",
  "tbadnoparams.nim",
  "tbadmultipleparams.nim",
  "tbadtoomany.nim",
  "tbadoptionalvariant.nim",
  "tbadoptionalcolumns.nim",
  "tbadaliastype.nim",
  "tbadexprtype.nim",
  "tbadsqlconst.nim"
]

const OfflineOnly = [
  "tofflinecache.nim"
]

proc ensureValidateDb() =
  if not fileExists(ValidateDb):
    let cmd = "nimony -d:useLibc --nimcache:" & NimonyCache & " c -r tests/setupdb.nim"
    assert execShellCmd(cmd) == 0, "could not create validation database"

proc runPositive(name: string) =
  echo "  [positive] " & name
  let cmd = "DOKIME_DATABASE_PATH=" & ValidateDb & " nimony -d:useLibc --nimcache:" & NimonyCache &
    " --ff c -r tests/" & name
  assert execShellCmd(cmd) == 0, name & " should have compiled and run"

proc runPositiveOffline(name: string) =
  echo "  [offline] " & name
  let cmd = "DOKIME_DATABASE_PATH= nimony -d:useLibc --nimcache:" & NimonyCache &
    " --ff c -r tests/" & name
  assert execShellCmd(cmd) == 0, name & " should have compiled and run offline"

proc expectedError(name: string): string =
  result = ""
  for line in lines("tests/" & name):
    if line.startsWith(ExpectedPrefix):
      result = line.substr(ExpectedPrefix.len)
  assert result.len > 0, name & " has no " & ExpectedPrefix & "line"

proc runNegative(name: string) =
  echo "  [negative] " & name
  let expected = expectedError(name)
  let cmd = "DOKIME_DATABASE_PATH=" & ValidateDb & " nimony -d:useLibc --nimcache:" & NimonyCache &
    " --ff c tests/" & name
  let (output, exitCode) = execCmdEx(cmd)
  assert exitCode != 0, name & " should have failed to compile"
  assert expected in output, name & " should have failed with: " & expected & "\n" & output

proc removeGeneratedDirs() =
  if dirExists(ValidateCache):
    removeDir(ValidateCache)
  if dirExists(NimonyCache):
    removeDir(NimonyCache)

proc main() =
  echo "Setting up validation database..."
  ensureValidateDb()
  removeGeneratedDirs()

  echo "Running positive tests..."
  for name in Positive:
    runPositive(name)

  echo "Running offline positive tests..."
  for name in Positive:
    runPositiveOffline(name)
  for name in OfflineOnly:
    runPositiveOffline(name)

  echo "Running negative tests..."
  for name in Negative:
    runNegative(name)

  removeGeneratedDirs()
  echo "\nAll " & $(Positive.len * 2 + OfflineOnly.len + Negative.len) & " tests passed."

main()
