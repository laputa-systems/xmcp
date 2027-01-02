##! One transport-independent path from an admitted request to its reply.

use json
use mcp
use mcp.headers
use mcp.link
use mcp.protocol
use mcp.schema
use mcp.seal
use mcp.uri_template
use time

type TemplateEntry = {template: mcp.Template, parts: List[uri_template.Part]}

## A server whose registrations have been checked once.
export type Registry = {
  server: mcp.Server,
  key: Bytes,
  inputs: Map[schema.Checked],
  outputs: Map[schema.Checked],
  mirrors: Map[List[headers.Mirror]],
  tools: Map[mcp.Tool],
  offered: Map[Any],
  server_info: Map[Any],
  templates: List[TemplateEntry],
  listed_tools: List[Map[Any]],
  listed_resources: List[Map[Any]],
  listed_templates: List[Map[Any]],
  listed_prompts: List[Map[Any]],
}

const watch_interval = 200ms

pure joined(base: Map[Any], more: Map[Any]) -> Map[Any] {
  var out = more
  for {key, value} in base { out[key] = value }
  out
}

pure checked(tool: Str, side: Str, declared: Map[Any]) -> Result[schema.Checked] {
  schema.check(declared) ?? {
    return Err(error.failure(f"tool {tool}: {side} schema: {.message}"))
  }
}

## Check every registration. `key` seals request state; instances that share
## it can continue each other's multi-round calls.
export pure prepare(server: mcp.Server, key: Bytes) -> Result[Registry, Error] {
  return Err(error.failure("page_size must be positive")) unless server.page_size > 0
  var inputs: Map[schema.Checked] = {}
  var outputs: Map[schema.Checked] = {}
  var mirrors: Map[List[headers.Mirror]] = {}
  var tools: Map[mcp.Tool] = {}
  let listed_tools: List[Map[Any]] = collect {
    for tool in server.tools {
      guard rx"^[A-Za-z0-9_.-]{1,128}$".matches(tool.name) else {
        return Err(error.failure(f"invalid tool name {tool.name}"))
      }

      return Err(error.failure(f"duplicate tool {tool.name}")) when tool.name in inputs
      if protocol.field(tool.input, "type") != "object" {
        return Err(error.failure(f"tool {tool.name}: the input schema must describe an object"))
      }

      tools[tool.name] = tool
      inputs[tool.name] = checked(tool.name, "input", tool.input)?
      mirrors[tool.name] = headers.mirrors(tool.input)?
      var listed: Map[Any] = {name: tool.name, description: tool.description, inputSchema: tool.input}
      let declared = tool.output
      if declared != null {
        outputs[tool.name] = checked(tool.name, "output", declared)?
        listed["outputSchema"] = declared
      }

      yield joined(listed, tool.more)
    }
  }

  var uris = []
  var listed_resources = []
  for resource in server.resources {
    return Err(error.failure(f"duplicate resource {resource.uri}")) when resource.uri in uris
    uris += [resource.uri]
    listed_resources += [joined({uri: resource.uri, name: resource.name}, resource.more)]
  }

  var templates: List[TemplateEntry] = []
  var listed_templates = []
  for entry in server.templates {
    templates += [TemplateEntry(template: entry, parts: uri_template.parse(entry.uri)?)]
    listed_templates += [joined({uriTemplate: entry.uri, name: entry.name}, entry.more)]
  }

  var names = []
  var listed_prompts = []
  for prompt in server.prompts {
    return Err(error.failure(f"empty or duplicate prompt {prompt.name}")) when prompt.name == "" or prompt.name in names
    names += [prompt.name]
    let arguments = [
      {name: argument.name, description: argument.description, required: argument.required}
      for argument in prompt.arguments
    ]
    listed_prompts += [joined({name: prompt.name, description: prompt.description, arguments}, prompt.more)]
  }

  Ok(
    Registry(
      server:,
      key:,
      inputs:,
      outputs:,
      mirrors:,
      tools:,
      offered: capabilities(server),
      server_info: identity(server),
      templates:,
      listed_tools:,
      listed_resources:,
      listed_templates:,
      listed_prompts:,
    ),
  )
}

