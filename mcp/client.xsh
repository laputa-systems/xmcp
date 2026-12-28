##! Call MCP servers over a child process or Streamable HTTP.
##!
##! A connection speaks the current revision and falls back to 2025-11-25 when
##! the server knows only that. Everything a server sends is untrusted data: it
##! reaches the two callbacks and the caller, and nothing here acts on it.

use bytes
use fs
use hash
use json
use mcp.headers
use mcp.legacy
use mcp.link
use mcp.oauth
use mcp.protocol
use mcp.schema
use mcp.sse
use mcp.url
use net
use process
use random
use time
use unix

const lifetime = 87600h
const slice = 100ms
const short_slice = 20ms
const stream_attempts = 100
const max_rounds = 16
const farewell = 2s
const shortest_retry = 100ms
const max_pages = 10000

## Failures of a call. `Replied` is the server's own error response.
export error Fault =
  Replied(code: Int, message: Str, data: Any) |
  Status(code: Int, message: Str) |
  TimedOut |
  Canceled |
  Closed |
  Malformed

## Answers one question a server asks while it handles a call. The request has
## `method` and `params`; the reply is the matching MCP result.
export type Answerer = proc(request: Map[Any]) [fs, net, process, env, time, error, io] -> Result[Map[Any], Error]

## Receives one notification with `method` and `params`. False ends the call.
export type Listener = proc(note: Map[Any]) [fs, net, process, env, time, error, io] -> Result[Bool, Error]

## How to connect. Build it with `options`.
export type Options = {
  name: Str,
  version: Str,
  capabilities: Map[Any],
  answer: Answerer?,
  login: oauth.Login?,
  headers: Map[Str],
  revision: Str?,
  state: Path?,
  log_level: Str?,
  quiet: Duration,
  longest: Duration,
  max_message: Int,
}

## Describe this client. `capabilities` says which questions `answer` can take.
## `revision` pins a protocol revision instead of finding one. `state` is a
## private directory that keeps each address's tokens between runs; without it
## they end with the connection. A call fails after `quiet` without a message or
## after `longest` in all. Time spent answering the server's questions or
## signing in does not count.
export pure options(
  name: Str,
  version: Str,
  capabilities: Map[Any] = {},
  answer: Answerer? = null,
  login: oauth.Login? = null,
  headers: Map[Str] = {},
  revision: Str? = null,
  state: Path? = null,
  log_level: Str? = null,
  quiet = 60s,
  longest = 30m,
  max_message = 16777216,
) -> Options {
  {
    name,
    version,
    capabilities,
    answer,
    login,
    headers,
    revision,
    state,
    log_level,
    quiet,
    longest,
    max_message,
  }
}

## One open connection. `server` is what the server said about itself.
export type Connection = {
  options: Options,
  revision: Str,
  server: Map[Any],
  state: Path,
  tokens: Path,
  root: FsRoot,
  child: ProcessHandle?,
  url: Str,
}

# `started` and `heard` are monotonic times. A null `quiet` waits forever.
type Waiting = {id: Str, notice: Listener?, quiet: Duration?, longest: Duration, started: Int, heard: Int}

pure described(settings: Options) -> Map[Any] {
  {name: settings.name, version: settings.version}
}

pure elapsed(since: Int, now: Int) -> Duration {
  time.millis((now - since) / 1000000)
}

proc fresh_id() -> Result[Str] {
  Ok(random.secure_bytes(12)?.hex())
}

proc hear(waiting: Waiting) -> Result[Waiting] {
  Ok({...waiting, heard: time.monotonic()?})
}

type Taken = {reply: Map[Any]?, waiting: Waiting}

# Handles one message. The time the caller's own callbacks take is not waiting.
proc handle(connection: Connection, text: Str, waiting: Waiting) -> Result[Taken] {
  let before = time.monotonic()?
  let reply = take(connection, text, waiting)?
  let now = time.monotonic()?
  Ok({reply, waiting: {...waiting, started: waiting.started + now - before, heard: now}})
}

proc still_waiting(waiting: Waiting) {
  let quiet = waiting.quiet
  return Ok(()) when quiet == null
  let now = time.monotonic()?
  if elapsed(waiting.heard, now) > quiet or elapsed(waiting.started, now) > waiting.longest {
    return Err(Fault.TimedOut("the server did not answer in time"))
  }

  Ok(())
}

