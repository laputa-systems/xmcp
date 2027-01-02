##! Serve many clients over Streamable HTTP on a listener the caller opened.
##!
##! Requests run in parallel workers. The defaults accept loopback names only,
##! so a web page cannot reach a local server by rebinding a DNS name.

use bytes
use fs
use hash
use json
use mcp
use mcp.dispatch
use mcp.headers
use mcp.legacy
use mcp.link
use mcp.protocol
use mcp.url
use net
use random
use time

const head_limit = 5s
const arrival_limit = 60s
const singular = ["host", "content-length", "content-type", "authorization", "origin"]
const framing = ["content-length", "transfer-encoding", "connection"]
const send_timeout = 30s
const max_sessions = 1024
const idle_session = 10m
const loopback = ["localhost", "127.0.0.1", "[::1]"]
const reasons: Map[Str] = {
  "200": "OK",
  "202": "Accepted",
  "400": "Bad Request",
  "401": "Unauthorized",
  "403": "Forbidden",
  "404": "Not Found",
  "405": "Method Not Allowed",
  "408": "Request Timeout",
  "411": "Length Required",
  "413": "Content Too Large",
  "415": "Unsupported Media Type",
  "431": "Request Header Fields Too Large",
  "500": "Internal Server Error",
  "503": "Service Unavailable",
}
const metadata_path = "/.well-known/oauth-protected-resource"

## One request whose bearer token is to be judged. `token` is empty when the
## client sent none; `name` is the tool, prompt or resource asked for.
export type Claim = {token: Str, method: Str, name: Str}

## Why a token does not do. `NeedsScope` lists every scope the request takes.
export error Denial = Unknown | NeedsScope(scope: Str)

## Judges a token and returns who it belongs to. It must check that the token
## was issued by one of the gate's issuers for the gate's resource, and is
## still valid. The result reaches handlers as `call.principal`. Its `subject`
## names the caller the same way for every token, and no one else.
export type Verifier = proc(claim: Claim) [fs, net, process, env, time, error, io] -> Result[Map[Any], Error]

## One HTTP request as it arrived, whole. Header names are in lower case. All
## of it came from the peer and is untrusted.
export type Request = {method: Str, target: Str, headers: Map[Str], body: Bytes}

## One HTTP reply. The server adds the length and closes the connection.
export type Response = {status: Int, headers: Map[Str], body: Bytes}

## Answers a request itself, or returns null to leave it to the MCP endpoint and
## its gate. Every accepted request comes here first, so a front judges its own
## callers.
export type Front = proc(request: Request) [fs, net, process, env, time, error, io] -> Result[Response?, Error]

## Protects a server as an OAuth resource. Build it with `protect`.
export type Gate = {resource: Str, issuers: List[Str], scopes: List[Str], verify: Verifier}

## Require bearer tokens for `resource`, the public URL of this endpoint, from
## `issuers`. `scopes` is what a client should ask for first.
export pure protect(resource: Str, issuers: List[Str], verify: Verifier, scopes: List[Str] = []) -> Gate {
  {resource, issuers, scopes, verify}
}

type Settings = {
  registry: dispatch.Registry,
  state: Path,
  path: Str,
  hosts: List[Str],
  max_body: Int,
  streams: Int,
  gate: Gate?,
  front: Front?,
}

type Exchange = {
  method: Str,
  target: Str,
  headers: Map[Str],
  body: Bytes,
  principal: Map[Any]? = null,
}

error Reject = Status(code: Int, reason: Str)

proc respond(connection: TcpConnection, code: Int, body: Str, extra: Map[Str]) {
  let reason = reasons.get(f"{code}") ?? "Error"
  var head = f"HTTP/1.1 {code} {reason}\r\nContent-Length: {body.byte_len()}\r\nConnection: close\r\n"
  if body != "" { head += "Content-Type: application/json\r\nCache-Control: no-store\r\n" }
  for {key, value} in extra { head += f"{key}: {value}\r\n" }
  connection.send(bytes.from_text(f"{head}\r\n{body}"), timeout: send_timeout)
}

proc respond_json(connection: TcpConnection, code: Int, reply: Map[Any], extra: Map[Str]) {
  respond(connection, code, json.encode(reply)?, extra)
}

