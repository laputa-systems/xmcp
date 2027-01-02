##! An application that answers its own paths on the listener of an MCP server.

use fixtures.support
use net

type Answer = {status: Int, body: Str, host: Str}

proc ask(address: Str, method: Str, path: Str, body: Bytes, host = "") -> Result[Answer] {
  let headers = if host == "" { [] } else { [{name: "Host", value: host}] }
  let response = net.request({method, url: address.replace("/mcp", with: path), headers, body, timeout: 10s})?
  let hosts = [header.value for header in response.headers if header.name.lower() == "x-host"]
  Answer(status: response.status, body: response.body as Str, host: hosts.join(""))
}

test test_a_front_answers_its_paths_and_leaves_the_rest { |ctx|
  let address = support.start(ctx.xsh_bin, "fronted", [])?.address
  let echoed = ask(address, "POST", "/echo", b"sent")?
  assert echoed.status == 200 and echoed.body == "sent" and echoed.host.starts_with("127.0.0.1:")
  let head = ask(address, "HEAD", "/echo", b"")?
  assert head.status == 200 and head.body == ""
  assert ask(address, "GET", "/gone", b"")? == {status: 304, body: "", host: ""}
  assert ask(address, "POST", "/mcp", b"{}")?.status == 401
  assert ask(address, "GET", "/other", b"")?.status == 404
}

test test_a_front_gets_only_requests_the_server_accepts { |ctx|
  let address = support.start(ctx.xsh_bin, "fronted", [])?.address
  assert ask(address, "POST", "/echo", b"", host: "evil.example")?.status == 403
  assert ask(address, "POST", "/echo", bytes.from_text("x".repeat(1001)?))?.status == 413
}

test test_a_broken_front_answers_500_and_keeps_serving { |ctx|
  let address = support.start(ctx.xsh_bin, "fronted", [])?.address
  for path in ["/split", "/framed", "/fails", "/crashes", "/crashes", "/crashes"] {
    let refused = ask(address, "GET", path, b"")?
    assert refused.status == 500 and refused.body == ""
  }

  assert ask(address, "POST", "/echo", b"still")?.body == "still"
}
