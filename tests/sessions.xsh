##! Sessions of the 2025-11-25 revision over HTTP belong to whoever opened them.

use bytes
use fixtures.support
use json
use net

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

  assert ask(server.address, "POST", "f".repeat(32)?, opened.session, calling)?.status == 401
  assert ask(server.address, "POST", ada, "0".repeat(64)?, calling)?.status == 404
  assert ask(server.address, "DELETE", ada, opened.session, "")?.status == 200
  assert ask(server.address, "POST", ada, opened.session, calling)?.status == 404
}