proc send_reply(connection: TcpConnection, method: Str, reply: Response) {
  var head = f"HTTP/1.1 {reply.status} {reasons.get(f"{reply.status}") ?? ""}\r\nConnection: close\r\n"
  let bodiless = reply.status in [204, 304]
  if ! bodiless { head += f"Content-Length: {reply.body.len()}\r\n" }
  for {key, value} in reply.headers { head += f"{key}: {value}\r\n" }
  let body = if bodiless or method == "HEAD" { b"" } else { reply.body }
  connection.send(bytes.concat([bytes.from_text(f"{head}\r\n"), body]), timeout: send_timeout)
}

pure rejection(code: Int, reason: Str) -> Error {
  Reject.Status(code:, reason:)
}

pure fold_headers(sent: List[url.Header]) -> Result[Map[Str]] {
  var found: Map[Str] = {}
  for header in sent {
    let name = header.name.lower()
    let single = name in singular or name.starts_with("mcp-")
    return Err(rejection(400, f"repeated header {name}")) when name in found and single
    found[name] = if name in found { f"{found.get(name)?}, {header.value}" } else { header.value }
  }

  Ok(found)
}

proc more(connection: TcpConnection, started: Int, limit: Duration) -> Result[Bytes] {
  let waited = time.millis((time.monotonic()? - started) / 1000000)
  let late = rejection(408, "the request took too long to arrive")
  return Err(late) when waited >= limit
  let chunk = connection.recv(65536, timeout: limit - waited) ?? { |problem|
    return Err(if problem is Timeout { late } else { problem })
  }
  return Err(error.failure("the peer closed the connection")) when chunk.is_empty()
  Ok(chunk)
}

proc receive(connection: TcpConnection, max_body: Int) -> Result[Exchange] {
  let started = time.monotonic()?
  var buffer = more(connection, started, head_limit)?
  var parsed = net.parse_request_head(buffer)
  while parsed is Ok(null) {
    buffer = bytes.concat([buffer, more(connection, started, head_limit)?])
    parsed = net.parse_request_head(buffer)
  }

  let head = parsed ?? { |problem|
    return Err(rejection(if problem is .HeadTooLarge { 431 } else { 400 }, problem.message))
  }
  return Err(error.failure("no request arrived")) when head == null
  let fields = fold_headers(head.headers)?
  return Err(rejection(411, "send Content-Length")) when "transfer-encoding" in fields
  let declared = fields.get("content-length") ?? "0"
  return Err(rejection(400, "invalid Content-Length")) unless rx"^[0-9]{1,10}$".matches(declared)
  let length = declared as Int
  return Err(rejection(413, "request body is too large")) when length > max_body
  if (fields.get("expect") ?? "").lower() == "100-continue" {
    connection.send(b"HTTP/1.1 100 Continue\r\n\r\n", timeout: send_timeout)
  }

  var parts = [buffer.slice(head.consumed, buffer.len() - head.consumed)]
  var have = parts[0].len()
  while have < length {
    let chunk = more(connection, started, arrival_limit)?
    parts += [chunk]
    have += chunk.len()
  }

  Ok(Exchange(method: head.method, target: head.target, headers: fields, body: bytes.concat(parts).slice(0, length)))
}

pure host_name(authority: Str) -> Str {
  rx":[0-9]+$".replace(authority.lower(), with: "")
}

pure trusted(settings: Settings, exchange: Exchange) -> Bool {
  return false unless host_name(exchange.headers.get("host") ?? "") in settings.hosts
  return true unless "origin" in exchange.headers
  let origin = exchange.headers.get("origin") ?? ""
  let authority = rx"^https?://".replace(origin, with: "")
  authority != origin and host_name(authority) in settings.hosts
}

pure status_of(reply: Map[Any]) -> Int {
  return 200 unless "error" in reply
  let code = protocol.field(protocol.object(reply, "error"), "code")
  return 404 when code == protocol.method_not_found
  let refused = [
    protocol.parse_error,
    protocol.invalid_request,
    protocol.header_mismatch,
    protocol.missing_capability,
    protocol.unsupported_version,
  ]
  if code in refused { 400 } else { 200 }
}

pure mismatch(request: protocol.Frame, detail: Str) -> Map[Any] {
  protocol.failure(request.id, protocol.header_mismatch, f"Header mismatch: {detail}")
}

