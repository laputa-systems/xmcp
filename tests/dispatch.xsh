##! What a server answers, without a transport.

use mcp
use mcp.dispatch
use mcp.link
use mcp.protocol
use random

proc nothing(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text(call.name))
}

pure numbered(names: List[Str]) -> mcp.Server {
  mcp.server("t", "1", tools: [mcp.tool(name, "", nothing) for name in names], page_size: 2)
}

proc ask(registry: dispatch.Registry, method: Str, params: Map[Any]) -> Result[Map[Any]] {
  let request = protocol.Frame(kind: protocol.Asked, id: 1, method:, params:)
  dispatch.answer(registry, request, link.Detached)
}

test test_lists_are_paged_and_refuse_other_cursors {
  let registry = dispatch.prepare(numbered(["a", "b", "c", "d", "e"]), random.secure_bytes(32)?)?
  var params: Map[Any] = {}
  var sizes = []
  var names = []
  loop {
    let page = protocol.object(ask(registry, "tools/list", params)?, "result")
    let tools = page.get("tools")?.require(List[Map[Any]])?
    sizes += [tools.len()]
    for tool in tools { names += [tool.get("name")?.require(Str)?] }
    let next = protocol.field(page, "nextCursor")
    break when next is Null
    params = {cursor: next}
  }

  assert sizes == [2, 2, 1] and names == ["a", "b", "c", "d", "e"]
  let refused = protocol.object(ask(registry, "tools/list", {cursor: "2"})?, "error")
  assert refused.get("code")? == protocol.invalid_params
}

test test_a_call_reaches_the_tool_it_names {
  let registry = dispatch.prepare(numbered(["a", "b", "c"]), random.secure_bytes(32)?)?
  for name in ["a", "b", "c"] {
    let reply = protocol.object(ask(registry, "tools/call", {name})?, "result")
    let content = reply.get("content")?.require(List[Map[Any]])?
    assert content[0].get("text")? == name
  }

  let refused = protocol.object(ask(registry, "tools/call", {name: "d"})?, "error")
  assert refused.get("code")? == protocol.invalid_params
}

type Caller = {principal: Map[Any]?, names: List[Str]}

test test_a_scoped_tool_exists_only_for_who_holds_the_scope {
  let tools = [mcp.tool("read", "", nothing), mcp.tool("write", "", nothing, scope: "w"), mcp.tool("seen", "", nothing)]
  let registry = dispatch.prepare(mcp.server("t", "1", tools:), random.secure_bytes(32)?)?
  let holder: Map[Any] = {subject: "ada", scopes: ["r", "w"]}
  let other: Map[Any] = {subject: "eve", scopes: ["r"]}
  let unnamed: Map[Any] = {subject: "eve"}
  let callers: List[Caller] = [
    {principal: holder, names: ["read", "write", "seen"]},
    {principal: other, names: ["read", "seen"]},
    {principal: unnamed, names: ["read", "seen"]},
    {principal: null, names: ["read", "seen"]},
  ]
  for {principal, names} in callers {
    let listing = protocol.Frame(kind: protocol.Asked, id: 1, method: "tools/list", params: {})
    let page = protocol.object(dispatch.answer(registry, listing, link.Detached, principal:)?, "result")
    let listed = [tool.get("name")?.require(Str)? for tool in page.get("tools")?.require(List[Map[Any]])?]
    assert listed == names
    let calling = protocol.Frame(kind: protocol.Asked, id: 1, method: "tools/call", params: {name: "write"})
    assert "result" in dispatch.answer(registry, calling, link.Detached, principal:)? == "write" in names
  }
}

test test_a_name_is_registered_once {
  assert dispatch.prepare(numbered(["a", "a"]), random.secure_bytes(32)?) is Err(_)
}

test test_only_offered_methods_are_found {
  let registry = dispatch.prepare(numbered([]), random.secure_bytes(32)?)?
  for method in ["prompts/list", "resources/read", "tasks/get", "initialize"] {
    let refused = protocol.object(ask(registry, method, {name: "x"})?, "error")
    assert refused.get("code")? == protocol.method_not_found
  }
}

