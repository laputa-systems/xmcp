##! JSON Schema 2020-12 for tool arguments and results. Schemas that declare
##! draft-07 are converted first, since older servers still send them.
##!
##! Validation never fetches a reference. A keyword this module cannot honor is
##! an error from `check`, never a silent pass.

use regex

const dialect = "https://json-schema.org/draft/2020-12/schema"
const older = "http://json-schema.org/draft-07/schema"
const max_depth = 64
const max_subschemas = 4096

## A schema whose keywords and references are known to be supported.
export type Checked = {root: Map[Any], anchors: Map[Any], track: Bool}

type Outcome = {issues: List[Str] = [], props: List[Str] = [], items: Map[Bool] = {}}

const annotations = [
  "$schema",
  "$id",
  "$anchor",
  "$comment",
  "$defs",
  "definitions",
  "$vocabulary",
  "title",
  "description",
  "default",
  "deprecated",
  "readOnly",
  "writeOnly",
  "examples",
  "format",
  "contentEncoding",
  "contentMediaType",
  "contentSchema",
]
const values = ["type", "enum", "const"]
const numbers = ["multipleOf", "maximum", "exclusiveMaximum", "minimum", "exclusiveMinimum"]
const counts = [
  "maxLength",
  "minLength",
  "maxItems",
  "minItems",
  "maxProperties",
  "minProperties",
  "minContains",
  "maxContains",
]
const single = [
  "additionalProperties",
  "propertyNames",
  "unevaluatedProperties",
  "items",
  "contains",
  "unevaluatedItems",
  "not",
  "if",
  "then",
  "else",
  "contentSchema",
]
const many = ["allOf", "anyOf", "oneOf", "prefixItems"]
const keyed = ["properties", "patternProperties", "dependentSchemas", "$defs", "definitions"]
const unknown_before = [
  "$anchor",
  "$defs",
  "prefixItems",
  "dependentSchemas",
  "dependentRequired",
  "minContains",
  "maxContains",
  "unevaluatedItems",
  "unevaluatedProperties",
]
const types = ["null", "boolean", "object", "array", "number", "integer", "string"]

pure number(value: Any) -> Float? {
  match value {
    n is Int => n.float()
    n is Float => n
    else => null
  }
}

pure whole(value: Float) -> Bool {
  value.abs() >= 9007199254740992.0 or value.floor().float() == value
}

## JSON equality: numbers compare by value and objects ignore member order.
export pure same(left: Any, right: Any) -> Bool {
  let a = number(left)
  let b = number(right)
  if a != null and b != null {
    return left == right when left is Int and right is Int
    return a == b
  }

  if left is List[Any] and right is List[Any] {
    return false unless left.len() == right.len()
    for i in range(left.len()) {
      return false unless same(left[i], right[i])
    }

    return true
  }

  if left is Map[Any] and right is Map[Any] {
    return false unless left.len() == right.len()
    for key in left.keys() {
      return false unless key in right and same(left.get(key)?, right.get(key)?)
    }

    return true
  }

  left == right
}

pure typed(name: Any, value: Any) -> Bool {
  match name {
    "null" => value is Null
    "boolean" => value is Bool
    "object" => value is Map[Any]
    "array" => value is List[Any]
    "string" => value is Str
    "number" => number(value) != null
    "integer" => if let n = number(value) { whole(n) } else { false }
    else => false
  }
}

pure escaped(token: Str) -> Str {
  token.replace("~", with: "~0").replace("/", with: "~1")
}

pure pointer(root: Any, path: Str) -> Result[Any] {
  var here = root
  for raw in path.split("/")[1..] {
    let token = raw.replace("~1", with: "/").replace("~0", with: "~")
    here = match here {
      object is Map[Any] => object.get(token)?,
      list is List[Any] => list.get(token as Int)?,
      else => { return Err(error.failure("pointer leaves the schema")) },
    }
  }

  Ok(here)
}

pure resolve(context: Checked, reference: Str) -> Result[Any] {
  return Err(error.failure(f"reference {reference} is not local to this schema")) unless reference.starts_with("#")
  let fragment = reference[1..].percent_decode()?
  return Ok(context.root) when fragment == ""
  return pointer(context.root, fragment) when fragment.starts_with("/")
  return Err(error.failure(f"reference {reference} names no anchor")) unless fragment in context.anchors
  context.anchors.get(fragment)
}