pure header_refusal(registry: dispatch.Registry, request: protocol.Frame, sent: Map[Str]) -> Map[Any]? {
  let version = sent.get("mcp-protocol-version") ?? { |_| return mismatch(request, "missing MCP-Protocol-Version") }
  let stated = protocol.field(protocol.object(request.params, "_meta"), protocol.version_key)
  if stated is Str and stated != version { return mismatch(request, "MCP-Protocol-Version differs from the body") }
  let method = sent.get("mcp-method") ?? { |_| return mismatch(request, "missing Mcp-Method") }
  if method != request.method { return mismatch(request, "Mcp-Method differs from the body") }
  let target = headers.target(request.method, request.params)
  return null when target == null
  let named = headers.decode(sent.get("mcp-name") ?? "") ?? { return mismatch(request, .message) }
  return mismatch(request, "Mcp-Name differs from the body") when named != target
  return null when request.method != "tools/call"
  let known: List[headers.Mirror] = []
  let expected = registry.mirrors.get(target) ?? known
  for mirror in expected {
    let name = f"mcp-param-{mirror.name.lower()}"
    let body_value = headers.mirrored(mirror, protocol.object(request.params, "arguments"))
    let header_value = if name in sent {
      headers.decode(sent.get(name)?) ?? { return mismatch(request, .message) }
    } else {
      null
    }
    if body_value != header_value {
      let left = (body_value ?? "").parse_float()
      let right = (header_value ?? "").parse_float()
      if ! (left is Ok(_)) or ! (right is Ok(_)) or (left ?? 0.0) != (right ?? 0.0) {
        return mismatch(request, f"Mcp-Param-{mirror.name} differs from the body")
      }
    }
  }

  null
}

proc finish(channel: link.Channel, reply: Map[Any], extra: Map[Str]) {
  if channel.opened.exists() {
    link.send(.Http(channel), reply)
    return channel.opened.remove()
  }

  respond_json(channel.connection, status_of(reply), reply, extra)
}

# Open streams hold their workers, so they may take only some of them. A worker
# gives its claim back when its connection ends.
proc claim_stream(settings: Settings, channel: link.Channel) -> Result[Bool] {
  let streams = settings.state / "streams"
  let turn = fs.lock(streams)?
  let open = fs.children(streams)? |> count()
  let free = open < settings.streams
  if free { (streams / channel.opened.name()).write("") }
  fs.unlock(turn)
  Ok(free)
}

proc busy(connection: TcpConnection) {
  respond(connection, 503, "", {"Retry-After": "5"})
}

proc serve_modern(settings: Settings, channel: link.Channel, exchange: Exchange, request: protocol.Frame) {
  for refusal in [header_refusal(settings.registry, request, exchange.headers), protocol.metadata_refusal(request)] {
    if let refused = refusal { return respond_json(channel.connection, 400, refused, {}) }
  }

  if request.method != "subscriptions/listen" {
    return finish(
      channel,
      dispatch.answer(settings.registry, request, .Http(channel), principal: exchange.principal)?,
      {},
    )
  }

  return busy(channel.connection) unless claim_stream(settings, channel)
  finish(channel, dispatch.answer(settings.registry, request, .Http(channel), principal: exchange.principal)?, {})
}

proc open_session(settings: Settings, channel: link.Channel, request: protocol.Frame, owner: Map[Any]?) {
  let sessions = settings.state / "sessions"
  let open = fs.children(sessions)? |> sort-by .modified
  if open.len() >= max_sessions {
    let idle = time.now() - open[0].modified * 1000
    return busy(channel.connection) when time.millis(idle) < idle_session
    open[0].path.remove()
  }

  let id = random.secure_bytes(32)?.hex()
  let session = sessions / id
  session.mkdir()
  (session / "owner").write(dispatch.owner(owner)?)
  respond_json(channel.connection, 200, legacy.open(settings.registry, session, request)?, {"Mcp-Session-Id": id})
}

