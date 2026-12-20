##! Schema behavior the official suite does not cover. Run dev/schema-suite.xsh for the rest.

use json
use mcp.schema

pure issues(declared: Str, value: Any) -> Result[List[Str]] {
  Ok(schema.violations(schema.check(json.decode(declared)?.require()?)?, value))
}

pure refuses(declared: Str) -> Result[Bool] {
  Ok(schema.check(json.decode(declared)?.require()?) is Err(_))
}

test test_issues_say_where_a_value_is_wrong {
  let declared = """{"type":"object","properties":{"n":{"type":"integer","minimum":1}},"required":["n"]}"""
  assert issues(declared, {n: 1})? == []
  let found = issues(declared, {n: 0})?
  assert found.len() == 1
  assert "n" in found[0]
  assert issues(declared, {})?.len() == 1
}

test test_unsupported_schemas_are_refused_not_ignored {
  assert refuses("""{"$ref":"https://example.com/other.json"}""")?
  assert refuses("""{"$dynamicRef":"#x"}""")?
  assert refuses("""{"$ref":"#/$defs/missing"}""")?
  assert refuses("""{"$schema":"http://json-schema.org/draft-04/schema#"}""")?
  assert refuses("""{"type":"text"}""")?
  assert refuses("""{"pattern":"("}""")?
}

test test_draft_07_schemas_are_converted {
  let declared = """{"$schema":"http://json-schema.org/draft-07/schema#","definitions":{"s":{"type":"string"}},"items":[{"$ref":"#/definitions/s","type":"integer"}],"additionalItems":false}"""
  assert issues(declared, ["a"])? == []
  assert issues(declared, [1])?.len() > 0
  assert issues(declared, ["a", "b"])?.len() > 0
}

test test_deep_schemas_are_refused {
  let nested = """{"not":""".repeat(80)? + "true" + "}".repeat(80)?
  assert refuses(nested)?
}

test test_hostile_schemas_end_in_a_refusal {
  let loops = """{"allOf":[{"$ref":"#"},{"$ref":"#"}]}"""
  assert issues(loops, 1)? == ["value: validation takes too much work"]
  let doubles = """{"not":{"allOf":[{"properties":{"x":{"$ref":"#/not"}}},{"properties":{"x":{"$ref":"#/not"}}}]}}"""
  var nested: Map[Any] = {}
  for _ in range(40) { nested = {x: nested} }
  assert issues(doubles, nested)? == ["value: validation takes too much work"]
}

test test_references_lead_only_to_checked_schemas {
  assert refuses("""{"x-a":{"required":5},"$ref":"#/x-a"}""")?
  assert refuses("""{"properties":{"a":{"type":"string"}},"$ref":"#/properties"}""")?
  assert issues("""{"properties":{"a":{"type":"string"},"b":{"$ref":"#/properties/a"}}}""", {b: 1})?.len() == 1
}

test test_unique_items_compare_by_value_in_bounded_time {
  let unique = """{"uniqueItems":true}"""
  assert issues(unique, range(20000).collect())? == []
  for repeated in ["[1,1.0]", """[{"a":1,"b":[2]},{"b":[2.0],"a":1}]""", "[0,-0.0]"] {
    assert issues(unique, json.decode(repeated)?)?.len() == 1
  }

  assert issues(
    unique,
    json.decode("""[1,"1",[1],["1"],{"1":1},true,null,"null",9007199254740992,9007199254740993]""")?,
  )? == []
}