# A child that stops reading leaves a message cut short, so nothing more can be
# said to it.
proc write_child(child: ProcessHandle, message: Map[Any], patience: Waiting) {
  var waiting = patience
  var rest = bytes.from_text(json.encode(message)? + "\n")
  while ! rest.is_empty() {
    let written = child.write_stdin(rest, timeout: slice) ?? { |problem|
      return Err(problem) unless problem is Timeout
      drain(child)
      0
    }
    rest = rest.slice(written, rest.len() - written)
    if written > 0 { waiting = hear(waiting)? }
    if let Err(problem) = still_waiting(waiting) {
      child.cancel()
      return Err(problem)
    }
  }

  Ok(())
}

proc drain(child: ProcessHandle) {
  for _ in range(16) {
    let text = child.read_stderr(65536, timeout: 0ms) ?? { |_| return Ok(()) }
    return Ok(()) when text == null
    let _ = unix.write_fd(2, text)?
  }

  Ok(())
}

proc answered(connection: Connection, frame: protocol.Frame) -> Result[Map[Any]] {
  return Ok(protocol.success(frame.id, {})) when frame.method == "ping"
  let answer = connection.options.answer
  if answer == null or connection.revision == protocol.version {
    return Ok(protocol.failure(frame.id, protocol.method_not_found, f"Method not found: {frame.method}"))
  }

  let reply = answer({method: frame.method, params: frame.params}) ?? {
    return Ok(protocol.failure(frame.id, protocol.internal_error, .message))
  }
  Ok(protocol.success(frame.id, reply))
}

proc take(connection: Connection, text: Str, waiting: Waiting) -> Result[Map[Any]?] {
  let frame = protocol.decode(text)
  match frame.kind {
    protocol.Answered => {
      if frame.id == waiting.id or (frame.id is Null and connection.child == null) { return Ok(frame.body) }
      Ok(null)
    }
    protocol.Told => {
      let notice = waiting.notice
      if notice != null {
        let more = notice({method: frame.method, params: frame.params})?
        return Err(Fault.Canceled("the call was canceled")) unless more
      }

      Ok(null)
    }
    protocol.Asked => {
      tell(connection, answered(connection, frame)?)
      Ok(null)
    }
    protocol.Refused => Err(Fault.Malformed("the server sent a malformed message"))
  }
}

proc await_child(connection: Connection, child: ProcessHandle, patience: Waiting) -> Result[Map[Any]] {
  var waiting = patience
  loop {
    still_waiting(waiting)
    let line = child.read_stdout_line(connection.options.max_message, timeout: slice) ?? { |problem|
      return Err(problem) unless problem is Timeout
      drain(child)
      continue
    }
    if line == null {
      drain(child)
      return Err(Fault.Closed("the server closed its output"))
    }

    let taken = handle(connection, line as Str, waiting)?
    if let reply = taken.reply { return Ok(reply) }
    waiting = taken.waiting
  }
}

proc over_child(connection: Connection, child: ProcessHandle, message: Map[Any], waiting: Waiting) -> Result[Map[Any]] {
  write_child(child, message, waiting)
  let reply = await_child(connection, child, waiting)
  if reply is Err(Fault.Canceled {..}) or reply is Err(Fault.TimedOut {..}) {
    let brief = {...begin(connection.options, "", null)?, quiet: farewell}
    write_child(child, protocol.notification("notifications/cancelled", {requestId: waiting.id}), brief)
  }

  reply
}

