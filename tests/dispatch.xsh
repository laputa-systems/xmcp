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
