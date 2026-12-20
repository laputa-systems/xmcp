##! Modern MCP JSON-RPC wire helpers for the local stdio fixture.

use json

## The revision this prototype accepts.
export pure protocol_version() -> Str {
  "2026-07-28"
}

## Construct a request with explicit metadata on every call.
export pure request(id: Int, method: Str, params: Map[Any]) -> Result[Str, Error] {
  var payload = params
  payload["_meta"] = {
    "io.modelcontextprotocol/protocolVersion": protocol_version(),
    "io.modelcontextprotocol/clientCapabilities": {},
    "io.modelcontextprotocol/clientInfo": {name: "xmcp-fixture-client", version: "0.1.0"},
  }
  json.encode({jsonrpc: "2.0", id, method, params: payload})
}

pure reply_error(id: Any, code: Int, message: Str) -> Result[Str] {
  return json.encode({jsonrpc: "2.0", error: {code, message}}) when id is Null
  json.encode({jsonrpc: "2.0", id, error: {code, message}})
}

pure reply(id: Any, body: Map[Any]) -> Result[Str] {
  var result = body
  result["resultType"] = "complete"
  result["_meta"] = {
    "io.modelcontextprotocol/serverInfo": {
      name: "xmcp-fixture-server",
      version: "0.1.0",
    },
  }
  json.encode({jsonrpc: "2.0", id, result})
}

pure field(object: Map[Any], key: Str) -> Any {
  object.get(key) ?? null
}

pure dispatch(id: Any, method: Str, params: Map[Any]) -> Result[Str] {
  let meta = field(params, "_meta").require(Map[Any]) ?? { |_|
    return reply_error(id, -32602, "Missing or invalid request metadata")
  }
  let version = field(meta, "io.modelcontextprotocol/protocolVersion").require(Str) ?? { |_|
    return reply_error(id, -32602, "Missing or invalid protocol version")
  }
  guard version == protocol_version() else {
    return json.encode({
      jsonrpc: "2.0",
      id,
      error: {
        code: -32022,
        message: "Unsupported protocol version",
        data: {
          supported: [protocol_version()],
          requested: version,
        },
      },
    })
  }
  let capabilities: Any = field(meta, "io.modelcontextprotocol/clientCapabilities")
  return reply_error(id, -32602, "Missing or invalid client capabilities") unless capabilities is Map[Any]
  match method {
    "server/discover" => reply(id, {supportedVersions: [protocol_version()], capabilities: {tools: {}}})
    "ping" => reply(id, {})
    "tools/list" => {
      if "cursor" in params {
        return reply_error(id, -32602, "No tool-list cursor is supported")
      }

      reply(
        id,
        {
          tools: [
            {
              name: "echo",
              description: "Return the supplied fixture text.",
              inputSchema: {
                type: "object",
                properties: {
                  text: {
                    type: "string",
                  },
                },
                required: [
                  "text",
                ],
                additionalProperties: false,
              },
            },
          ],
        },
      )
    }
    "tools/call" => {
      guard field(params, "name") == "echo" else {
        return reply_error(id, -32602, "Unknown fixture tool")
      }
      let arguments = field(params, "arguments").require(Map[Any]) ?? { |_|
        return reply_error(id, -32602, "Expected a text argument")
      }
      let content = field(arguments, "text").require(Str) ?? { |_|
        return reply_error(id, -32602, "Expected a text argument")
      }
      return reply_error(id, -32602, "Expected one text argument of at most 8192 bytes") when arguments.len() != 1 or content.byte_len() > 8192
      reply(id, {content: [{type: "text", text: content}], isError: false})
    }
    else => reply_error(id, -32601, "Method not found")
  }
}

## Decode, validate, and dispatch one message. Notifications get no reply.
export pure handle_frame(frame: Bytes) -> Result[Str?, Error] {
  let source = frame.utf8() ?? { |_| return Ok(reply_error(null, -32700, "Parse error")?) }
  let value = json.decode(source) ?? { |_| return Ok(reply_error(null, -32700, "Parse error")?) }
  let envelope = value.require(Map[Any]) ?? { |_| return Ok(reply_error(null, -32600, "Invalid request")?) }
  let raw_id = field(envelope, "id")
  let id: Any = match raw_id {
    value_id is Int => value_id,
    value_id is Str => value_id,
    else => null,
  }
  if field(envelope, "jsonrpc") != "2.0" or "result" in envelope or "error" in envelope {
    return Ok(reply_error(id, -32600, "Invalid request")?)
  }

  let method = field(envelope, "method").require(Str) ?? { |_|
    return Ok(reply_error(id, -32600, "Invalid request method")?)
  }
  guard "id" in envelope else { return Ok(null) }
  return Ok(reply_error(null, -32600, "Invalid request ID")?) when id is Null
  return Ok(reply_error(id, -32601, "Use server/discover with protocol version 2026-07-28")?) when method == "initialize"
  let params = field(envelope, "params").require(Map[Any]) ?? { |_|
    return Ok(reply_error(id, -32602, "Missing or invalid params")?)
  }
  Ok(dispatch(id, method, params)?)
}