## What the server advertises, which is exactly what it answers.
export pure capabilities(server: mcp.Server) -> Map[Any] {
  var found: Map[Any] = {}
  let watched = server.watch != null
  if ! server.tools.is_empty() { found["tools"] = if watched { {listChanged: true} } else { {} } }
  if ! server.prompts.is_empty() { found["prompts"] = if watched { {listChanged: true} } else { {} } }
  if ! server.resources.is_empty() or ! server.templates.is_empty() {
    found["resources"] = if watched { {listChanged: true, subscribe: true} } else { {} }
  }

  var completes = false
  for prompt in server.prompts {
    let completer = prompt.complete
    if completer != null { completes = true }
  }

  for template in server.templates {
    let completer = template.complete
    if completer != null { completes = true }
  }

  if completes { found["completions"] = {} }
  if server.logs { found["logging"] = {} }
  found
}

## Who the server says it is.
export pure identity(server: mcp.Server) -> Map[Any] {
  joined({name: server.name, version: server.version}, server.more)
}

pure complete(registry: Registry, id: Any, body: Map[Any]) -> Map[Any] {
  var result = body
  if "resultType" not in result { result["resultType"] = "complete" }
  let seen: Map[Any] = if "_meta" in body { protocol.object(body, "_meta") } else { {} }
  result["_meta"] = seen.set(protocol.server_key, registry.server_info)
  {jsonrpc: "2.0", id, result}
}

pure cacheable(registry: Registry, body: Map[Any]) -> Map[Any] {
  var out = body
  if "ttlMs" not in out { out["ttlMs"] = registry.server.ttl_ms }
  if "cacheScope" not in out { out["cacheScope"] = if registry.server.shared { "public" } else { "private" } }
  out
}

pure page(registry: Registry, request: protocol.Frame, member: Str, entries: List[Map[Any]]) -> Map[Any] {
  var start = 0
  if "cursor" in request.params {
    let cursor = protocol.field(request.params, "cursor")
    let offset = if let text is Str = cursor {
      if rx"^p[1-9][0-9]{0,8}$".matches(text) { text[1..].parse_int() ?? 0 } else { 0 }
    } else {
      0
    }
    if offset == 0 or offset >= entries.len() {
      return protocol.failure(request.id, protocol.invalid_params, "Invalid cursor")
    }

    start = offset
  }

  let end = start + registry.server.page_size
  var body: Map[Any] = {}
  if end < entries.len() {
    body[member] = entries[start..end]
    body["nextCursor"] = f"p{end}"
  } else {
    body[member] = entries[start..]
  }

  complete(registry, request.id, cacheable(registry, body))
}

pure missing_capability(id: Any, names: List[Str]) -> Map[Any] {
  var required: Map[Any] = {name: {} for name in names}
  protocol.failure(
    id,
    protocol.missing_capability,
    f"This request needs the client capability {names.join(", ")}",
    {requiredCapabilities: required},
  )
}

pure undeclared(call: mcp.Call, requests: Map[Any]) -> List[Str] {
  let declared = mcp.capabilities(call)
  var absent = []
  for key in requests.keys() {
    let request = protocol.object(requests, key)
    let name = match protocol.field(request, "method") {
      "elicitation/create" => "elicitation",
      "sampling/createMessage" => "sampling",
      "roots/list" => "roots",
      else => "unknown",
    }
    let supported = match name {
      "elicitation" => {
        let modes = protocol.object(declared, name)
        let url = protocol.field(protocol.object(request, "params"), "mode") == "url"
        name in declared and (if url { "url" in modes } else { modes.is_empty() or "form" in modes })
      },
      else => name in declared,
    }
    if ! supported and name not in absent { absent += [name] }
  }

  absent
}

pure conclude(
  registry: Registry,
  request: protocol.Frame,
  call: mcp.Call,
  body: Map[Any],
  now: Int,
) -> Result[Map[Any]] {
  guard protocol.field(body, "resultType") == "input_required" else { return Ok(complete(registry, request.id, body)) }
  let absent = undeclared(call, protocol.object(body, "inputRequests"))
  return Ok(missing_capability(request.id, absent)) unless absent.is_empty()
  var reply = body
  if "requestState" in body {
    let state = protocol.field(body, "requestState").require(Str)?
    reply["requestState"] = seal.close(registry.key, binding(request, call.principal)?, state, now)?
  }

  Ok(complete(registry, request.id, reply))
}

## The caller a session or sealed state belongs to. A principal keeps its
## `subject` while its other members, such as scopes, change.
export pure owner(principal: Map[Any]?) -> Result[Str, Error] {
  if principal == null { Ok("") } else { json.encode(principal.get("subject")?) }
}