pure children(schema: Map[Any]) -> Result[List[Any]] {
  var found: List[Any] = [schema.get(key)? for key in single if key in schema]
  for key in many {
    if key in schema {
      let listed = schema.get(key)?.require(List[Any])?
      return Err(error.failure(f"{key} must not be empty")) when listed.is_empty()
      found += listed
    }
  }

  for key in keyed {
    if key in schema { found += schema.get(key)?.require(Map[Any])?.values() }
  }

  Ok(found)
}

pure check_keyword(key: Str, value: Any) -> Result[Unit] {
  if key in numbers {
    let limit = number(value)
    return Err(error.failure(f"{key} must be a number")) when limit == null
    return Err(error.failure("multipleOf must be positive")) when key == "multipleOf" and limit <= 0.0
  } else if key in counts {
    let limit = number(value)
    return Err(error.failure(f"{key} must be a non-negative integer")) when limit == null
    return Err(error.failure(f"{key} must be a non-negative integer")) unless limit >= 0.0 and whole(limit)
  } else if key == "type" {
    let names: List[Any] = if let listed is List[Any] = value { listed } else { [value] }
    for name in names {
      return Err(error.failure("type names an unknown type")) unless name in types
    }
  } else if key == "enum" {
    let _ = value.require(List[Any])?
  } else if key == "required" {
    let _ = value.require(List[Str])?
  } else if key == "dependentRequired" {
    let _ = value.require(Map[List[Str]])?
  } else if key == "pattern" {
    let _ = regex.compile(value.require()?)?
  } else if key == "patternProperties" {
    for pattern in value.require(Map[Any])?.keys() { let _ = regex.compile(pattern)? }
  } else if key == "uniqueItems" {
    let _ = value.require(Bool)?
  } else if key == "$schema" {
    return Err(error.failure("only JSON Schema 2020-12 and draft-07 are supported")) unless value in [
      dialect,
      dialect + "#",
    ]
  } else if key == "$id" {
    let _ = value.require(Str)?
  } else if key not in annotations and key not in values and key not in single and key not in many and key not in keyed {
    return Err(error.failure(f"unsupported schema keyword {key}")) when key.starts_with("$") and key != "$ref"
    return Err(error.failure(f"unsupported schema keyword {key}")) when key in ["dependencies", "additionalItems"]
  }

  Ok(())
}

type Scan = {count: Int, anchors: Map[Any], track: Bool}

pure scan(schema: Any, depth: Int, start: Scan) -> Result[Scan] {
  return Ok(start) when schema is Bool
  return Err(error.failure("schema nests too deeply")) when depth > max_depth
  return Err(error.failure("schema has too many subschemas")) when start.count >= max_subschemas
  let object = schema.require(Map[Any])?
  var state = {...start, count: start.count + 1}
  for {key, value} in object { check_keyword(key, value) }
  return Err(error.failure("a nested $id starts another schema resource, which is not supported")) when depth > 0 and "$id" in object
  if "$anchor" in object {
    state = {...state, anchors: state.anchors.set(object.get("$anchor")?.require()?, object)}
  }

  if "unevaluatedProperties" in object or "unevaluatedItems" in object { state = {...state, track: true} }
  for child in children(object)? { state = scan(child, depth + 1, state)? }
  Ok(state)
}

pure context_of(schema: Map[Any]) -> Result[Checked] {
  let found = scan(schema, 0, Scan(0, {}, false))?
  Ok(Checked(root: schema, anchors: found.anchors, track: found.track))
}

pure check_references(context: Checked, schema: Any) -> Result[Unit] {
  return Ok(()) when schema is Bool
  let object = schema.require(Map[Any])?
  if "$ref" in object { let _ = resolve(context, object.get("$ref")?.require()?)? }
  for child in children(object)? { check_references(context, child) }
  Ok(())
}

pure upgraded_all(listed: List[Any], depth: Int) -> Result[List[Any]] {
  var found: List[Any] = [upgraded(item, depth)? for item in listed]
  Ok(found)
}

