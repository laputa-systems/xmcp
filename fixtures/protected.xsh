##! A protected HTTP server whose tokens come from fixtures/authorization-server.xsh.
##!
##! Usage: xsh fixtures/protected.xsh -- TOKEN_DIRECTORY ISSUER
##!
##! Every request needs scope "read"; calling the tool also needs "write". The
##! verifier crashes on a token without a scope.

use json
use mcp
use mcp.http
use net

let tokens = fp"{args[0]}"
let listener = net.listen("127.0.0.1", 0)?
let resource = f"http://127.0.0.1:{listener.port}/mcp"

proc whoami(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text(json.encode(call.principal ?? {})?))
}

proc verify(claim: http.Claim) -> Result[Map[Any], Error] {
  return Err(http.Denial.Unknown("unknown token")) unless rx"^[0-9a-f]{32}$".matches(claim.token)
  let kept = tokens / claim.token
  return Err(http.Denial.Unknown("unknown token")) unless kept.exists()
  let held = json.read(kept)?.require(Map[Str])?
  return Err(http.Denial.Unknown("token is for another resource")) when held.get("resource")? != resource
  let scopes = held.get("scope")?.words()
  let _ = scopes[0]
  if claim.method == "tools/call" and "write" not in scopes { return Err(http.Denial.NeedsScope(scope: "write")) }
  Ok({subject: held.get("subject") ?? "ada", scopes})
}

eprint --flush $resource
http.serve(
  mcp.server(
    "protected",
    "1.0.0",
    tools: [
      mcp.tool("whoami", "Tells who is calling", whoami),
    ],
  ),
  listener,
  gate: http.protect(resource, [args[1]], verify, scopes: ["read"]),
)
