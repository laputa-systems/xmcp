##! A minimal OAuth authorization server for local tests. It signs everyone in.
##!
##! Usage: xsh fixtures/authorization-server.xsh -- TOKEN_DIRECTORY
##!
##! Prints its issuer on standard error. Each issued token is a file in the
##! directory holding the resource and scope it is good for.

use bytes
use hash
use json
use mcp.url
use net
use random

let tokens = fp"{args[0]}"

type Reply = {status: Str, headers: Str, body: Str}

pure reply(value: Any, status = "200 OK") -> Result[Reply] {
  Ok({status, headers: "Content-Type: application/json\r\n", body: json.encode(value)?})
}

proc code_for(issuer: Str, query: Str) -> Result[Reply] {
  let asked = url.members(query)?
  assert asked.get("code_challenge_method")? == "S256"
  let code = random.secure_bytes(16)?.hex()
  (tokens / f"code-{code}").write(json.encode(asked)?)
  let returned = url.form({code, state: asked.get("state")?, iss: issuer})
  Ok({status: "302 Found", headers: f"Location: {asked.get("redirect_uri")?}?{returned}\r\n", body: ""})
}

proc token_for(form: Map[Str]) -> Result[Reply] {
  if form.get("grant_type")? == "refresh_token" {
    let kept = tokens / f"refresh-{form.get("refresh_token")?}"
    return reply({error: "invalid_grant"}, status: "400 Bad Request") unless kept.exists()
    let held = json.read(kept)?.require(Map[Str])?
    kept.remove()
    return grant(held)
  }

  let kept = tokens / f"code-{form.get("code")?}"
  let asked = json.read(kept)?.require(Map[Str])?
  kept.remove()
  let proof = hash.sha256(bytes.from_text(form.get("code_verifier")?)).base64().translate("+/", "-_")
  assert rx"=+$".replace(proof, with: "") == asked.get("code_challenge")?
  assert form.get("redirect_uri")? == asked.get("redirect_uri")?
  assert form.get("resource")? == asked.get("resource")?
  grant({resource: asked.get("resource")?, scope: asked.get("scope") ?? ""})
}

proc grant(held: Map[Str]) -> Result[Reply] {
  let access = random.secure_bytes(16)?.hex()
  let refresh = random.secure_bytes(16)?.hex()
  (tokens / access).write(json.encode(held)?)
  (tokens / f"refresh-{refresh}").write(json.encode(held)?)
  reply({access_token: access, token_type: "Bearer", expires_in: 60, refresh_token: refresh})
}

proc answer(issuer: Str, method: Str, target: Str, body: Str) -> Result[Reply] {
  let path = target.split("?")[0]
  let query = if "?" in target { target.split("?", maxsplit: 1)[1] } else { "" }
  match path {
    "/.well-known/oauth-authorization-server" => reply({
      issuer,
      authorization_endpoint: f"{issuer}/authorize",
      token_endpoint: f"{issuer}/token",
      registration_endpoint: f"{issuer}/register",
      response_types_supported: ["code"],
      code_challenge_methods_supported: ["S256"],
      token_endpoint_auth_methods_supported: ["none"],
      authorization_response_iss_parameter_supported: true,
    })
    "/register" => reply({client_id: "registered", token_endpoint_auth_method: "none"}, status: "201 Created")
    "/authorize" => code_for(issuer, query)
    "/token" => token_for(url.members(body)?)
    else => reply({error: f"nothing at {method} {path}"}, status: "404 Not Found")
  }
}

proc serve_one(issuer: Str, connection: TcpConnection) {
  var buffer = b""
  var head = net.parse_request_head(buffer)?
  while head == null {
    buffer = bytes.concat([buffer, connection.recv(65536, timeout: 5s)?])
    head = net.parse_request_head(buffer)?
  }

  if let found = head {
    var length = 0
    for header in found.headers {
      if header.name.lower() == "content-length" { length = header.value as Int }
    }

    while buffer.len() < found.consumed + length {
      buffer = bytes.concat([buffer, connection.recv(65536, timeout: 5s)?])
    }

    let body = buffer.slice(found.consumed, length) as Str
    let sent = answer(issuer, found.method, found.target, body)?
    let head_text = f"HTTP/1.1 {sent.status}\r\n{sent.headers}Content-Length: {sent.body.byte_len()}\r\nConnection: close\r\n\r\n"
    connection.send(bytes.from_text(head_text + sent.body), timeout: 5s)
  }
}

let listener = net.listen("127.0.0.1", 0)?
let issuer = f"http://127.0.0.1:{listener.port}"
eprint --flush $issuer

loop {
  let connection = listener.accept()?
  if let Err(problem) = serve_one(issuer, connection) { eprint --flush f"authorization server: {problem.message}" }
  let _ = connection.close()
}
