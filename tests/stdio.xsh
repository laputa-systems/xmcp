##! The stdio server's handling of input no well-behaved client sends.

use bytes
use fixtures.support
use json
use mcp.protocol

proc replies(xsh: Path, state: Path, input: Str, script = "everything") -> Result[List[Map[Any]]] {
  let command = support.command(xsh, script, [f"{state}"])?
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

test test_a_failing_handler_fails_only_its_own_call { |ctx|
  (ctx.temp_root / "broken").write("")
  let empty: Map[Any] = {}
  let input = f"""{asked(1, "subscriptions/listen", {notifications: empty})?}
{asked(2, "tools/call", {name: "bad_state"})?}
{asked(3, "tools/list", empty)?}
"""
  let found = replies(ctx.xsh_bin, ctx.temp_root, input, script: "stubborn")?
  assert found.len() == 3
  for reply in found {
    if reply.get("id")? == 3 { assert "result" in reply } else { assert code(reply)? == protocol.internal_error }
  }
}

test test_a_crashing_handler_ends_only_its_call { |ctx|
  let crash: Map[Any] = {name: "crash", arguments: {past: "the end"}}
  let input = [asked(n, "tools/call", crash)? for n in range(6)].join("\n") + f"\n{asked(6, "tools/call", {name: "crash"})?}\n"
  let found = replies(ctx.xsh_bin, ctx.temp_root, input, script: "stubborn")?
  assert found.len() == 7
  for reply in found {
    if reply.get("id")? == 6 { assert "result" in reply } else { assert code(reply)? == protocol.internal_error }
  }
}

test test_end_of_input_stops_running_calls_and_still_answers { |ctx|
  let input = f"{asked(1, "tools/call", {name: "linger"})?}\n"
  let found = replies(ctx.xsh_bin, ctx.temp_root, input, script: "stubborn")?
  assert found.len() == 1 and "result" in found[0]
}

test test_calls_beyond_the_waiting_limit_are_refused { |ctx|
  let calls = [asked(n, "tools/call", {name: "linger"})? for n in range(20)]
  let found = replies(ctx.xsh_bin, ctx.temp_root, calls.join("\n") + "\n", script: "stubborn")?
  let refused = [reply for reply in found if "error" in reply]
  assert found.len() == 20 and refused.len() == 4
}

test test_a_call_canceled_in_the_queue_never_runs { |ctx|
  let calls = [asked(n, "tools/call", {name: "linger"})? for n in range(12)]
  let cancel = json.encode(protocol.notification("notifications/cancelled", {requestId: 11}))?
  let found = replies(ctx.xsh_bin, ctx.temp_root, calls.join("\n") + f"\n{cancel}\n", script: "stubborn")?
  assert found.len() == 11
  assert (ctx.temp_root / "started").read_lines()?.len() == 11
}