# State continues one request: the same method and parameters by the same caller.
pure binding(request: protocol.Frame, principal: Map[Any]?) -> Result[Str] {
  var params = request.params
  for key in ["_meta", "inputResponses", "requestState"] { params = params.remove(key) }
  Ok(f"{request.method}\n{json.encode(params)?}\n{owner(principal)?}")
}

pure refusal(id: Any, outcome: Result[Map[Any], Error]) -> Map[Any]? {
  match outcome {
    Err(mcp.Refusal.NeedsCapability {name: name}) => missing_capability(id, [name])
    Err(mcp.Refusal.Missing {uri: uri}) => protocol.failure(id, protocol.invalid_params, "Resource not found", {uri})
    Err(mcp.Refusal.Invalid {..} as problem) => protocol.failure(id, protocol.invalid_params, problem.message)
    else => null
  }
}

pure broken_output(registry: Registry, name: Str, body: Map[Any]) -> Result[List[Str]] {
  return Ok([]) when name not in registry.outputs
  return Ok([]) when protocol.field(body, "isError") == true or protocol.field(body, "resultType") == "input_required"
  return Ok(["value: missing structuredContent"]) when "structuredContent" not in body
  schema.violations(registry.outputs.get(name)?, protocol.field(body, "structuredContent"))
}

pure offered_to(tool: mcp.Tool, principal: Map[Any]?) -> Bool {
  let scope = tool.scope
  return true when scope == null
  let none: Map[Any] = {}
  scope in (protocol.field(principal ?? none, "scopes").require(List[Str]) ?? [])
}

pure tools_for(registry: Registry, principal: Map[Any]?) -> List[Map[Any]] {
  collect {
    for index, listed in registry.listed_tools {
      if offered_to(registry.server.tools[index], principal) { yield listed }
    }
  }
}

proc call_tool(registry: Registry, request: protocol.Frame, call: mcp.Call) -> Result[Map[Any]] {
  guard call.name in registry.tools and offered_to(registry.tools.get(call.name)?, call.principal) else {
    return Ok(protocol.failure(request.id, protocol.invalid_params, f"Unknown tool: {call.name}"))
  }

  let tool = registry.tools.get(call.name)?
  let wrong = schema.violations(registry.inputs.get(call.name)?, call.args)?
  if ! wrong.is_empty() {
    return Ok(complete(registry, request.id, mcp.failed(f"Invalid arguments: {wrong.join("; ")}")))
  }

  let handler = tool.handler
  let outcome = handler(call)
  let body = match outcome {
    Ok(found) => found,
    Err(problem) => {
      if let refused = refusal(request.id, outcome) { return Ok(refused) }
      return Ok(complete(registry, request.id, mcp.failed(problem.message)))
    },
  }
  if call.name in registry.outputs {
    let broken = broken_output(registry, call.name, body)?
    if ! broken.is_empty() {
      let detail = f"Tool {call.name} broke its output schema: {broken.join("; ")}"
      return Ok(protocol.failure(request.id, protocol.internal_error, detail))
    }
  }

  if ! ("resultType" in body and body["resultType"] == "input_required") {
    return Ok(complete(registry, request.id, body))
  }

  conclude(registry, request, call, body, time.now())
}

proc finish(
  registry: Registry,
  request: protocol.Frame,
  call: mcp.Call,
  outcome: Result[Map[Any], Error],
) -> Result[Map[Any]] {
  if let refused = refusal(request.id, outcome) { return Ok(refused) }
  let body = outcome ?? {
    return Ok(protocol.failure(request.id, protocol.internal_error, .message))
  }
  conclude(registry, request, call, body, time.now())
}

pure resource_reply(registry: Registry, outcome: Result[Map[Any], Error]) -> Result[Map[Any], Error] {
  let body = outcome?
  if protocol.field(body, "resultType") == "input_required" { Ok(body) } else { Ok(cacheable(registry, body)) }
}

proc read_resource(registry: Registry, request: protocol.Frame, call: mcp.Call) -> Result[Map[Any]] {
  for resource in registry.server.resources {
    if resource.uri == call.name {
      let handler = resource.handler
      return finish(registry, request, call, resource_reply(registry, handler(call)))
    }
  }

  for entry in registry.templates {
    if let found = uri_template.match_uri(entry.parts, call.name) {
      let handler = entry.template.handler
      let target = {...call, args: found}
      return finish(registry, request, target, resource_reply(registry, handler(target)))
    }
  }

  Ok(protocol.failure(request.id, protocol.invalid_params, "Resource not found", {uri: call.name}))
}