proc request_headers(connection: Connection, message: Map[Any]) -> Result[List[url.Header]] {
  let settings = connection.options
  let method = protocol.field(message, "method").require(Str) ?? ""
  var found: List[url.Header] = [
    {name: "Content-Type", value: "application/json"},
    {name: "Accept", value: "application/json, text/event-stream"},
    {name: "User-Agent", value: f"{settings.name}/{settings.version}"},
  ]
  for name in settings.headers.keys() { found += [{name, value: settings.headers.get(name)?}] }
  if method != "initialize" { found += [{name: "MCP-Protocol-Version", value: connection.revision}] }
  if let held = oauth.token(connection.tokens)? { found += [{name: "Authorization", value: f"Bearer {held}"}] }
  if connection.revision != protocol.version {
    let session = connection.state / "session"
    if session.exists() { found += [{name: "Mcp-Session-Id", value: session.read_text()?}] }
    return Ok(found)
  }

  found += [{name: "Mcp-Method", value: method}]
  let params = protocol.object(message, "params")
  if let name = headers.target(method, params) { found += [{name: "Mcp-Name", value: headers.encode(name)}] }
  if method == "tools/call" {
    if let known = recall(connection, protocol.field(params, "name").require()?)? {
      for mirror in headers.mirrors(protocol.object(known, "inputSchema"))? {
        if let value = headers.mirrored(mirror, protocol.object(params, "arguments")) {
          found += [{name: f"Mcp-Param-{mirror.name}", value: headers.encode(value)}]
        }
      }
    }
  }

  Ok(found)
}

pure header(found: List[url.Header], name: Str) -> Str? {
  for item in found {
    return item.value when item.name.lower() == name
  }

  null
}

proc read_body(response: HttpStream, limit: Int, patience: Waiting) -> Result[Str] {
  var waiting = patience
  var parts = []
  var held = 0
  loop {
    still_waiting(waiting)
    let part = response.read(65536, timeout: slice) ?? { |problem|
      return Err(problem) unless problem is Timeout
      continue
    }
    return Ok(bytes.concat(parts) as Str) when part == null
    waiting = hear(waiting)?
    held += part.len()
    return Err(Fault.Malformed("the response exceeds the size limit")) when held > limit
    parts += [part]
  }
}

type Streamed = {reply: Map[Any]?, reader: sse.Reader, waiting: Waiting}

proc follow(
  connection: Connection,
  response: HttpStream,
  from: sse.Reader,
  patience: Waiting,
  beside: List[HttpStream] = [],
) -> Result[Streamed] {
  var waiting = patience
  var reader = from
  var aside = sse.Reader()
  loop {
    still_waiting(waiting)
    for stream_ in beside {
      let part = stream_.read(65536, timeout: 0ms) ?? { |_| null }
      if part != null {
        waiting = hear(waiting)?
        let fed = sse.feed(aside, part, connection.options.max_message)?
        aside = fed.reader
        for text in fed.messages { waiting = handle(connection, text, waiting)?.waiting }
      }
    }

    let part = response.read(65536, timeout: if beside.is_empty() { slice } else { short_slice }) ?? { |problem|
      continue when problem is Timeout
      return Ok({reply: null, reader: {...reader, pending: [], held: 0, data: []}, waiting})
    }
    if part == null { return Ok({reply: null, reader: {...reader, pending: [], held: 0, data: []}, waiting}) }
    waiting = hear(waiting)?
    let fed = sse.feed(reader, part, connection.options.max_message)?
    reader = fed.reader
    for text in fed.messages {
      let taken = handle(connection, text, waiting)?
      if let reply = taken.reply { return Ok({reply, reader, waiting}) }
      waiting = taken.waiting
    }
  }
}

# An older server may send its questions on the session's own stream rather
# than on the one that carries the answer. It allows one such stream, and
# answers 409 until it notices that the previous one is gone.
proc session_stream(connection: Connection, waiting: Waiting) -> Result[List[HttpStream]] {
  let answer = connection.options.answer
  let idle = answer == null or waiting.id == ""
  return Ok([]) when idle or ! (connection.state / "session").exists()
  let empty: Map[Any] = {}
  for _ in range(stream_attempts) {
    still_waiting(waiting)
    let response = net.open({
      method: "GET",
      url: connection.url,
      headers: request_headers(connection, empty)?,
      redirects: 0,
      redirect_limit: "return",
      headers_timeout: connection.options.quiet,
    })?
    return Ok([response]) when response.status == 200
    return Ok([]) when response.status != 409
    response.close()
    time.sleep(short_slice)
  }

  Ok([])
}

