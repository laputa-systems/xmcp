##! The stdio server's handling of input no well-behaved client sends.

use bytes
use fixtures.support
use json
use mcp.protocol

proc replies(xsh: Path, state: Path, input: Str) -> Result[List[Map[Any]]] {
  let command = support.everything(xsh, state)?
  let output = run.capture --text --timeout=20s @command < bytes.from_text(input)
  var found = [json.decode(line)?.require(Map[Any])? for line in output.stdout.lines()]
  found
}

pure asked(id: Any, method: Str, params: Map[Any]) -> Result[Str] {
  let empty: Map[Any] = {}
  json.encode({
    jsonrpc: "2.0",
    id,
    method,
    params: protocol.with_metadata(params, {name: "t", version: "1"}, empty),
  })
}

pure code(reply: Map[Any]) -> Result[Int] {
  protocol.object(reply, "error").get("code")?.require()
}

test test_requests_already_read_are_answered_at_end_of_input { |ctx|
  let empty: Map[Any] = {}
  let input = f"{asked(1, "server/discover", empty)?}\n{asked("1", "tools/list", empty)?}\n"
  let found = replies(ctx.xsh_bin, ctx.temp_root, input)?
  assert found.len() == 2
  var ids = [reply.get("id")? for reply in found]
  assert 1 in ids and "1" in ids
}

test test_bad_frames_get_errors_and_do_not_end_the_session { |ctx|
  let empty: Map[Any] = {}
  let unstated = """{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"""
  let input = f"not json\n{unstated}\n{asked(3, "no/such", empty)?}\n{asked(4, "tools/list", empty)?}\n"
  let found = replies(ctx.xsh_bin, ctx.temp_root, input)?
  assert found.len() == 4
  for reply in found {
    match protocol.field(reply, "id") {
      2 => assert code(reply)? == protocol.invalid_params
      3 => assert code(reply)? == protocol.method_not_found
      4 => assert "result" in reply
      else => assert code(reply)? == protocol.parse_error
    }
  }
}

test test_oversized_frame_ends_the_session_with_an_error { |ctx|
  let command = support.everything(ctx.xsh_bin, ctx.temp_root)?
  let output = run.capture --text --timeout=20s @command < bytes.from_text("x".repeat(5000000)? + "\n")
  assert ! output.status.ok
  assert output.stdout == ""
  assert "exceeds" in output.stderr
}
