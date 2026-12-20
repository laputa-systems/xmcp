##! Sessions of the 2025-11-25 revision over HTTP belong to whoever opened them.

use bytes
use fixtures.support
use json
use net
use time

const opening = """{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"""
const calling = """{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"whoami","arguments":{}}}"""

type Answer = {status: Int, session: Str, body: Str}

proc ask(address: Str, method: Str, token: Str, session: Str, body: Str) -> Result[Answer] {
  let headers = [
    {name: "Authorization", value: f"Bearer {token}"},
    {name: "Content-Type", value: "application/json"},
    {name: "Accept", value: "application/json, text/event-stream"},
    {name: "MCP-Protocol-Version", value: "2025-11-25"},
    {name: "Mcp-Session-Id", value: session},
  ] |> where .value != ""
  let response = net.request({method, url: address, headers, body: bytes.from_text(body), timeout: 10s})?
  let opened = [header.value for header in response.headers if header.name.lower() == "mcp-session-id"]
  Answer(status: response.status, session: opened.join(""), body: response.body as Str)
}

test test_a_session_answers_only_its_owner { |ctx|
  let tokens = ctx.temp_root / "tokens"
  tokens.mkdir()
  let server = support.start(ctx.xsh_bin, "protected", [f"{tokens}", "http://127.0.0.1:1"])?
  let ada = "a".repeat(32)?
  let eve = "e".repeat(32)?
  for holder in [{token: ada, subject: "ada"}, {token: eve, subject: "eve"}] {
    let held = {subject: holder.subject, resource: server.address, scope: "read write"}
    fp"{tokens}/{holder.token}".write(json.encode(held)?)
  }

  let opened = ask(server.address, "POST", ada, "", opening)?
  assert opened.status == 200 and opened.session.byte_len() == 64
  let mine = ask(server.address, "POST", ada, opened.session, calling)?
  assert mine.status == 200 and "ada" in mine.body
  for method in ["POST", "DELETE"] {
    assert ask(server.address, method, eve, opened.session, calling)?.status == 404
  }

  fp"{tokens}/{"b".repeat(32)?}".write(json.encode({subject: "", resource: server.address, scope: "read write"})?)
  assert ask(server.address, "POST", "b".repeat(32)?, "", opening)?.status == 503
  assert ask(server.address, "POST", "f".repeat(32)?, opened.session, calling)?.status == 401
  assert ask(server.address, "POST", ada, "0".repeat(64)?, calling)?.status == 404
  assert ask(server.address, "DELETE", ada, opened.session, "")?.status == 200
  assert ask(server.address, "POST", ada, opened.session, calling)?.status == 404
}

test test_crashing_handlers_do_not_use_up_the_workers { |ctx|
  let server = support.start(ctx.xsh_bin, "stubborn", [f"{ctx.temp_root}", "0"])?
  let session = ask(server.address, "POST", "t", "", opening)?.session
  let crash = """{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"crash","arguments":{"past":"the end"}}}"""
  for _ in range(6) { assert "-32603" in ask(server.address, "POST", "t", session, crash)?.body }
  let fine = """{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"crash","arguments":{}}}"""
  assert "only" in ask(server.address, "POST", "t", session, fine)?.body
}

test test_a_crashing_verifier_refuses_only_its_request { |ctx|
  let server = support.start(ctx.xsh_bin, "protected", [f"{ctx.temp_root}", "http://127.0.0.1:1"])?
  let broken = "b".repeat(32)?
  let ada = "a".repeat(32)?
  for {key, value} in {[broken]: "", [ada]: "read write"} {
    (ctx.temp_root / key).write(json.encode({resource: server.address, scope: value})?)
  }

  assert ask(server.address, "POST", broken, "", opening)?.status == 503
  assert ask(server.address, "POST", ada, "", opening)?.status == 200
}

test test_a_canceled_call_stops { |ctx|
  let server = support.start(ctx.xsh_bin, "stubborn", [f"{ctx.temp_root}", "0"])?
  let session = ask(server.address, "POST", "t", "", opening)?.session
  let started = ctx.temp_root / "started"
  let bodies = [
    """{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"linger","arguments":{}}}""",
    """{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}""",
  ]
  let found = range(2) |> par-map(jobs: 2) { |i|
    if i == 1 {
      while ! started.exists() { time.sleep(20ms) }
    }

    ask(server.address, "POST", "t", session, bodies[i])?
  }
  assert found[0].status == 200 and "stopped" in found[0].body
  assert found[1].status == 202
}

test test_open_streams_leave_workers_for_calls { |ctx|
  let server = support.start(ctx.xsh_bin, "stubborn", [f"{ctx.temp_root}", "0"])?
  let session = ask(server.address, "POST", "t", "", opening)?.session
  let headers = [{name: "Mcp-Session-Id", value: session}]
  var streams = [net.open({method: "GET", url: server.address, headers, headers_timeout: 10s})? for _ in range(3)]
  assert [response.status for response in streams] == [200, 200, 503]
  assert ask(server.address, "POST", "t", session, """{"jsonrpc":"2.0","id":1,"method":"ping"}""")?.status == 200
}
