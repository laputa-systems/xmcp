##! Modern MCP JSON-RPC wire helpers for the bounded stdio server.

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

## An application supplies text, optional structured output, and tool failure status.
export type ToolResult = {text: Str, structured: Map[Any]? = null, failed: Bool = false}

## An explicit pure handler and its published metadata. Adapters validate the
## arguments before calling the application. Err means an invalid argument.
export type Tool = {
  name: Str,
  description: Str,
  input_schema: Map[Any],
  output_schema: Map[Any]? = null,
  invoke: pure(arguments: Map[Any]) -> Result[ToolResult, Error],
}

## Compose an argument decoder, pure domain function, and result encoder.
## The compiler checks both intermediate types without erasing the handler.
export pure apply_tool(arguments: Map[Any], decode, handle, encode) -> Result[ToolResult, Error] {
  let input = decode(arguments)?
  Ok(encode(handle(input)))
}

## Validate static registrations once, before reading requests.
export pure check_tools(tools: List[Tool]) -> Result[Unit, Error] {
  var names = []
  for tool in tools {
    if tool.name == "" or tool.name in names {
      return Err(error.failure("xmcp: empty or duplicate tool name"))
    }

    if field(tool.input_schema, "type") != "object" {
      return Err(error.failure("xmcp: tool input schema must describe an object"))
    }

    names += [tool.name]
  }

  Ok(())
}

pure tool_description(tool: Tool) -> Map[Any] {
  var description: Map[Any] = {name: tool.name, description: tool.description, inputSchema: tool.input_schema}
  if let schema = tool.output_schema {
    description["outputSchema"] = schema
  }

  description
}

pure call_tool(id: Any, tools: List[Tool], params: Map[Any]) -> Result[Str] {
  let name = field(params, "name")
  for tool in tools {
    if name == tool.name {
      var arguments: Map[Any] = {}
      if "arguments" in params {
        arguments = field(params, "arguments").require(Map[Any]) ?? { |_|
          return reply_error(id, -32602, "Expected a tool argument object")
        }
      }

      let called = tool.invoke(arguments) ?? {
        return reply_error(id, -32602, .message)
      }
      var body: Map[Any] = {
        content: [{type: "text", text: called.text}],
        isError: called.failed,
      }
      if let value = called.structured {
        body["structuredContent"] = value
      }

      return reply(id, body)
    }
  }

  reply_error(id, -32602, "Unknown tool")
}

pure dispatch(id: Any, method: Str, params: Map[Any], tools: List[Tool]) -> Result[Str] {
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

      reply(id, {tools: [tool_description(tool) for tool in tools]})
    }
    "tools/call" => call_tool(id, tools, params)
    else => reply_error(id, -32601, "Method not found")
  }
}

## Decode, validate, and dispatch one message. Notifications get no reply.
export pure handle_frame(frame: Bytes, tools: List[Tool]) -> Result[Str?, Error] {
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
  Ok(dispatch(id, method, params, tools)?)
}