proc read_stream(
  connection: Connection,
  response: HttpStream,
  waiting: Waiting,
  beside: List[HttpStream],
) -> Result[Map[Any]] {
  var streamed = follow(connection, response, sse.Reader(), waiting, beside:)?
  loop {
    if let reply = streamed.reply { return Ok(reply) }
    let reader = streamed.reader
    let last_id = reader.last_id
    if connection.revision == protocol.version or last_id == null {
      return Err(Fault.Closed("the server ended the stream without an answer"))
    }

    let pause = if reader.retry_ms * 1ms > shortest_retry { reader.retry_ms * 1ms } else { shortest_retry }
    let quiet = waiting.quiet
    if quiet != null and pause > quiet { return Err(Fault.TimedOut("the server asks to wait longer than allowed")) }
    time.sleep(pause)
    let empty: Map[Any] = {}
    let again = net.open({
      method: "GET",
      url: connection.url,
      headers: request_headers(connection, empty)? + [{name: "Last-Event-ID", value: last_id}],
      redirects: 0,
      redirect_limit: "return",
      headers_timeout: connection.options.quiet,
    })?
    if again.status != 200 { return Err(Fault.Closed("the server did not resume the stream")) }
    streamed = follow(connection, again, reader, hear(streamed.waiting)?, beside:)?
  }
}

# A request sent to a session the server has forgotten starts a new one. The
# request that opens a session does not, so a broken server cannot cause a loop.
pure renewable(message: Map[Any]) -> Bool {
  "id" in message and "method" in message and protocol.field(message, "method") != "logging/setLevel"
}

proc over_http(connection: Connection, message: Map[Any], patience: Waiting, again = false) -> Result[Map[Any]] {
  let settings = connection.options
  let session = connection.state / "session"
  let in_session = session.exists()
  var waiting = patience
  let beside = session_stream(connection, waiting)?
  for attempt in range(4) {
    let used = oauth.token(connection.tokens)?
    let response = net.open({
      method: "POST",
      url: connection.url,
      headers: request_headers(connection, message)?,
      body: bytes.from_text(json.encode(message)?),
      redirects: 0,
      redirect_limit: "return",
      headers_timeout: settings.quiet,
    })?
    waiting = hear(waiting)?
    let status = response.status
    let login = settings.login
    if status == 401 or status == 403 {
      let refused = oauth.challenge(response.headers)
      let scoped = (refused.get("error") ?? "") == "insufficient_scope"
      if login != null and attempt < 3 and (status == 401 or scoped) {
        response.close()
        oauth.authorize(login, connection.url, connection.tokens, refused, used, attempt == 0)
        waiting = renewed(waiting)?
        continue
      }
    }

    if status == 404 and in_session and ! again and renewable(message) {
      response.close()
      session.remove()
      let _ = open_session(connection)?
      return over_http(connection, message, renewed(waiting)?, again: true)
    }

    if protocol.field(message, "method") == "initialize" {
      if let opened = header(response.headers, "mcp-session-id") { link.publish(session, opened) }
    }

    let kind = (header(response.headers, "content-type") ?? "").lower()
    if status == 200 and kind.starts_with("text/event-stream") {
      return read_stream(connection, response, waiting, beside)
    }

    let text = read_body(response, settings.max_message, waiting)?
    return Ok({}) when status in [202, 204]
    if kind.starts_with("application/json") {
      let frame = protocol.decode(text)
      if frame.kind == .Answered and (status == 200 or "error" in frame.body) { return Ok(frame.body) }
    }

    return Err(Fault.Status(code: status, message: f"the server answered HTTP {status}"))
  }

  Err(Fault.Status(code: 403, message: "the server keeps refusing this authorization"))
}

proc exchange(connection: Connection, message: Map[Any], waiting: Waiting) -> Result[Map[Any]] {
  let child = connection.child
  return over_child(connection, child, message, waiting) when child != null
  over_http(connection, message, waiting)
}

proc tell(connection: Connection, message: Map[Any]) {
  let waiting = begin(connection.options, "", null)?
  if let child = connection.child { return write_child(child, message, waiting) }
  let _ = over_http(connection, message, waiting)?
  Ok(())
}

proc begin(settings: Options, id: Str, notice: Listener?) -> Result[Waiting] {
  let now = time.monotonic()?
  Ok({id, notice, quiet: settings.quiet, longest: settings.longest, started: now, heard: now})
}

proc renewed(waiting: Waiting) -> Result[Waiting] {
  let now = time.monotonic()?
  Ok({...waiting, started: now, heard: now})
}

