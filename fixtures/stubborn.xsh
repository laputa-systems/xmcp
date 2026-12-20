##! A server whose handlers fail or linger.
##!
##! Usage: xsh fixtures/stubborn.xsh -- STATE_DIRECTORY [PORT]

use fixtures.support
use mcp
use mcp.http
use mcp.stdio
use net
use time

let state_dir = fp"{args[0]}"

proc linger(call: mcp.Call) -> Result[Map[Any], Error] {
  support.note(state_dir / "started", "x")
  while ! mcp.canceled(call) { time.sleep(20ms) }
  support.note(state_dir / "stopped", "x")
  Ok(mcp.text("stopped"))
}

proc bad_state(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok({resultType: "input_required", requestState: 7})
}

proc crash(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text(["only"][call.args.len()]))
}

proc remember(call: mcp.Call) -> Result[Map[Any], Error] {
  if let state = call.state { return Ok(mcp.text(state)) }
  let form = mcp.elicit("Continue?", {type: "object", properties: {ok: {type: "boolean"}}})
  Ok(mcp.ask({ok: form}, state: "kept"))
}

proc watch(since: Str) -> Result[mcp.Changes, Error] {
  return Err(error.failure("the watcher is broken")) when (state_dir / "broken").exists()
  Ok(mcp.Changes("1"))
}

pure build() -> mcp.Server {
  mcp.server(
    "stubborn",
    "1",
    tools: [
      mcp.tool("linger", "Runs until it is canceled", linger),
      mcp.tool("bad_state", "Returns state of the wrong type", bad_state),
      mcp.tool("crash", "Reads past the end of a list when it has arguments", crash),
      mcp.tool("remember", "Asks, and returns its state", remember),
    ],
    watch:,
  )
}

if args.len() > 1 {
  let listener = net.listen("127.0.0.1", args[1] as Int)?
  eprint --flush f"http://127.0.0.1:{listener.port}/mcp"
  http.serve(build(), listener, jobs: 4)
} else {
  stdio.serve(build(), jobs: 4, waiting: 16)
}
