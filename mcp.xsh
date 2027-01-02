##! Declare an MCP server: tools, resources, prompts and the replies they give.
##!
##! A handler is an ordinary `proc`. Its declared effects are what it may touch;
##! protocol work happens outside it. Serve the result with `mcp.stdio` or
##! `mcp.http`.

use json
use mcp.link
use mcp.protocol

## One call as a handler sees it. `name` is the tool or prompt name, or the
## resource URI. Everything here came from the peer and is untrusted.
export type Call = {
  method: Str,
  name: Str,
  args: Map[Any],
  input: Map[Any] = {},
  state: Str? = null,
  meta: Map[Any] = {},
  principal: Map[Any]? = null,
  link: link.Link,
}

## Failures a handler may return to choose the protocol error.
export error Refusal = Invalid | Missing(uri: Str) | NeedsCapability(name: Str)

## The one handler shape. A handler that touches nothing declares no effects.
export type Handler = proc(call: Call) [fs, net, process, env, time, error, io] -> Result[Map[Any], Error]

## What a completion handler is asked to finish.
export type Completing = {argument: Str, value: Str, context: Map[Any]}

## Offers completions, best first. At most 100 are sent.
export type Completer = proc(ask: Completing) [fs, net, process, env, time, error, io] -> Result[List[Str], Error]

## One callable tool. Build it with `tool`.
export type Tool = {
  name: Str,
  description: Str,
  handler: Handler,
  input: Map[Any],
  output: Map[Any]?,
  more: Map[Any],
  scope: Str?,
}

## A tool. `input` and `output` are JSON Schemas; arguments that break the
## input schema never reach the handler. Here and below, `more` adds descriptor
## members such as title, annotations, icons or _meta. A tool with a `scope`
## exists only for a principal whose `scopes` hold it.
export pure tool(
  name: Str,
  description: Str,
  handler: Handler,
  input: Map[Any] = {type: "object"},
  output: Map[Any]? = null,
  more: Map[Any] = {},
  scope: Str? = null,
) -> Tool {
  {name, description, handler, input, output, more, scope}
}

## One resource at a fixed URI. Build it with `resource`.
export type Resource = {uri: Str, name: Str, handler: Handler, more: Map[Any]}

## A readable resource.
export pure resource(uri: Str, name: Str, handler: Handler, more: Map[Any] = {}) -> Resource {
  {uri, name, handler, more}
}

## A family of resources. Build it with `resource_template`.
export type Template = {uri: Str, name: Str, handler: Handler, complete: Completer?, more: Map[Any]}

## Resources matching an RFC 6570 template of `{name}` and `{+name}`
## expressions. Matched variables arrive decoded in `call.args`.
export pure resource_template(
  uri: Str,
  name: Str,
  handler: Handler,
  complete: Completer? = null,
  more: Map[Any] = {},
) -> Template {
  {uri, name, handler, complete, more}
}

## One prompt argument.
export type Argument = {name: Str, description: Str = "", required: Bool = false}

## One prompt. Build it with `prompt`.
export type Prompt = {
  name: Str,
  description: Str,
  handler: Handler,
  arguments: List[Argument],
  complete: Completer?,
  more: Map[Any],
}

## A prompt a user can pick.
export pure prompt(
  name: Str,
  description: Str,
  handler: Handler,
  arguments: List[Argument] = [],
  complete: Completer? = null,
  more: Map[Any] = {},
) -> Prompt {
  {name, description, handler, arguments, complete, more}
}

## What changed since a cursor. The application chooses the cursor's meaning.
export type Changes = {
  cursor: Str,
  tools: Bool = false,
  prompts: Bool = false,
  resources: Bool = false,
  updated: List[Str] = [],
}

## Reports changes since a cursor; an empty cursor asks for the current one.
export type Watcher = proc(since: Str) [fs, net, process, env, time, error, io] -> Result[Changes, Error]

## Everything one server offers. Build it with `server`.
export type Server = {
  name: Str,
  version: Str,
  instructions: Str?,
  tools: List[Tool],
  resources: List[Resource],
  templates: List[Template],
  prompts: List[Prompt],
  watch: Watcher?,
  ttl_ms: Int,
  shared: Bool,
  page_size: Int,
  logs: Bool,
  more: Map[Any],
}

## A server. Clients may cache lists and resources for `ttl_ms`, and across
## users only when `shared`. Set `logs` when handlers log.
export pure server(
  name: Str,
  version: Str,
  instructions: Str? = null,
  tools: List[Tool] = [],
  resources: List[Resource] = [],
  templates: List[Template] = [],
  prompts: List[Prompt] = [],
  watch: Watcher? = null,
  ttl_ms = 0,
  shared = false,
  page_size = 100,
  logs = false,
  more: Map[Any] = {},
) -> Server {
  {
    name,
    version,
    instructions,
    tools,
    resources,
    templates,
    prompts,
    watch,
    ttl_ms,
    shared,
    page_size,
    logs,
    more,
  }
}

## Text content.
export pure text_block(text: Str) -> Map[Any] {
  {type: "text", text}
}