pure envelope(connection: Connection, id: Str, method: Str, params: Map[Any], notice: Listener?) -> Map[Any] {
  let settings = connection.options
  var sent = params
  if notice != null {
    sent = sent.set("_meta", protocol.object(sent, "_meta").set("progressToken", id))
  }

  if connection.revision == protocol.version {
    sent = protocol.with_metadata(sent, described(settings), settings.capabilities)
    let level = settings.log_level
    if level != null { sent = sent.set("_meta", protocol.object(sent, "_meta").set(protocol.log_key, level)) }
  }

  {jsonrpc: "2.0", id, method, params: sent}
}

pure fault(reply: Map[Any]) -> Error {
  let problem = protocol.object(reply, "error")
  Fault.Replied(
    code: protocol.field(problem, "code").require(Int) ?? protocol.internal_error,
    data: protocol.field(problem, "data"),
    message: protocol.field(problem, "message").require(Str) ?? "the server reported an error",
  )
}

proc once(connection: Connection, method: Str, params: Map[Any], notice: Listener?) -> Result[Map[Any]] {
  let id = fresh_id()?
  exchange(connection, envelope(connection, id, method, params, notice), begin(connection.options, id, notice)?)
}

## Send one request and return its result, answering the server's questions on
## the way. Every other call is built on this one.
export proc request(
  connection: Connection,
  method: Str,
  params: Map[Any] = {},
  notice: Listener? = null,
) -> Result[Map[Any], Error] {
  var current = params
  var listed = false
  for _ in range(max_rounds) {
    let reply = once(connection, method, current, notice)?
    if "error" in reply {
      let code = protocol.field(protocol.object(reply, "error"), "code")
      if code == protocol.header_mismatch and method == "tools/call" and ! listed {
        listed = true
        let _ = tools(connection)?
        continue
      }

      return Err(fault(reply))
    }

    let result = protocol.object(reply, "result")
    let kind = result.get("resultType") ?? "complete"
    return Ok(result) when kind == "complete" or connection.revision != protocol.version
    if kind != "input_required" { return Err(Fault.Malformed("the server sent an unknown kind of result")) }
    let questions = protocol.object(result, "inputRequests")
    var answers: Map[Any] = {}
    let answer = connection.options.answer
    for key in questions.keys() {
      guard answer != null else { return Err(Fault.Malformed("the server asked a question nobody answers")) }
      answers[key] = answer(protocol.object(questions, key))?
    }

    current = if answers.is_empty() { params } else { params.set("inputResponses", answers) }
    if "requestState" in result { current = current.set("requestState", result.get("requestState")?) }
  }

  Err(Fault.Malformed("the server asked for input too many times"))
}

proc open_session(connection: Connection) -> Result[Connection] {
  let settings = connection.options
  let old = {...connection, revision: legacy.version}
  let reply = once(
    old,
    "initialize",
    {protocolVersion: legacy.version, capabilities: settings.capabilities, clientInfo: described(settings)},
    null,
  )?
  return Err(fault(reply)) when "error" in reply
  let result = protocol.object(reply, "result")
  let chosen = protocol.field(result, "protocolVersion").require(Str) ?? "unknown"
  if chosen != legacy.version and chosen not in legacy.older {
    return Err(Fault.Malformed(f"the server speaks only revision {chosen}"))
  }
  let opened = {...old, revision: chosen, server: result}
  tell(opened, {jsonrpc: "2.0", method: "notifications/initialized"})
  let level = settings.log_level
  if level != null and "logging" in protocol.object(result, "capabilities") {
    let _ = request(opened, "logging/setLevel", {level})?
  }

  Ok(opened)
}

proc negotiate(connection: Connection) -> Result[Connection] {
  let pinned = connection.options.revision
  if let chosen = pinned {
    return open_session(connection) when chosen == legacy.version or chosen in legacy.older
    return Err(Fault.Malformed(f"revision {chosen} is not supported")) when chosen != protocol.version
  }

  let empty: Map[Any] = {}
  for _ in range(2) {
    let reply = once(connection, "server/discover", empty, null) ?? { |problem|
      if pinned == null and (problem is Fault.Status or problem is Fault.TimedOut) { return open_session(connection) }
      return Err(problem)
    }
    if "result" in reply {
      let result = protocol.object(reply, "result")
      let spoken = protocol.field(result, "supportedVersions").require(List[Str]) ?? []
      return Ok({...connection, server: result}) when protocol.version in spoken
      return open_session(connection) when pinned == null and (spoken.is_empty() or legacy.version in spoken)
      return Err(Fault.Malformed(f"the server speaks only {spoken.join(", ")}"))
    }

    let problem = protocol.object(reply, "error")
    let spoken = protocol.field(protocol.object(problem, "data"), "supported").require(List[Str]) ?? []
    continue when protocol.field(problem, "code") == protocol.unsupported_version and protocol.version in spoken
    return open_session(connection) when pinned == null
    return Err(fault(reply))
  }

  Err(Fault.Malformed("the server refuses the revision it supports"))
}

