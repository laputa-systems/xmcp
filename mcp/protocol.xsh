##! Pure JSON-RPC and MCP 2026-07-28 wire processing.

use json

## The revision the modern core speaks.
export const version = "2026-07-28"

## Request metadata: the protocol revision.
export const version_key = "io.modelcontextprotocol/protocolVersion"

## Request metadata: what the client supports.
export const capabilities_key = "io.modelcontextprotocol/clientCapabilities"

## Request metadata: who the client is.
export const client_key = "io.modelcontextprotocol/clientInfo"

## Result metadata: who the server is.
export const server_key = "io.modelcontextprotocol/serverInfo"

## Request metadata: the least severe log level wanted.
export const log_key = "io.modelcontextprotocol/logLevel"

## Notification metadata: the listen request it belongs to.
export const subscription_key = "io.modelcontextprotocol/subscriptionId"

## The frame is not JSON.
export const parse_error = -32700

## The frame is not a JSON-RPC request.
export const invalid_request = -32600

## The method is unknown or not offered.
export const method_not_found = -32601

## The parameters, or what they name, are invalid.
export const invalid_params = -32602

## The server failed.
export const internal_error = -32603

## An HTTP header contradicts the body.
export const header_mismatch = -32020

## The client did not declare a needed capability.
export const missing_capability = -32021

## The server does not speak the requested revision.
export const unsupported_version = -32022

## What one frame turned out to be.
export enum Kind { Asked, Told, Answered, Refused }

## One frame after envelope checks. `body` is the whole envelope of an answer,
## or the reply a refused frame deserves.
export type Frame = {
  kind: Kind,
  id: Any = null,
  method: Str = "",
  params: Map[Any] = {},
  body: Map[Any] = {},
}

pure refused(body: Map[Any]) -> Frame {
  Frame(kind: Refused, body:)
}

## Read an optional member without failing.
export pure field(object: Map[Any], key: Str) -> Any {
  object.get(key) ?? null
}

## Read a member that must be an object, or an empty object when it is not.
export pure object(source: Map[Any], key: Str) -> Map[Any] {
  let empty: Map[Any] = {}
  field(source, key).require(Map[Any]) ?? empty
}

## An error response. A null ID is omitted.
export pure failure(id: Any, code: Int, message: Str, data: Any = null) -> Map[Any] {
  var problem: Map[Any] = {code, message}
  if ! (data is Null) { problem["data"] = data }
  var reply: Map[Any] = {jsonrpc: "2.0", error: problem}
  if ! (id is Null) { reply["id"] = id }
  reply
}

## A result response.
export pure success(id: Any, result: Map[Any]) -> Map[Any] {
  {jsonrpc: "2.0", id, result}
}

## A notification envelope.
export pure notification(method: Str, params: Map[Any]) -> Map[Any] {
  {jsonrpc: "2.0", method, params}
}

## The refusal that tells a client which revisions would work.
export pure version_refusal(id: Any, requested: Str, supported: List[Str]) -> Map[Any] {
  failure(id, unsupported_version, "Unsupported protocol version", {supported, requested})
}

## Classify one JSON text. Malformed input becomes the reply it deserves.
export pure decode(text: Str) -> Frame {
  let value = json.decode(text) ?? { |_| return refused(failure(null, parse_error, "Parse error")) }
  let envelope = value.require(Map[Any]) ?? { |_|
    return refused(failure(null, invalid_request, "Expected one JSON-RPC message"))
  }
  let raw_id = envelope.get("id") ?? null
  let id: Any = if raw_id is Int or raw_id is Str { raw_id } else { null }
  if (envelope.get("jsonrpc") ?? null) != "2.0" {
    return refused(failure(id, invalid_request, "Expected JSON-RPC 2.0"))
  }

  if "method" not in envelope {
    if "result" in envelope or "error" in envelope { return Frame(kind: Answered, id:, body: envelope) }
    return refused(failure(id, invalid_request, "Missing method"))
  }

  let method = (envelope.get("method") ?? null).require(Str) ?? { |_|
    return refused(failure(id, invalid_request, "Invalid method"))
  }
  var params: Map[Any] = {}
  if "params" in envelope {
    params = (envelope.get("params") ?? null).require(Map[Any]) ?? { |_|
      return refused(failure(id, invalid_params, "params must be an object"))
    }
  }

  let none: Map[Any] = {}
  return Frame(kind: Told, method:, params:, body: none) unless "id" in envelope
  return refused(failure(null, invalid_request, "Invalid request ID")) when id is Null
  Frame(kind: Asked, id:, method:, params:, body: none)
}

## The refusal for a request whose per-request metadata is absent or wrong.
export pure metadata_refusal(request: Frame) -> Map[Any]? {
  let meta = (request.params.get("_meta") ?? null).require(Map[Any]) ?? { |_|
    return failure(request.id, invalid_params, "Missing request metadata")
  }
  let requested = (meta.get(version_key) ?? null).require(Str) ?? { |_|
    return failure(request.id, invalid_params, f"Missing {version_key}")
  }
  return version_refusal(request.id, requested, [version]) when requested != version
  if ! ((meta.get(capabilities_key) ?? null) is Map[Any]) {
    return failure(request.id, invalid_params, f"Missing {capabilities_key}")
  }

  if client_key in meta and ! ((meta.get(client_key) ?? null) is Map[Any]) {
    return failure(request.id, invalid_params, f"Invalid {client_key}")
  }

  null
}

## Attach the metadata every modern request carries.
export pure with_metadata(params: Map[Any], client: Map[Any], capabilities: Map[Any]) -> Map[Any] {
  var meta = object(params, "_meta")
  meta[version_key] = version
  meta[client_key] = client
  meta[capabilities_key] = capabilities
  params.set("_meta", meta)
}
