##! Offline MCP wire and real local fixture checks.

use bytes
use client
use wire

pure must_result(frame: Bytes, id: Int) -> Result[Map[Any]] {
  let parsed = client.response(frame, id)?
  if let result = parsed.result {
    return Ok(result)
  }

  Err(error.failure("expected a result"))
}

pure expect_error(frame: Bytes, id: Int, code: Int) -> Result[Unit] {
  let parsed = client.response(frame, id)?
  if let remote = parsed.error {
    assert remote.get("code")? == code
    return
  }

  Err(error.failure("expected an RPC error"))
}

test test_fixture_discovers_lists_and_calls_without_session { |ctx|
  let echo = wire.request(1, "tools/call", {name: "echo", arguments: {text: "duck 🦆\nline"}})?
  let notice = """{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":50}}"""
  let discover = wire.request(2, "server/discover", {})?
  let list = wire.request(3, "tools/list", {})?
  let input = bytes.from_text(f"{echo}\n{notice}\n{discover}\n{list}\n")
  let script = p"server.xsh".resolve()?
  let output = run.capture --bytes --timeout=5s ${ctx.xsh_bin} $script < $input
  assert output.status.ok
  assert output.stderr == b""
  let frames = output.stdout.split(b"\n")
  assert frames.len() == 4
  assert frames[3] == b""
  let echo_result = must_result(frames[0], 1)?
  assert echo_result.get("resultType")? == "complete"
  let content = echo_result.get("content")?.require(List[Map[Any]])?
  assert content[0].get("text")? == "duck 🦆\nline"
  let discover_result = must_result(frames[1], 2)?
  assert discover_result.get("supportedVersions")? == ["2026-07-28"]
  let list_result = must_result(frames[2], 3)?
  let tools = list_result.get("tools")?.require(List[Map[Any]])?
  assert tools[0].get("name")? == "echo"
}

test test_fixture_rejects_unsupported_version_and_invalid_args { |ctx|
  let old = """{"jsonrpc":"2.0","id":1,"method":"ping","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2025-11-25","io.modelcontextprotocol/clientCapabilities":{}}}}"""
  let bad = wire.request(2, "tools/call", {name: "echo", arguments: {text: false}})?
  let unknown = wire.request(3, "not/a/method", {})?
  let input = bytes.from_text(f"{old}\n{bad}\n{unknown}\n")
  let script = p"server.xsh".resolve()?
  let output = run.capture --bytes --timeout=5s ${ctx.xsh_bin} $script < $input
  assert output.status.ok
  assert output.stderr == b""
  let frames = output.stdout.split(b"\n")
  assert frames.len() == 4
  expect_error(frames[0], 1, -32022)
  expect_error(frames[1], 2, -32602)
  expect_error(frames[2], 3, -32601)
}

test test_fixture_bounds_incomplete_and_oversize_frames { |ctx|
  let script = p"server.xsh".resolve()?
  let incomplete = b"{"
  let short = run.capture --bytes --accept=[0, 1] --timeout=5s ${ctx.xsh_bin} $script < $incomplete
  assert ! short.status.ok
  assert short.stdout == b""
  assert short.stderr == b"xmcp: incomplete stdio frame\n"
  let oversized = bytes.zero(65537)?
  let large = run.capture --bytes --accept=[0, 1] --timeout=5s ${ctx.xsh_bin} $script < $oversized
  assert ! large.status.ok
  assert large.stdout == b""
  assert large.stderr == b"xmcp: stdio frame exceeds 65536 bytes\n"
}

pure expect_rejection(frame: Bytes, id: Int) {
  match client.response(frame, id) {
    Err(_) => {}
    Ok(_) => assert false, "malformed response accepted"
  }
}

test test_client_rejects_mismatched_ids_and_nonresponses {
  let frame = b"{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"resultType\":\"complete\"}}"
  let accepted = client.response(frame, 7)?
  assert accepted.error == null
  expect_rejection(frame, 8)
  expect_rejection(b"{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{}}", 7)
  expect_rejection(b"{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ping\"}", 7)
}

test test_application_registers_and_serves_two_typed_tools { |ctx|
  let list = wire.request(1, "tools/list", {})?
  let count = wire.request(2, "tools/call", {name: "text_bytes", arguments: {text: "a🦆"}})?
  let invalid = wire.request(3, "tools/call", {name: "is_even", arguments: {value: "42"}})?
  let missing = wire.request(4, "tools/call", {name: "echo", arguments: {text: "not registered"}})?
  let parity = wire.request(5, "tools/call", {name: "is_even", arguments: {value: 42}})?
  let input = bytes.from_text(f"{list}\n{count}\n{invalid}\n{missing}\n{parity}\n")
  let app = p"example-tools.xsh".resolve()?
  let output = run.capture --bytes --timeout=5s ${ctx.xsh_bin} $app < $input
  assert output.status.ok
  assert output.stderr == b""
  let frames = output.stdout.split(b"\n")
  assert frames.len() == 6 and frames[5] == b""

  let listed = must_result(frames[0], 1)?
  let tools = listed.get("tools")?.require(List[Map[Any]])?
  assert tools.len() == 2
  let count_input = tools[0].get("inputSchema")?.require(Map[Any])?
  let count_output = tools[0].get("outputSchema")?.require(Map[Any])?
  let parity_input = tools[1].get("inputSchema")?.require(Map[Any])?
  let parity_output = tools[1].get("outputSchema")?.require(Map[Any])?
  assert tools[0].get("name")? == "text_bytes"
  assert tools[1].get("name")? == "is_even"
  assert count_input.get("required")? == ["text"]
  assert count_output.get("properties")? == {bytes: {type: "integer"}}
  assert parity_input.get("properties")? == {value: {type: "integer"}}
  assert parity_output.get("required")? == ["even"]

  let counted = must_result(frames[1], 2)?
  let count_content = counted.get("content")?.require(List[Map[Any]])?
  let count_data = counted.get("structuredContent")?.require(Map[Any])?
  assert count_content[0].get("text")? == "5 bytes"
  assert count_data.get("bytes")? == 5
  assert counted.get("isError")? == false
  expect_error(frames[2], 3, -32602)
  expect_error(frames[3], 4, -32602)
  let checked = must_result(frames[4], 5)?
  let parity_content = checked.get("content")?.require(List[Map[Any]])?
  let parity_data = checked.get("structuredContent")?.require(Map[Any])?
  assert parity_content[0].get("text")? == "even"
  assert parity_data.get("even")? == true
  assert checked.get("isError")? == false
}

pure registry_invoke(arguments: Map[Any]) -> Result[wire.ToolResult] {
  let _ = arguments
  Ok({text: "ok", structured: null, failed: false})
}

pure check_registry_error(tools: List[wire.Tool], expected: Str) {
  match wire.check_tools(tools) {
    Ok(_) => assert false, "expected invalid tool registration"
    Err(failure) => assert failure.message == expected
  }
}

test test_registry_rejects_duplicate_and_nonobject_tools {
  let object_schema: Map[Any] = {type: "object"}
  let string_schema: Map[Any] = {type: "string"}
  let valid = wire.Tool(
    name: "valid",
    description: "Local fixture.",
    input_schema: object_schema,
    invoke: registry_invoke,
  )
  let invalid_schema = wire.Tool(
    name: "invalid",
    description: "Local fixture.",
    input_schema: string_schema,
    invoke: registry_invoke,
  )
  wire.check_tools([valid])
  check_registry_error([valid, valid], "xmcp: empty or duplicate tool name")
  check_registry_error([invalid_schema], "xmcp: tool input schema must describe an object")
}