proc prepare(settings: Options, child: ProcessHandle?, address: Str) -> Result[Connection] {
  let empty: Map[Any] = {}
  let root = fs.tempdir()?
  let state = root.host_path()?
  let kept = settings.state
  let tokens = if kept == null { state } else { kept / hash.sha256(bytes.from_text(address)).hex() }
  if kept != null {
    tokens.mkdir()
    kept.chmod(0o700)
    tokens.chmod(0o700)
  }

  negotiate({options: settings, revision: protocol.version, server: empty, state, tokens, root, child, url: address})
}

## Start a server as a child process and connect to it. The child's standard
## error passes through to this process.
export proc start(command: List[Str], options: Options) -> Result[Connection, Error] {
  return Err(error.failure("the server command is empty")) when command.is_empty()
  let child = process.spawn_duplex(process.command_argv(command[0], command), lifetime)?
  prepare(options, child, "")
}

## Connect to a Streamable HTTP endpoint.
export proc connect(address: Str, options: Options) -> Result[Connection, Error] {
  let target = url.parse(address)?
  if (options.login != null or ! options.headers.is_empty()) and ! url.private(target) {
    return Err(error.failure("credentials are sent only over HTTPS or loopback"))
  }

  prepare(options, null, address)
}

## End a connection and whatever it started.
export proc close(connection: Connection) -> Result[Unit, Error] {
  if let child = connection.child {
    let _ = child.close_stdin()
    let started = time.monotonic()?
    while elapsed(started, time.monotonic()?) < 2s {
      let rest = child.read_stdout(65536, timeout: slice) ?? { |problem|
        break unless problem is Timeout
        drain(child)
        continue
      }
      break when rest == null
    }

    drain(child)
    child.cancel()
  } else if (connection.state / "session").exists() {
    let empty: Map[Any] = {}
    let _ = net.request({
      method: "DELETE",
      url: connection.url,
      headers: request_headers(connection, empty)?,
      redirects: 0,
      redirect_limit: "return",
      timeout: 5s,
    })
    (connection.state / "session").remove()
  }

  connection.root.close()
}

proc listing(connection: Connection, method: Str, member: Str) -> Result[List[Map[Any]]] {
  var found = []
  var params: Map[Any] = {}
  for _ in range(max_pages) {
    let page = request(connection, method, params)?
    found += page.get(member)?.require(List[Map[Any]])?
    let cursor = protocol.field(page, "nextCursor")
    return Ok(found) when cursor is Null
    if cursor == protocol.field(params, "cursor") { return Err(Fault.Malformed("the server repeats a page")) }
    params = {cursor}
  }

  Err(Fault.Malformed("the server has too many pages"))
}

pure memory(connection: Connection, name: Str) -> Path {
  connection.state / f"tool-{hash.sha256(bytes.from_text(name)).hex()}"
}

proc recall(connection: Connection, name: Str) -> Result[Map[Any]?] {
  let kept = memory(connection, name)
  return Ok(null) unless kept.exists()
  Ok(json.read(kept)?.require(Map[Any])?)
}

## Every tool the server offers. Over HTTP a tool whose header annotations are
## invalid is left out. Listed tools have their structured results checked.
export proc tools(connection: Connection) -> Result[List[Map[Any]], Error] {
  let kept: List[Map[Any]] = collect {
    for tool in listing(connection, "tools/list", "tools")? {
      let name = tool.get("name")?.require(Str)?
      if connection.child == null and headers.mirrors(protocol.object(tool, "inputSchema")) is Err(_) { continue }
      link.publish(memory(connection, name), json.encode(tool)?)
      yield tool
    }
  }

  Ok(kept)
}