proc get_prompt(registry: Registry, request: protocol.Frame, call: mcp.Call) -> Result[Map[Any]] {
  for prompt in registry.server.prompts {
    if prompt.name == call.name {
      for argument in prompt.arguments {
        if argument.required and argument.name not in call.args {
          return Ok(protocol.failure(request.id, protocol.invalid_params, f"Missing argument: {argument.name}"))
        }
      }

      let handler = prompt.handler
      return finish(registry, request, call, handler(call))
    }
  }

  Ok(protocol.failure(request.id, protocol.invalid_params, f"Unknown prompt: {call.name}"))
}

proc offer(
  registry: Registry,
  request: protocol.Frame,
  known: Bool,
  complete_with: mcp.Completer?,
) -> Result[Map[Any]] {
  guard known else {
    return Ok(protocol.failure(request.id, protocol.invalid_params, "Unknown completion argument"))
  }

  let argument = protocol.object(request.params, "argument")
  let ask = mcp.Completing(
    argument: protocol.field(argument, "name").require()?,
    value: protocol.field(argument, "value").require()?,
    context: protocol.object(protocol.object(request.params, "context"), "arguments"),
  )
  var values = []
  if let completer = complete_with {
    values = completer(ask) ?? {
      return Ok(protocol.failure(request.id, protocol.internal_error, .message))
    }
  }

  let shown = if values.len() > 100 { values[0..100] } else { values }
  let completion: Map[Any] = {values: shown, total: values.len(), hasMore: values.len() > 100}
  Ok(complete(registry, request.id, {completion}))
}

proc complete_argument(registry: Registry, request: protocol.Frame) -> Result[Map[Any]] {
  let reference = protocol.object(request.params, "ref")
  let argument = protocol.object(request.params, "argument")
  let name = protocol.field(argument, "name")
  if ! (name is Str) or ! (protocol.field(argument, "value") is Str) {
    return Ok(protocol.failure(request.id, protocol.invalid_params, "Invalid completion argument"))
  }

  if protocol.field(reference, "type") == "ref/prompt" {
    for prompt in registry.server.prompts {
      if prompt.name == protocol.field(reference, "name") {
        let known = prompt.arguments |> any .name == name
        return offer(registry, request, known, prompt.complete)
      }
    }
  }

  if protocol.field(reference, "type") == "ref/resource" {
    for entry in registry.templates {
      if entry.template.uri == protocol.field(reference, "uri") {
        let known = entry.parts |> any .variable and .text == name
        return offer(registry, request, known, entry.template.complete)
      }
    }
  }

  Ok(protocol.failure(request.id, protocol.invalid_params, "Unknown completion reference"))
}

pure subscribed(filter: Map[Any], changes: mcp.Changes, id: Any) -> List[Map[Any]] {
  var notices = []
  let meta: Map[Any] = {}
  let tagged: Map[Any] = {_meta: meta.set(protocol.subscription_key, id)}
  if changes.tools and protocol.field(filter, "toolsListChanged") == true {
    notices += [protocol.notification("notifications/tools/list_changed", tagged)]
  }

  if changes.prompts and protocol.field(filter, "promptsListChanged") == true {
    notices += [protocol.notification("notifications/prompts/list_changed", tagged)]
  }

  if changes.resources and protocol.field(filter, "resourcesListChanged") == true {
    notices += [protocol.notification("notifications/resources/list_changed", tagged)]
  }

  let wanted = protocol.field(filter, "resourceSubscriptions").require(List[Str]) ?? []
  for uri in changes.updated {
    if uri in wanted { notices += [protocol.notification("notifications/resources/updated", tagged.set("uri", uri))] }
  }

  notices
}

pure honored(offered: Map[Any], filter: Map[Any]) -> Map[Any] {
  var kept: Map[Any] = {}
  for capability in ["tools", "prompts", "resources"] {
    let member = f"{capability}ListChanged"
    if protocol.field(filter, member) == true and capability in offered { kept[member] = true }
  }

  let wanted = protocol.field(filter, "resourceSubscriptions").require(List[Str]) ?? []
  if ! wanted.is_empty() and "resources" in offered { kept["resourceSubscriptions"] = wanted }
  kept
}