proc remember(call: mcp.Call) -> Result[Map[Any], Error] {
  if let state = call.state { return Ok(mcp.text(state)) }
  Ok(mcp.ask({}, state: "kept"))
}

test test_sealed_state_continues_only_the_same_request_by_the_same_caller {
  let server = mcp.server("t", "1", tools: [mcp.tool("remember", "", remember), mcp.tool("other", "", remember)])
  let registry = dispatch.prepare(server, random.secure_bytes(32)?)?
  let first: Map[Any] = {name: "remember", arguments: {file: "a"}}
  let ada: Map[Any] = {subject: "ada", scopes: ["read"]}
  let request = protocol.Frame(kind: protocol.Asked, id: 1, method: "tools/call", params: first)
  let asked = protocol.object(dispatch.answer(registry, request, link.Detached, principal: ada)?, "result")
  let next = first.set("requestState", asked.get("requestState")?).set("inputResponses", {})
  let stepped_up: Map[Any] = {subject: "ada", scopes: ["read", "write"]}
  let eve: Map[Any] = {subject: "eve", scopes: ["read"]}
  for {params, caller, accepted} in [
    {params: next, caller: ada, accepted: true},
    {params: next, caller: stepped_up, accepted: true},
    {params: next, caller: eve, accepted: false},
    {params: next.set("arguments", {file: "b"}), caller: ada, accepted: false},
    {params: next.set("name", "other"), caller: ada, accepted: false},
  ] {
    let reply = dispatch.answer(registry, {...request, params: params}, link.Detached, principal: caller)?
    assert "result" in reply == accepted
  }
}

proc echo(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok({
    content: [],
    isError: false,
    structuredContent: {name: call.name, args: call.args, input: call.input, meta: call.meta},
    _meta: {kept: true},
  })
}

proc broken(call: mcp.Call) -> Result[Map[Any], Error] {
  Err(error.failure(f"{call.name} failed"))
}

proc rejects(call: mcp.Call) -> Result[Map[Any], Error] {
  Err(mcp.Refusal.Invalid(f"{call.name} was refused"))
}

proc fails_typed(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.failed(f"{call.name} failed"))
}

proc empty_typed(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok({content: [{type: "text", text: call.name}], isError: false})
}

proc colored(call: mcp.Call) -> Result[Map[Any], Error] {
  let color = call.args.get("color") ?? "red"
  Ok({content: [], isError: false, structuredContent: {color: color}})
}

proc plain(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text(call.name))
}

proc needs_form(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.ask({form: mcp.elicit(call.name, {type: "object", properties: {}})}))
}

pure outputs() -> mcp.Server {
  let hues: Map[Any] = {
    type: "object",
    properties: {color: {type: "string", enum: ["red", "green"]}},
    required: ["color"],
  }
  let shape: Map[Any] = {type: "object", properties: {answer: {type: "integer"}}, required: ["answer"]}
  mcp.server(
    "t",
    "1",
    tools: [
      mcp.tool("echo", "", echo),
      mcp.tool("broken", "", broken),
      mcp.tool("refused", "", rejects),
      mcp.tool("plain", "", plain),
      mcp.tool("needs_form", "", needs_form),
      mcp.tool("typed", "", plain, output: shape),
      mcp.tool("fails_typed", "", fails_typed, output: shape),
      mcp.tool("asks_typed", "", needs_form, output: shape),
      mcp.tool("empty_typed", "", empty_typed, output: shape),
      mcp.tool("colored", "", colored, output: hues),
    ],
  )
}

test test_a_call_carries_its_members_to_the_handler_and_back {
  let registry = dispatch.prepare(outputs(), random.secure_bytes(32)?)?
  let sent: Map[Any] = {
    name: "echo",
    arguments: {a: 1},
    inputResponses: {r: {action: "accept"}},
    _meta: {"io.modelcontextprotocol/clientCapabilities": {}, trace: "t"},
  }
  let result = protocol.object(ask(registry, "tools/call", sent)?, "result")
  let seen = protocol.object(result, "structuredContent")
  assert seen.get("name")? == "echo"
  assert protocol.object(seen, "args").get("a")? == 1
  assert protocol.object(protocol.object(seen, "input"), "r").get("action")? == "accept"
  assert protocol.object(seen, "meta").get("trace")? == "t"
  assert result.get("resultType")? == "complete"
  let returned = protocol.object(result, "_meta")
  assert returned.get("kept")? == true
  assert protocol.server_key in returned
  let bare = protocol.object(ask(registry, "tools/call", {name: "echo", arguments: null})?, "result")
  assert protocol.object(protocol.object(bare, "structuredContent"), "args").is_empty()
}

