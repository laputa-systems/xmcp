##! Run the official JSON Schema validation suite from a local checkout.
##!
##! Usage: xsh dev/schema-suite.xsh -- SUITE/validation/tests (2020 | 7)

use fs
use json
use mcp.schema

type Example = {description: Str, data: Any, valid: Bool}

type Suite = {tests: List[Any]}

type Case = {description: Str, schema: Any, tests: List[Example]}

pure applies(compatibility: Str, draft: Int) -> Result[Bool] {
  return Ok(true) when compatibility == ""
  for part in compatibility.split(",") {
    let limit = rx"^[<=]*".replace(part, with: "") as Int
    let fits = if part.starts_with("<=") {
      draft <= limit
    } else if part.starts_with("=") {
      draft == limit
    } else {
      draft >= limit
    }
    return Ok(false) unless fits
  }

  Ok(true)
}

let draft = args[1] as Int
var passed = 0
var refused: List[Str] = []
var failed = 0

for entry in fs.children(fp"{args[0]}")? |> sort-by .name {
  continue unless entry.name.ends_with(".json")
  continue when entry.name.starts_with("format-")
  let cases = json.read(entry.path)?.require(Suite)?.tests
  for raw in cases {
    let case = raw.require(Case)?
    continue unless applies((raw.require(Map[Any])?.get("compatibility") ?? "").require()?, draft)
    continue unless case.schema is Map[Any]
    var root = case.schema.require(Map[Any])?
    if draft == 7 { root["$schema"] = "http://json-schema.org/draft-07/schema#" }
    let checked = schema.check(root) ?? {
      refused += [f"{entry.name}: {case.description}: {.message}"]
      continue
    }

    for example in case.tests {
      let found = schema.violations(checked, example.data)?
      if found.is_empty() == example.valid {
        passed += 1
      } else {
        failed += 1
        print f"FAIL {entry.name}: {case.description}: {example.description}: {found.join("; ")}"
      }
    }
  }
}

for line in refused { print f"refused {line}" }

print f"{passed} passed, {failed} failed, {refused.len()} schemas refused"
exit 1 when failed > 0
