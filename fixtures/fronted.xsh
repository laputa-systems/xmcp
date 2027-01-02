##! An MCP server that shares its listener with an application.
##!
##! Usage: xsh fixtures/fronted.xsh

use mcp
use mcp.http
use net

proc hello(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text(call.name))
}

proc nobody(claim: http.Claim) -> Result[Map[Any], Error] {
  Err(http.Denial.Unknown(f"unknown token for {claim.method}"))
}

pure reply(status: Int, body: Bytes, headers: Map[Str] = {}) -> http.Response? {
  {status, headers, body}
}

proc front(request: http.Request) -> Result[http.Response?, Error] {
  let parts = ["a"]
  match request.target {
    "/echo" => Ok(reply(200, request.body, headers: {"X-Host": request.headers.get("host")?}))
    "/gone" => Ok(reply(304, b"never sent"))
    "/split" => Ok(reply(200, b"", headers: {"X-A": "a\r\nX-B: b"}))
    "/framed" => Ok(reply(200, b"", headers: {"Content-Length": "5"}))
    "/fails" => Err(error.failure("secret detail"))
    "/crashes" => Ok(reply(200, bytes.from_text(parts[request.body.len() + 1])))
    else => Ok(null)
  }
}

let listener = net.listen("127.0.0.1", 0)?
let address = f"http://127.0.0.1:{listener.port}/mcp"
eprint --flush $address
http.serve(
  mcp.server("fronted", "1.0.0", tools: [mcp.tool("hello", "Says its name", hello)]),
  listener,
  jobs: 2,
  max_body: 1000,
  gate: http.protect(address, ["http://127.0.0.1:1"], nobody),
  front:,
)