## Every resource the server lists.
export proc resources(connection: Connection) -> Result[List[Map[Any]], Error] {
  listing(connection, "resources/list", "resources")
}

## Every resource template the server lists.
export proc templates(connection: Connection) -> Result[List[Map[Any]], Error] {
  listing(connection, "resources/templates/list", "resourceTemplates")
}

## Every prompt the server lists.
export proc prompts(connection: Connection) -> Result[List[Map[Any]], Error] {
  listing(connection, "prompts/list", "prompts")
}

## Call a tool. A tool's own failure is a result with `isError`, not an error.
export proc call(
  connection: Connection,
  name: Str,
  arguments: Map[Any] = {},
  notice: Listener? = null,
) -> Result[Map[Any], Error] {
  let result = request(connection, "tools/call", {name, arguments}, notice)?
  let known = recall(connection, name)?
  if known != null and "outputSchema" in known and protocol.field(result, "isError") != true {
    if "structuredContent" not in result { return Err(Fault.Malformed(f"{name} returned no structured content")) }
    let checked = schema.check(protocol.object(known, "outputSchema"))?
    let broken = schema.violations(checked, result.get("structuredContent")?)?
    if ! broken.is_empty() { return Err(Fault.Malformed(f"{name} broke its output schema: {broken[0]}")) }
  }

  Ok(result)
}

## Read one resource.
export proc read(connection: Connection, uri: Str) -> Result[List[Map[Any]], Error] {
  Ok(request(connection, "resources/read", {uri})?.get("contents")?.require()?)
}

## Fill in one prompt.
export proc prompt(connection: Connection, name: Str, arguments: Map[Str] = {}) -> Result[Map[Any], Error] {
  request(connection, "prompts/get", {name, arguments})
}

## Ask for completions of one argument. `reference` names a prompt or template.
export proc complete(
  connection: Connection,
  reference: Map[Any],
  argument: Str,
  value: Str,
  context: Map[Str] = {},
) -> Result[List[Str], Error] {
  var params: Map[Any] = {ref: reference, argument: {name: argument, value}}
  if ! context.is_empty() { params["context"] = {arguments: context} }
  let reply = request(connection, "completion/complete", params)?
  Ok(protocol.object(reply, "completion").get("values")?.require()?)
}

## Receive change notifications until `notice` returns false or the server ends
## the stream. `wanted` has the members of a subscriptions/listen filter.
export proc listen(connection: Connection, wanted: Map[Any], notice: Listener) -> Result[Unit, Error] {
  let id = fresh_id()?
  let waiting = {...begin(connection.options, id, notice)?, quiet: null}
  let ended = if connection.revision == protocol.version {
    exchange(connection, envelope(connection, id, "subscriptions/listen", {notifications: wanted}, null), waiting)
  } else {
    for uri in protocol.field(wanted, "resourceSubscriptions").require(List[Str]) ?? [] {
      let _ = request(connection, "resources/subscribe", {uri})?
    }

    listen_session(connection, waiting)
  }
  match ended {
    Ok(reply) => if "error" in reply { Err(fault(reply)) } else { Ok(()) }
    Err(Fault.Canceled {..}) => Ok(())
    Err(problem) => Err(problem)
  }
}

proc listen_session(connection: Connection, waiting: Waiting) -> Result[Map[Any]] {
  let child = connection.child
  return await_child(connection, child, waiting) when child != null
  let empty: Map[Any] = {}
  let response = net.open({
    method: "GET",
    url: connection.url,
    headers: request_headers(connection, empty)?,
    redirects: 0,
    redirect_limit: "return",
  })?
  if response.status != 200 {
    return Err(Fault.Status(code: response.status, message: "the server has no event stream"))
  }

  let ended = follow(connection, response, sse.Reader(), waiting)?
  Ok(ended.reply ?? empty)
}

## Accept a form elicitation with `content`, filling gaps from the defaults in
## the requested schema.
export pure accept(request: Map[Any], content: Map[Any] = {}) -> Map[Any] {
  let form = protocol.object(protocol.object(protocol.object(request, "params"), "requestedSchema"), "properties")
  var filled = content
  for name in form.keys() {
    let field = protocol.object(form, name)
    if name not in filled and "default" in field { filled[name] = protocol.field(field, "default") }
  }

  {action: "accept", content: filled}
}
