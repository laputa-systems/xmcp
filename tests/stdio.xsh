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