proc listen(registry: Registry, request: protocol.Frame, to: link.Link, watch: mcp.Watcher) -> Result[Map[Any]] {
  let requested = protocol.field(request.params, "notifications").require(Map[Any]) ?? { |_|
    return Ok(protocol.failure(request.id, protocol.invalid_params, "notifications must be an object"))
  }
  let filter = honored(registry.offered, requested)
  var current = watch("")?
  let meta: Map[Any] = {}
  let tagged = meta.set(protocol.subscription_key, request.id)
  link.send(
    to,
    protocol.notification("notifications/subscriptions/acknowledged", {_meta: tagged, notifications: filter}),
  )
  while ! link.canceled(to) {
    time.sleep(watch_interval)
    let next = watch(current.cursor)?
    for notice in subscribed(filter, next, request.id) { link.send(to, notice) }
    current = next
  }

  Ok(complete(registry, request.id, {_meta: tagged}))
}

## Answer one request whose metadata was already admitted. A failure nobody
## handled becomes an error reply.
export proc answer(
  registry: Registry,
  request: protocol.Frame,
  to: link.Link,
  principal: Map[Any]? = null,
) -> Result[Map[Any], Error] {
  let reply = route(registry, request, to, principal) ?? {
    return Ok(protocol.failure(request.id, protocol.internal_error, .message))
  }
  Ok(reply)
}

proc route(registry: Registry, request: protocol.Frame, to: link.Link, principal: Map[Any]?) -> Result[Map[Any]] {
  let offered = registry.offered
  let feature = match request.method {
    "tools/list" | "tools/call" => "tools",
    "resources/list" | "resources/read" | "resources/templates/list" => "resources",
    "prompts/list" | "prompts/get" => "prompts",
    "completion/complete" => "completions",
    "server/discover" | "subscriptions/listen" => "",
    else => "none",
  }
  if feature != "" and feature not in offered {
    return Ok(protocol.failure(request.id, protocol.method_not_found, f"Method not found: {request.method}"))
  }

  match request.method {
    "server/discover" => {
      var body: Map[Any] = {supportedVersions: [protocol.version], capabilities: offered}
      let server = registry.server
      if let text = server.instructions { body["instructions"] = text }
      return Ok(complete(registry, request.id, cacheable(registry, body)))
    }
    "tools/list" => return Ok(page(registry, request, "tools", tools_for(registry, principal)))
    "resources/list" => return Ok(page(registry, request, "resources", registry.listed_resources))
    "resources/templates/list" => return Ok(page(registry, request, "resourceTemplates", registry.listed_templates))
    "prompts/list" => return Ok(page(registry, request, "prompts", registry.listed_prompts))
    "completion/complete" => return complete_argument(registry, request)
    "subscriptions/listen" => {
      let server = registry.server
      if let watch = server.watch { return listen(registry, request, to, watch) }
      return Ok(protocol.failure(request.id, protocol.method_not_found, "Method not found: subscriptions/listen"))
    }
    else => ()
  }

  let params = request.params
  let target = if request.method == "resources/read" { "uri" } else { "name" }
  let name = (params.get(target) ?? null).require(Str) ?? { |_|
    return Ok(protocol.failure(request.id, protocol.invalid_params, f"Missing {target}"))
  }
  let none: Map[Any] = {}
  var args: Map[Any] = {}
  if "arguments" in params {
    let raw = params.get("arguments") ?? null
    if ! (raw is Null) {
      args = raw.require(Map[Any]) ?? { |_|
        return Ok(protocol.failure(request.id, protocol.invalid_params, "arguments must be an object"))
      }
    }
  }

  let input = if "inputResponses" in params { protocol.object(params, "inputResponses") } else { none }
  let meta = (params.get("_meta") ?? null).require(Map[Any]) ?? none
  var call = mcp.Call(
    method: request.method,
    name:,
    args:,
    input:,
    meta:,
    principal:,
    link: to,
  )
  if "requestState" in params {
    let sealed = protocol.field(params, "requestState").require(Str) ?? ""
    let state = seal.open(registry.key, binding(request, principal)?, sealed, time.now()) ?? { |_|
      return Ok(protocol.failure(request.id, protocol.invalid_params, "Invalid requestState"))
    }
    call = {...call, state: state}
  }

  match request.method {
    "tools/call" => call_tool(registry, request, call)
    "resources/read" => read_resource(registry, request, call)
    else => get_prompt(registry, request, call)
  }
}