pure upgraded_members(members: Map[Any], depth: Int) -> Result[Map[Any]] {
  var found: Map[Any] = {key: upgraded(members.get(key)?, depth)? for key in members.keys()}
  Ok(found)
}

pure upgraded(schema: Any, depth: Int) -> Result[Any] {
  return Ok(schema) when schema is Bool
  return Err(error.failure("schema nests too deeply")) when depth > max_depth
  let source = schema.require(Map[Any])?
  var found: Map[Any] = {}
  for key in source.keys() {
    continue when key in unknown_before or key in [r"$schema", "additionalItems"]
    continue when "$ref" in source and key not in ["$ref", "definitions"]
    let value = source.get(key)?
    if key == "$id" and value.require(Str)?.starts_with("#") {
      found["$anchor"] = value.require(Str)?[1..]
    } else if key == "items" and value is List[Any] {
      if ! value.is_empty() { found["prefixItems"] = upgraded_all(value, depth + 1)? }
      if "additionalItems" in source { found["items"] = upgraded(source.get("additionalItems")?, depth + 1)? }
    } else if key == "dependencies" {
      var schemas: Map[Any] = {}
      var names: Map[Any] = {}
      let dependencies = value.require(Map[Any])?
      for {key: name, value: needed} in dependencies {
        if needed is List[Any] { names[name] = needed } else { schemas[name] = upgraded(needed, depth + 1)? }
      }

      found["dependentSchemas"] = schemas
      found["dependentRequired"] = names
    } else if key in many {
      found[key] = upgraded_all(value.require()?, depth + 1)?
    } else if key in keyed {
      found[key] = upgraded_members(value.require()?, depth + 1)?
    } else if key in single {
      found[key] = upgraded(value, depth + 1)?
    } else {
      found[key] = value
    }
  }

  Ok(found)
}

## Reject a schema this validator cannot apply completely.
export pure check(declared: Map[Any]) -> Result[Checked, Error] {
  let old = (declared.get("$schema") ?? "") in [older, older + "#"]
  let schema = if old { upgraded(declared, 0)?.require(Map[Any])? } else { declared }
  let context = context_of(schema)?
  check_references(context, schema)
  Ok(context)
}

pure merge(into: Outcome, from: Outcome) -> Outcome {
  var items = into.items
  for key in from.items.keys() { items[key] = true }
  Outcome(issues: into.issues + from.issues, props: into.props + from.props, items:)
}

pure passed(outcome: Outcome) -> Bool {
  outcome.issues.is_empty()
}

pure issue(at: Str, message: Str) -> List[Str] {
  let place = if at == "" { "value" } else { at }
  [f"{place}: {message}"]
}

pure limits(schema: Map[Any], at: Str, size: Float, names: List[Str], unit: Str) -> List[Str] {
  let issues: List[Str] = collect {
    if names[0] in schema {
      let low = number(schema.get(names[0])?) ?? 0.0
      yield @issue(at, f"expected at least {low} {unit}") when size < low
    }

    if names[1] in schema {
      let high = number(schema.get(names[1])?) ?? 0.0
      yield @issue(at, f"expected at most {high} {unit}") when size > high
    }
  }

  issues
}

pure visit_number(schema: Map[Any], value: Float, at: Str) -> List[Str] {
  let issues: List[Str] = collect {
    for key in numbers {
      if key in schema {
        let limit = number(schema.get(key)?) ?? 0.0
        let ok = match key {
          "minimum" => value >= limit,
          "maximum" => value <= limit,
          "exclusiveMinimum" => value > limit,
          "exclusiveMaximum" => value < limit,
          else => {
            let ratio = value / limit
            let size = ratio.abs()
            if size >= 9007199254740992.0 {
              size <= 1.7976931348623157e308
            } else {
              (ratio - ratio.round()?.float()).abs() <= size * 0.00000000000000045
            }
          },
        }
        yield @issue(at, f"violates {key} {limit}") unless ok
      }
    }
  }

  issues
}