proc serve_legacy(settings: Settings, channel: link.Channel, exchange: Exchange, frame: protocol.Frame?) {
  let connection = channel.connection
  if let opening = frame {
    if legacy.opens(opening) { return open_session(settings, channel, opening, exchange.principal) }
  }

  let id = exchange.headers.get("mcp-session-id") ?? ""
  return respond(connection, 400, "", {}) when id == ""
  let session = settings.state / "sessions" / id
  if ! rx"^[0-9a-f]{64}$".matches(id) or ! session.exists() { return respond(connection, 404, "", {}) }
  if (session / "owner").read_text()? != dispatch.owner(exchange.principal)? { return respond(connection, 404, "", {}) }
  if exchange.method == "DELETE" {
    session.remove()
    return respond(connection, 200, "", {})
  }

  if let sent = frame {
    match sent.kind {
      protocol.Asked => {
        let wanted = legacy.call_path(session, sent.id)?
        wanted.write("")
        defer { wanted.remove() }
        let to = link.Http({...channel, wanted: wanted})
        return finish(channel, legacy.answer(settings.registry, session, sent, to, principal: exchange.principal)?, {})
      }
      protocol.Answered => legacy.deliver(session, sent)
      else => {
        if sent.method == "notifications/cancelled" {
          legacy.call_path(session, protocol.field(sent.params, "requestId"))?.remove()
        }
      }
    }

    return respond(connection, 202, "", {})
  }

  return busy(connection) unless claim_stream(settings, channel)
  link.open(channel)
  legacy.follow(settings.registry, session, .Http(channel))
  channel.opened.remove()
}

pure quoted(text: Str) -> Str {
  rx"""[^\x20\x21\x23-\x5b\x5d-\x7e]""".replace(text, with: "")
}

pure challenge(gate: Gate, problem: Error) -> Str {
  let at = url.parse(gate.resource) ?? { |_| return "Bearer" }
  let where = f"resource_metadata=\"{quoted(url.origin(at) + metadata_path + at.path)}\""
  if let Err(Denial.NeedsScope {scope: scope}) = Err(problem) {
    return f"Bearer error=\"insufficient_scope\", scope=\"{quoted(scope)}\", {where}"
  }

  let wanted = if gate.scopes.is_empty() { "" } else { f", scope=\"{quoted(gate.scopes.join(" "))}\"" }
  f"Bearer error=\"invalid_token\", {where}{wanted}"
}

# Anything but a denial is the verifier's own failure. It refuses the request
# without telling the client to sign in again.
proc refuse(connection: TcpConnection, gate: Gate, problem: Error) {
  let code = match Err(problem) {
    Err(Denial.NeedsScope {..}) => 403,
    Err(Denial.Unknown {..}) => 401,
    else => 503,
  }
  if code == 503 {
    eprint --flush f"mcp: {problem.message}"
    return respond(connection, 503, "", {})
  }

  respond(connection, code, "", {"WWW-Authenticate": challenge(gate, problem)})
}

proc admit(gate: Gate, exchange: Exchange) -> Result[Map[Any]] {
  let sent = rx"^[Bb][Ee][Aa][Rr][Ee][Rr] +([A-Za-z0-9._~+/-]+=*)$".captures(
    exchange.headers.get("authorization") ?? "",
  )
  return Err(Denial.Unknown("a bearer token is required")) when sent.is_empty()
  let frame = protocol.decode(exchange.body.utf8() ?? "")
  let name = headers.target(frame.method, frame.params) ?? ""
  let verify = gate.verify
  let principal = verify(Claim(token: sent[1], method: frame.method, name:))?
  let subject = protocol.field(principal, "subject").require(Str) ?? ""
  return Err(error.failure("the verifier returned a principal without a subject")) when subject == ""
  Ok(principal)
}

proc publish(connection: TcpConnection, gate: Gate) {
  var document: Map[Any] = {
    resource: gate.resource,
    authorization_servers: gate.issuers,
    bearer_methods_supported: ["header"],
  }
  if ! gate.scopes.is_empty() { document["scopes_supported"] = gate.scopes }
  respond_json(connection, 200, document, {})
}

proc serve_protected(settings: Settings, channel: link.Channel, exchange: Exchange, gate: Gate) {
  let connection = channel.connection
  let asked = exchange.target.split("?")[0]
  if exchange.method == "GET" and asked in [metadata_path, metadata_path + settings.path] {
    return publish(connection, gate)
  }

  return respond(connection, 404, "", {}) when asked != settings.path
  let judged = [exchange] |> par-map(jobs: 1, settle: true) { |sent| admit(gate, sent)? }
  let principal = judged[0] ?? { |problem| return refuse(connection, gate, problem) }
  route(settings, channel, {...exchange, principal: principal})
}

