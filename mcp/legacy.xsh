##! Serve 2025-11-25 clients with handlers written for the current revision.
##!
##! The client side of the same adapter (`client.xsh` `open_session`) also accepts servers that
##! announce an older revision in `older` (2025-06-18).
##!
##! The older protocol keeps a session and lets a server call its client while a
##! request is running. A session lives in one private directory, and a handler
##! that asks for input has its questions sent as such calls. Nothing here is
##! used for a modern request.

use bytes
use fs
use hash
use json
use mcp
use mcp.dispatch
use mcp.link
use mcp.protocol
use time

## The one older revision this adapter speaks.
export const version = "2025-11-25"

## Older revisions a server may still announce; the client's legacy path accepts them
## because initialize, tools/list and tools/call frame the same way. The usr agent-mail
## server announces 2025-06-18.
export const older = ["2025-06-18"]

const not_found = -32002
const max_rounds = 8
const answer_interval = 10ms
const watch_interval = 200ms
const only_modern = ["resultType", "ttlMs", "cacheScope"]

type Client = {capabilities: Map[Any]}

## True for a request only this revision defines.
export pure opens(frame: protocol.Frame) -> Bool {
  frame.method == "initialize" and "protocolVersion" in frame.params
}

## Start a session in an empty directory and answer `initialize`.
export proc open(registry: dispatch.Registry, session: Path, request: protocol.Frame) -> Result[Map[Any], Error] {
  let capabilities = protocol.object(request.params, "capabilities")
  (session / "answers").mkdir()
  (session / "subscriptions").mkdir()
  (session / "client").write(json.encode({capabilities})?)
  var result: Map[Any] = {
    protocolVersion: version,
    capabilities: registry.offered,
    serverInfo: registry.server_info,
  }
  let instructions = registry.server.instructions
  if instructions != null { result["instructions"] = instructions }
  Ok(protocol.success(request.id, result))
}

pure answer_path(session: Path, id: Any) -> Result[Path] {
  Ok(session / "answers" / hash.sha256(bytes.from_text(json.encode(id)?)).hex())
}

## Hand the client's answer to the call waiting for it. Unasked answers are dropped.
export proc deliver(session: Path, frame: protocol.Frame) -> Result[Unit, Error] {
  let waiting = answer_path(session, frame.id)?
  return Ok(()) unless waiting.exists()
  link.publish(waiting, json.encode(frame.body)?)
}

## The file that exists while a call of this session is wanted.
export pure call_path(session: Path, id: Any) -> Result[Path, Error] {
  Ok(session / f"call-{hash.sha256(bytes.from_text(json.encode(id)?)).hex()}")
}

proc ask(session: Path, id: Str, request: Map[Any], to: link.Link) -> Result[Map[Any]] {
  let waiting = answer_path(session, id)?
  waiting.write("")
  defer { waiting.remove() }
  link.send(to, request.set("jsonrpc", "2.0").set("id", id))
  loop {
    let arrived = waiting.read_text()?
    if arrived != "" {
      let envelope = json.decode(arrived)?.require(Map[Any])?
      if "error" in envelope {
        let problem = protocol.object(envelope, "error")
        return Err(error.failure(protocol.field(problem, "message").require(Str) ?? "the client refused the request"))
      }

      return Ok(protocol.object(envelope, "result"))
    }

    return Err(error.failure("the call was canceled")) when link.canceled(to)
    time.sleep(answer_interval)
  }
}

pure translated(reply: Map[Any]) -> Map[Any] {
  if "error" in reply {
    let problem = protocol.object(reply, "error")
    if protocol.field(problem, "code") == protocol.invalid_params and "uri" in protocol.object(problem, "data") {
      return reply.set("error", problem.set("code", not_found))
    }

    if protocol.field(problem, "code") == protocol.missing_capability {
      return reply.set("error", problem.set("code", protocol.invalid_request))
    }

    return reply
  }

  var result = protocol.object(reply, "result")
  for key in only_modern { result = result.remove(key) }
  let meta = protocol.object(result, "_meta").remove(protocol.server_key)
  result = if meta.is_empty() { result.remove("_meta") } else { result.set("_meta", meta) }
  reply.set("result", result)
}

