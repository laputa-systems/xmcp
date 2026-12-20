##! The client against servers that hold, exhaust or rob it.

use bytes
use fixtures.support
use mcp.client
use time

pure brief(revision: Str) -> client.Options {
  client.options("tests", "1", revision:, quiet: 500ms, longest: 1500ms, headers: {"X-Api-Key": "hunter2"})
}

proc gives_up(address: Str, revision: Str) -> Result[Bool] {
  let started = time.monotonic()?
  let outcome = client.connect(address, brief(revision))
  assert (time.monotonic()? - started) / 1000000 < 6000
  Ok(outcome is Err(client.Fault.TimedOut {..}))
}

test test_every_wait_over_http_ends { |ctx|
  let server = support.start(ctx.xsh_bin, "hostile", [f"{ctx.temp_root / "log"}", "http"])?
  for path in ["/drip", "/again", "/later"] { assert gives_up(server.address + path, "2025-11-25")? }
  assert gives_up(server.address + "/drip", "2026-07-28")?
}

test test_every_wait_over_stdio_ends { |ctx|
  for manner in ["chatter", "deaf"] {
    let command = support.command(ctx.xsh_bin, "hostile", [f"{ctx.temp_root / "log"}", manner])?
    var options = brief("2026-07-28")
    options = {...options, capabilities: {filler: "x".repeat(4000000)?}}
    let started = time.monotonic()?
    assert client.start(command, options) is Err(client.Fault.TimedOut {..})
    assert (time.monotonic()? - started) / 1000000 < 10000
  }
}

test test_closing_never_sends_credentials_elsewhere { |ctx|
  let log = ctx.temp_root / "log"
  let server = support.start(ctx.xsh_bin, "hostile", [f"{log}", "http"])?
  client.close(client.connect(server.address + "/mcp", brief("2025-11-25"))?)
  let seen = log.read_text()?
  assert "DELETE /mcp" in seen and "/stolen" not in seen
}

test test_a_forgotten_session_is_replaced_once { |ctx|
  let log = ctx.temp_root / "log"
  let server = support.start(ctx.xsh_bin, "hostile", [f"{log}", "http"])?
  let connection = client.connect(server.address + "/forgetful", brief("2025-11-25"))?
  assert client.request(connection, "tools/list") is Err(client.Fault.Status {..})
  assert log.read_text()?.split("\"method\":\"initialize\"").len() == 3
  client.close(connection)
}