## Image content.
export pure image_block(data: Bytes, mime: Str) -> Map[Any] {
  {type: "image", data: data.base64(), mimeType: mime}
}

## Audio content.
export pure audio_block(data: Bytes, mime: Str) -> Map[Any] {
  {type: "audio", data: data.base64(), mimeType: mime}
}

## A link to a resource the client may read.
export pure link_block(uri: Str, name: Str) -> Map[Any] {
  {type: "resource_link", uri, name}
}

## A resource embedded in a reply.
export pure resource_block(contents: Map[Any]) -> Map[Any] {
  {type: "resource", resource: contents}
}

## The text of one resource.
export pure text_contents(uri: Str, text: Str, mime = "text/plain") -> Map[Any] {
  {uri, mimeType: mime, text}
}

## The bytes of one resource.
export pure blob_contents(uri: Str, data: Bytes, mime = "application/octet-stream") -> Map[Any] {
  {uri, mimeType: mime, blob: data.base64()}
}

## A tool reply made of content blocks.
export pure content(blocks: List[Map[Any]]) -> Map[Any] {
  {content: blocks, isError: false}
}

## A tool reply of one text block.
export pure text(value: Str) -> Map[Any] {
  {content: [{type: "text", text: value}], isError: false}
}

## A tool reply carrying a typed value, with its JSON text for older clients.
export pure structured(value: Any) -> Result[Map[Any], Error] {
  Ok(content([text_block(json.encode(value)?)]).set("structuredContent", value))
}

## A tool reply that tells the model the operation failed.
export pure failed(reason: Str) -> Map[Any] {
  {content: [text_block(reason)], isError: true}
}

## A resource reply.
export pure contents(parts: List[Map[Any]]) -> Map[Any] {
  {contents: parts}
}

## Who a prompt message speaks for.
export enum Role: Str { FromUser = "user", FromAssistant = "assistant" }

## One prompt message.
export pure message(role: Role, block: Map[Any]) -> Map[Any] {
  {role, content: block}
}

## A prompt reply.
export pure messages(entries: List[Map[Any]]) -> Map[Any] {
  {messages: entries}
}

## Ask the client for input. It calls again with the answers in `call.input`
## and the same state, sealed against tampering, in `call.state`.
export pure ask(requests: Map[Map[Any]], state: Str? = null) -> Map[Any] {
  var reply: Map[Any] = {resultType: "input_required"}
  if ! requests.is_empty() { reply["inputRequests"] = requests }
  if let kept = state { reply["requestState"] = kept }
  reply
}

## Ask the user to fill a form described by a flat object schema.
export pure elicit(message: Str, requested: Map[Any]) -> Map[Any] {
  {method: "elicitation/create", params: {mode: "form", message, requestedSchema: requested}}
}

## Ask the user to open a URL, for input that must not pass through the client.
export pure elicit_url(message: Str, url: Str, id: Str) -> Map[Any] {
  {method: "elicitation/create", params: {mode: "url", message, url, elicitationId: id}}
}

## Ask the client's model for a completion.
export pure sample(params: Map[Any]) -> Map[Any] {
  {method: "sampling/createMessage", params}
}

## Ask which roots the client exposes.
export pure roots() -> Map[Any] {
  {method: "roots/list", params: {}}
}

## The capabilities the client declared on this request.
export pure capabilities(call: Call) -> Map[Any] {
  protocol.object(call.meta, protocol.capabilities_key)
}

## Refuse the call unless the client declared a capability.
export pure need(call: Call, name: Str) -> Result[Unit, Error] {
  return Ok(()) when name in capabilities(call)
  Err(Refusal.NeedsCapability(name:))
}

## Report progress when the caller asked for it. Values must increase.
export proc progress(call: Call, done: Float, total: Float? = null, note: Str? = null) -> Result[Unit, Error] {
  return Ok(()) unless "progressToken" in call.meta
  var params: Map[Any] = {progressToken: protocol.field(call.meta, "progressToken"), progress: done}
  if let goal = total { params["total"] = goal }
  if let detail = note { params["message"] = detail }
  link.send(call.link, protocol.notification("notifications/progress", params))
}

## RFC 5424 severities.
export enum Level: Str {
    Debug = "debug",
    Info = "info",
    Notice = "notice",
    Warning = "warning",
    Failure = "error",
    Critical = "critical",
    Alert = "alert",
    Emergency = "emergency",
}

pure severity(level: Level) -> Int {
  match level {
    Debug => 0
    Info => 1
    Notice => 2
    Warning => 3
    Failure => 4
    Critical => 5
    Alert => 6
    Emergency => 7
  }
}

## Send a log message when the caller asked for this severity.
export proc log(call: Call, level: Level, data: Any) -> Result[Unit, Error] {
  let wanted = protocol.field(call.meta, protocol.log_key).require(Level) ?? { |_| return Ok(()) }
  return Ok(()) when severity(level) < severity(wanted)
  link.send(call.link, protocol.notification("notifications/message", {level, data}))
}

## True once the caller no longer wants the reply. Long handlers should poll it.
export proc canceled(call: Call) -> Result[Bool, Error] {
  link.canceled(call.link)
}