proc run_rounds(
  registry: dispatch.Registry,
  session: Path,
  request: protocol.Frame,
  to: link.Link,
  principal: Map[Any]?,
) -> Result[Map[Any]] {
  var current = request
  for round in range(max_rounds) {
    let reply = dispatch.answer(registry, current, to, principal:)?
    let result = protocol.object(reply, "result")
    if protocol.field(result, "resultType") != "input_required" { return Ok(translated(reply)) }
    let requests = protocol.object(result, "inputRequests")
    var answers: Map[Any] = {}
    for key in requests.keys() {
      let id = json.encode([request.id, round, key])?
      answers[key] = ask(session, id, protocol.object(requests, key), to) ?? {
        return Ok(protocol.failure(request.id, protocol.internal_error, .message))
      }
    }

    var params = current.params.set("inputResponses", answers)
    params = if "requestState" in result {
      params.set("requestState", protocol.field(result, "requestState"))
    } else {
      params.remove("requestState")
    }

    current = {...current, params: params}
  }

  Ok(protocol.failure(request.id, protocol.internal_error, "The call asked for input too many times"))
}

proc subscription(session: Path, request: protocol.Frame) -> Result[Map[Any]] {
  let uri = protocol.field(request.params, "uri").require(Str) ?? { |_|
    return Ok(protocol.failure(request.id, protocol.invalid_params, "Missing uri"))
  }
  let entry = session / "subscriptions" / hash.sha256(bytes.from_text(uri)).hex()
  if request.method == "resources/subscribe" { entry.write(uri) } else { entry.remove() }
  Ok(protocol.success(request.id, {}))
}

## Answer one request of an open session.
export proc answer(
  registry: dispatch.Registry,
  session: Path,
  request: protocol.Frame,
  to: link.Link,
  principal: Map[Any]? = null,
) -> Result[Map[Any], Error] {
  let offered = registry.offered
  match request.method {
    "ping" => return Ok(protocol.success(request.id, {}))
    "logging/setLevel" => {
      if "logging" in offered {
        let level = protocol.field(request.params, "level").require(mcp.Level) ?? { |_|
          return Ok(protocol.failure(request.id, protocol.invalid_params, "Unknown log level"))
        }
        link.publish(session / "level", f"{level}")
        return Ok(protocol.success(request.id, {}))
      }
    }
    "resources/subscribe" | "resources/unsubscribe" => {
      if registry.server.watch != null and "resources" in offered { return subscription(session, request) }
    }
    "server/discover" | "subscriptions/listen" => return Ok(
      protocol.failure(request.id, protocol.method_not_found, f"Method not found: {request.method}"),
    )
    else => ()
  }

  let client = json.read(session / "client")?.require(Client)?
  var meta = protocol.object(request.params, "_meta").set(protocol.capabilities_key, client.capabilities)
  meta[protocol.version_key] = protocol.version
  let level = session / "level"
  if level.exists() { meta[protocol.log_key] = level.read_text()? }
  run_rounds(registry, session, {...request, params: request.params.set("_meta", meta)}, to, principal)
}

proc relay(registry: dispatch.Registry, session: Path, to: link.Link, watch: mcp.Watcher) {
  var current = watch("")?
  let empty: Map[Any] = {}
  while ! link.canceled(to) {
    time.sleep(watch_interval)
    let next = watch(current.cursor)?
    let offered = registry.offered
    let changes: Map[Bool] = {tools: next.tools, prompts: next.prompts, resources: next.resources}
    for kind in changes.keys() {
      if changes.get(kind) and kind in offered {
        link.send(to, protocol.notification(f"notifications/{kind}/list_changed", empty))
      }
    }

    for uri in next.updated {
      let entry = session / "subscriptions" / hash.sha256(bytes.from_text(uri)).hex()
      if entry.exists() { link.send(to, protocol.notification("notifications/resources/updated", {uri})) }
    }

    current = next
  }

  Ok(())
}

## Relay the server's changes until the link is canceled.
export proc follow(registry: dispatch.Registry, session: Path, to: link.Link) -> Result[Unit, Error] {
  let server = registry.server
  if let watch = server.watch { return relay(registry, session, to, watch) }
  while ! link.canceled(to) { time.sleep(watch_interval) }
  Ok(())
}
