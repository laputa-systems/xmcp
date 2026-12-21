##! Schema behavior the official suite does not cover. Run dev/schema-suite.xsh for the rest.

use json
use mcp.schema

pure issues(declared: Str, value: Any) -> Result[List[Str]] {
  schema.violations(schema.check(json.decode(declared)?.require()?)?, value)
}

pure refuses(declared: Str) -> Result[Bool] {
  Ok(schema.check(json.decode(declared)?.require()?) is Err(_))
}

pure agrees(declared: Str, value: Any) -> Result[Bool] {
  let checked = schema.check(json.decode(declared)?.require()?)?
  let general = {...checked, plan: null}
  Ok(schema.violations(checked, value) == schema.violations(general, value))
}

test test_compiled_object_schemas_give_the_general_validators_answers {
  let plain = """{"type":"object","properties":{"name":{"type":"string","description":"who"},"n":{"type":["integer","null"]},"tag":{"enum":["a","b"]},"any":true,"loose":{}},"required":["name","n"],"additionalProperties":false}"""
  let nested = """{"type":"object","properties":{"s":{"type":"string"},"o":{"type":"object","properties":{"x":{"type":"integer"}},"required":["x"]},"r":{"$ref":"#/$defs/t"},"m":{"type":"string","minLength":2}},"required":["s","o"],"$defs":{"t":{"type":"number","maximum":3}}}"""
  let open = """{"properties":{"a":{"type":"number"}},"required":["a","b","c"]}"""
  let names: List[Any] = [f"p{i}" for i in range(30)]
  let many = json.encode({required: names, properties: {a: {type: "string"}}})?
  let older = """{"$schema":"http://json-schema.org/draft-07/schema#","type":"object","properties":{"a":{"type":"string"}},"required":["a"]}"""
  let values: List[Any] = [
    {},
    {name: "x", n: 1},
    {name: "x", n: null, tag: "a", any: [1], loose: {}},
    {name: 1, n: 1.5, tag: "z", other: 1},
    {name: "x", n: 1.0},
    {name: "x", n: "1", x: 1, y: 2},
    {s: "a", o: {x: 1}, r: 2, m: "ab"},
    {s: 1, o: {}, r: 4, m: "a"},
    {a: "x", b: 1},
    {a: 1, b: 2, c: 3},
    {a: 1},
    [1],
    "text",
    null,
    1,
  ]
  var plans = 0
  for declared in [plain, nested, open, many, older] {
    if schema.check(json.decode(declared)?.require()?)?.plan != null { plans += 1 }
    for value in values { assert agrees(declared, value)? }
  }

  assert plans == 5
  assert schema.check(json.decode("""{"type":"object","patternProperties":{"^a":{"type":"string"}}}""")?.require()?)?.plan == null
  assert schema.check(json.decode("""{"type":"object","additionalProperties":{"type":"string"}}""")?.require()?)?.plan == null
  assert schema.check(json.decode("""{"type":"array","properties":{}}""")?.require()?)?.plan == null
}

test test_a_compiled_schema_spends_the_same_work {
  let names = ["a", "b", "c"]
  let allowed: List[Any] = [i for i in range(40000)]
  let properties: Map[Any] = {name: {enum: allowed} for name in names}
  let checked = schema.check({type: "object", properties: properties})?
  assert checked.plan != null
  let value: Map[Any] = {a: 1, b: 2, c: 3}
  assert schema.violations(checked, value) is Err(_)
  assert schema.violations({...checked, plan: null}, value) is Err(_)
  assert schema.violations(checked, {a: 1})? == []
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
  assert issues(loops, 1) is Err(_)
  let doubles = """{"not":{"allOf":[{"properties":{"x":{"$ref":"#/not"}}},{"properties":{"x":{"$ref":"#/not"}}}]}}"""
  var nested: Map[Any] = {}
  for _ in range(40) { nested = {x: nested} }
  assert issues(doubles, nested) is Err(_)
  let wide = {[f"k{i}"]: i for i in range(5000)}
  let repeated = [{minProperties: 0} for _ in range(4000)]
  assert issues(json.encode({allOf: repeated})?, wide)? == []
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

test test_large_plain_values_are_accepted {
  let declared = """{"items":{"type":"object","required":["a","b","c"],"properties":{"a":{"type":"number"},"b":{"type":"number"},"c":{"type":"number"}}}}"""
  let row = {a: 1, b: 2, c: 3}
  let rows: List[Any] = [row for _ in range(10000)]
  assert issues(declared, rows)? == []
  let close: List[Any] = [9000000000000000000 + i for i in range(5000)]
  assert issues("""{"uniqueItems":true}""", close)? == []
}