pure visit_object(context: Checked, schema: Map[Any], value: Map[Any], at: Str, depth: Int) -> Outcome {
  var out = Outcome(limits(schema, at, value.len().float(), ["minProperties", "maxProperties"], "properties"))
  if "required" in schema {
    for name in schema.get("required")?.require(List[Str])? {
      if name not in value { out = {...out, issues: out.issues + issue(at, f"missing required property {name}")} }
    }
  }

  if "dependentRequired" in schema {
    for {key, value: names} in schema.get("dependentRequired")?.require(Map[List[Str]])? {
      if key in value {
        for name in names {
          if name not in value {
            out = {...out, issues: out.issues + issue(at, f"property {key} requires {name}")}
          }
        }
      }
    }
  }

  let properties: Map[Any] = if "properties" in schema { schema.get("properties")?.require()? } else { {} }
  let patterns: Map[Any] = if "patternProperties" in schema {
    schema.get("patternProperties")?.require()?
  } else {
    {}
  }
  for {key: name, value: member} in value {
    let place = f"{at}/{escaped(name)}"
    var matched = false
    if name in properties {
      matched = true
      out = {...out, issues: out.issues + visit(context, properties.get(name)?, member, place, depth + 1).issues}
    }

    for {key: pattern, value: child} in patterns {
      if regex.compile(pattern)?.matches(name) {
        matched = true
        out = {...out, issues: out.issues + visit(context, child, member, place, depth + 1).issues}
      }
    }

    if ! matched and "additionalProperties" in schema {
      matched = true
      let child = schema.get("additionalProperties")?
      if child == false {
        out = {...out, issues: out.issues + issue(at, f"unexpected property {name}")}
      } else {
        out = {...out, issues: out.issues + visit(context, child, member, place, depth + 1).issues}
      }
    }

    if matched and context.track { out = {...out, props: [@out.props, name]} }
    if "propertyNames" in schema {
      out = {...out, issues: out.issues + visit(context, schema.get("propertyNames")?, name, place, depth + 1).issues}
    }
  }

  if "dependentSchemas" in schema {
    for {key, value: child} in schema.get("dependentSchemas")?.require(Map[Any])? {
      if key in value { out = merge(out, visit(context, child, value, at, depth + 1)) }
    }
  }

  out
}

pure visit_array(context: Checked, schema: Map[Any], value: List[Any], at: Str, depth: Int) -> Outcome {
  var issues = limits(schema, at, value.len().float(), ["minItems", "maxItems"], "items")
  var items: Map[Bool] = {}
  let prefix: List[Any] = if "prefixItems" in schema { schema.get("prefixItems")?.require()? } else { [] }
  for i in range(value.len()) {
    if i < prefix.len() {
      issues += visit(context, prefix[i], value[i], f"{at}/{i}", depth + 1).issues
      if context.track { items[f"{i}"] = true }
    } else if "items" in schema {
      issues += visit(context, schema.get("items")?, value[i], f"{at}/{i}", depth + 1).issues
      if context.track { items[f"{i}"] = true }
    }
  }

  if "contains" in schema {
    var found = 0
    for i in range(value.len()) {
      if passed(visit(context, schema.get("contains")?, value[i], at, depth + 1)) {
        found += 1
        if context.track { items[f"{i}"] = true }
      }
    }

    let low = number(schema.get("minContains") ?? 1) ?? 1.0
    if found.float() < low { issues += issue(at, f"expected at least {low} matching items") }
    if "maxContains" in schema {
      let high = number(schema.get("maxContains")?) ?? 0.0
      if found.float() > high { issues += issue(at, f"expected at most {high} matching items") }
    }
  }

  if (schema.get("uniqueItems") ?? false) == true {
    var duplicate = false
    for i in range(value.len()) {
      for j in range(i) {
        if ! duplicate and same(value[i], value[j]) { duplicate = true }
      }
    }

    if duplicate { issues += issue(at, "items must be unique") }
  }

  Outcome(issues:, items:)
}