proc route(settings: Settings, channel: link.Channel, exchange: Exchange) -> Result[Unit] {
  let connection = channel.connection
  if exchange.target.split("?")[0] != settings.path { return respond(connection, 404, "", {}) }
  let old = (exchange.headers.get("mcp-protocol-version") ?? "") == legacy.version
  if exchange.method != "POST" {
    if exchange.method in ["GET", "DELETE"] and "mcp-session-id" in exchange.headers {
      return serve_legacy(settings, channel, exchange, null)
    }

    return respond(connection, 405, "", {Allow: "POST"})
  }

  let media = (exchange.headers.get("content-type") ?? "").split(";")[0].trim().lower()
  return respond(connection, 415, "", {}) when media != "application/json"
  let frame = protocol.decode(exchange.body.utf8() ?? "")
  return respond_json(connection, 400, frame.body, {}) when frame.kind == .Refused
  errdefer {
    if frame.kind == .Asked {
      finish(channel, protocol.failure(frame.id, protocol.internal_error, "Internal error"), {})
    }
  }
  let modern = protocol.version_key in protocol.object(frame.params, "_meta")
  if ! modern and (old or legacy.opens(frame)) { return serve_legacy(settings, channel, exchange, frame) }
  match frame.kind {
    protocol.Asked => serve_modern(settings, channel, exchange, frame)
    protocol.Told => respond(connection, 202, "", {})
    else => respond(connection, 400, "", {})
  }
}

pure unsendable(headers: Map[Str]) -> Str? {
  for {key, value} in headers {
    return key when key.lower() in framing
    return key unless rx"^[A-Za-z0-9-]+$".matches(key) and rx"^[\x20-\x7e]*$".matches(value)
  }

  null
}

proc ask_front(front: Front, exchange: Exchange) -> Result[Response?] {
  let request = Request(method: exchange.method, target: exchange.target, headers: exchange.headers, body: exchange.body)
  let answered = [request] |> par-map(jobs: 1, settle: true) { |sent| front(sent)? }
  let reply = answered[0]?
  if reply != null {
    let broken = unsendable(reply.headers)
    return Err(error.failure(f"the front returned an invalid header {broken}")) when broken != null
  }

  Ok(reply)
}

proc serve_connection(settings: Settings, connection: TcpConnection, marker: Path) {
  let exchange = receive(connection, settings.max_body) ?? { |problem|
    if let Err(Reject.Status {code: code}) = Err(problem) { respond(connection, code, "", {}) }
    return Err(problem)
  }
  return respond(connection, 403, "", {}) unless trusted(settings, exchange)
  let front = settings.front
  if front != null {
    let reply = ask_front(front, exchange) ?? {
      eprint --flush f"mcp: {.message}"
      return respond(connection, 500, "", {})
    }
    return send_reply(connection, exchange.method, reply) when reply != null
  }

  let channel = link.Channel(connection:, opened: marker)
  let gate = settings.gate
  return serve_protected(settings, channel, exchange, gate) when gate != null
  route(settings, channel, exchange)
}

proc work(settings: Settings, listener: TcpListener, worker: Int) {
  let marker = settings.state / f"worker-{worker}"
  let stream_ = settings.state / "streams" / marker.name()
  defer {
    marker.remove()
    stream_.remove()
  }
  loop {
    let connection = listener.accept()?
    if let Err(problem) = serve_connection(settings, connection, marker) { eprint --flush f"mcp: {problem.message}" }
    marker.remove()
    stream_.remove()
    let _ = connection.close()
  }
}

## Serve until the listener closes or the process is told to stop. `jobs` bounds
## the connections handled at once, and half of them may be open subscriptions.
## `hosts` lists the names, without ports, that Host and Origin may carry.
## Put TLS in front of anything that leaves this machine. `front` lets an
## application answer its own paths on the same listener.
export proc serve(
  server: mcp.Server,
  listener: TcpListener,
  path = "/mcp",
  jobs = 16,
  hosts = loopback,
  max_body = 4194304,
  gate: Gate? = null,
  front: Front? = null,
) -> Result[Unit, Error] {
  let registry = dispatch.prepare(server, random.secure_bytes(32)?)?
  tempdir state {
    (state / "streams").mkdir()
    (state / "sessions").mkdir()
    let settings = Settings(registry:, state:, path:, hosts:, max_body:, streams: jobs / 2, gate:, front:)
    let first = [worker for worker in range(jobs)]
    let queue = first.to_queue()
    var started = jobs
    for ended in queue |> par-map(jobs:, settle: true) { |worker| work(settings, listener, worker) } {
      if let Ok(closed) = ended { return closed }
      if let Err(problem) = ended { eprint --flush f"mcp: a handler crashed: {problem.message}" }
      queue.push(started)
      started += 1
    }
  }?
  Ok(())
}