test test_a_call_is_refused_for_what_it_names_or_carries {
  let registry = dispatch.prepare(outputs(), random.secure_bytes(32)?)?
  let cases: List[Map[Any]] = [{}, {name: 3}, {name: "echo", arguments: []}, {name: "echo", arguments: "x"}]
  for params in cases {
    let reply = protocol.object(ask(registry, "tools/call", params)?, "error")
    assert reply.get("code")? == protocol.invalid_params
  }
}

test test_a_failing_handler_is_told_to_the_model_or_the_client {
  let registry = dispatch.prepare(outputs(), random.secure_bytes(32)?)?
  let failed = protocol.object(ask(registry, "tools/call", {name: "broken"})?, "result")
  assert failed.get("isError")? == true
  assert failed.get("resultType")? == "complete"
  let refusal = protocol.object(ask(registry, "tools/call", {name: "refused"})?, "error")
  assert refusal.get("code")? == protocol.invalid_params
}

test test_an_output_schema_is_checked_only_for_tools_that_declare_one {
  let registry = dispatch.prepare(outputs(), random.secure_bytes(32)?)?
  let free = protocol.object(ask(registry, "tools/call", {name: "plain"})?, "result")
  assert free.get("isError")? == false
  let broke = protocol.object(ask(registry, "tools/call", {name: "typed"})?, "error")
  assert broke.get("code")? == protocol.internal_error
}

test test_a_request_for_input_needs_the_capability {
  let registry = dispatch.prepare(outputs(), random.secure_bytes(32)?)?
  let without = protocol.object(ask(registry, "tools/call", {name: "needs_form"})?, "error")
  assert without.get("code")? == protocol.missing_capability
  let declared: Map[Any] = {"io.modelcontextprotocol/clientCapabilities": {elicitation: {}}}
  let granted = protocol.object(ask(registry, "tools/call", {name: "needs_form", _meta: declared})?, "result")
  assert granted.get("resultType")? == "input_required"
}

test test_a_declared_output_schema_is_skipped_for_failures_and_requests_for_input {
  let registry = dispatch.prepare(outputs(), random.secure_bytes(32)?)?
  let failed = protocol.object(ask(registry, "tools/call", {name: "fails_typed"})?, "result")
  assert failed.get("isError")? == true
  let declared: Map[Any] = {"io.modelcontextprotocol/clientCapabilities": {elicitation: {}}}
  let asked = protocol.object(ask(registry, "tools/call", {name: "asks_typed", _meta: declared})?, "result")
  assert asked.get("resultType")? == "input_required"
}

test test_a_declared_output_schema_needs_structured_content {
  let registry = dispatch.prepare(outputs(), random.secure_bytes(32)?)?
  let broke = protocol.object(ask(registry, "tools/call", {name: "empty_typed"})?, "error")
  assert broke.get("code")? == protocol.internal_error
  let said = broke.get("message")?.require(Str)?
  assert "missing structuredContent" in said
}

test test_a_declared_output_schema_rejects_a_value_outside_its_enum {
  let registry = dispatch.prepare(outputs(), random.secure_bytes(32)?)?
  let fine = protocol.object(ask(registry, "tools/call", {name: "colored", arguments: {color: "green"}})?, "result")
  assert fine.get("isError")? == false
  let broke = protocol.object(ask(registry, "tools/call", {name: "colored", arguments: {color: "blue"}})?, "error")
  assert broke.get("code")? == protocol.internal_error
  let said = broke.get("message")?.require(Str)?
  assert "is not one of the allowed values" in said
}