pure visit_branches(context: Checked, schema: Map[Any], value: Any, at: Str, depth: Int) -> Outcome {
  var out = Outcome()
  if "$ref" in schema {
    let target = resolve(context, schema.get("$ref")?.require()?)?
    out = merge(out, visit(context, target, value, at, depth + 1))
  }

  if "allOf" in schema {
    for child in schema.get("allOf")?.require(List[Any])? {
      out = merge(out, visit(context, child, value, at, depth + 1))
    }
  }

  for key in ["anyOf", "oneOf"] {
    if key in schema {
      var found = 0
      for child in schema.get(key)?.require(List[Any])? {
        let branch = visit(context, child, value, at, depth + 1)
        if passed(branch) {
          found += 1
          out = merge(out, branch)
        }
      }

      if found == 0 { out = {...out, issues: out.issues + issue(at, f"matches no {key} branch")} }
      if key == "oneOf" and found > 1 {
        out = {...out, issues: out.issues + issue(at, f"matches {found} oneOf branches")}
      }
    }
  }

  if "not" in schema and passed(visit(context, schema.get("not")?, value, at, depth + 1)) {
    out = {...out, issues: out.issues + issue(at, "matches a forbidden schema")}
  }

  if "if" in schema {
    let test = visit(context, schema.get("if")?, value, at, depth + 1)
    if passed(test) { out = merge(out, test) }
    let next = if passed(test) { "then" } else { "else" }
    if next in schema { out = merge(out, visit(context, schema.get(next)?, value, at, depth + 1)) }
  }

  out
}

pure visit(context: Checked, schema: Any, value: Any, at: Str, depth: Int) -> Outcome {
  return Outcome() when schema == true
  return Outcome(issue(at, "no value is allowed")) when schema == false
  return Outcome(issue(at, "validation nests too deeply")) when depth > max_depth * 4
  let object = schema.require(Map[Any])?
  var out = visit_branches(context, object, value, at, depth)
  if "type" in object {
    let names: List[Any] = match object.get("type")? {
      listed is List[Any] => listed,
      name => [name],
    }
    if ! (names |> any { |name| typed(name, value) }) {
      let wanted = [name for name in names.require(List[Str])?].join(" or ")
      out = {...out, issues: out.issues + issue(at, f"expected {wanted}")}
    }
  }

  if "const" in object and ! same(object.get("const")?, value) {
    out = {...out, issues: out.issues + issue(at, "does not equal the required constant")}
  }

  if "enum" in object {
    let listed = object.get("enum")?.require(List[Any])?
    if ! (listed |> any { |item| same(item, value) }) {
      out = {...out, issues: out.issues + issue(at, "is not one of the allowed values")}
    }
  }

  match value {
    text is Str => {
      out = {
        ...out,
        issues: out.issues + limits(object, at, text.count_chars().float(), ["minLength", "maxLength"], "characters"),
      }
      if "pattern" in object and ! regex.compile(object.get("pattern")?.require()?)?.matches(text) {
        out = {...out, issues: out.issues + issue(at, "does not match the required pattern")}
      }
    }
    members is Map[Any] => {
      out = merge(out, visit_object(context, object, members, at, depth))
      if "unevaluatedProperties" in object {
        for name in members.keys() {
          if name not in out.props {
            let rest = visit(
              context,
              object.get("unevaluatedProperties")?,
              members.get(name)?,
              f"{at}/{escaped(name)}",
              depth + 1,
            )
            out = {...out, issues: out.issues + rest.issues, props: [@out.props, name]}
          }
        }
      }
    }
    listed is List[Any] => {
      out = merge(out, visit_array(context, object, listed, at, depth))
      if "unevaluatedItems" in object {
        for i in range(listed.len()) {
          if f"{i}" not in out.items {
            let rest = visit(context, object.get("unevaluatedItems")?, listed[i], f"{at}/{i}", depth + 1)
            out = {...out, issues: out.issues + rest.issues, items: out.items.set(f"{i}", true)}
          }
        }
      }
    }
    else => if let n = number(value) { out = {...out, issues: out.issues + visit_number(object, n, at)} }
  }

  out
}

## List every violation as `/path: reason`. An empty list means valid.
export pure violations(schema: Checked, value: Any) -> List[Str] {
  visit(schema, schema.root, value, "", 0).issues
}

## Add descriptions to the top-level properties of an object schema.
export pure describe(schema: Map[Any], notes: Map[Str]) -> Result[Map[Any], Error] {
  var properties = schema.get("properties")?.require(Map[Any])?
  for {key: name, value: note} in notes {
    let property = properties.get(name)?.require(Map[Any])?
    properties[name] = property.set("description", note)
  }

  Ok(schema.set("properties", properties))
}
