##! A minimal stdio MCP server that announces the 2025-06-18 revision.
##!
##! Older servers (like usr's agent-mail) answer a 2025-11-25 initialize with 2025-06-18; the
##! client's legacy path must accept it, then list and call tools over newline-delimited JSON.

use io
use json

proc send(message: Map[Any]) {
  io.write_stdout(json.encode(message)? + "\n")
  let _ = io.flush_stdout()
}

proc handle_line(line: Str) {
  let trimmed = line.trim()
  return Ok(()) when trimmed.is_empty()
  let fields = json.decode(trimmed)?.require(Map[Any])?
  let method = (fields.get("method") ?? null).require(Str) ?? ""
  return Ok(()) when "id" not in fields or (fields.get("id") ?? null) == null
  let id_value = fields.get("id") ?? null
  let params = (fields.get("params") ?? null).require(Map[Any]) ?? {}
  if method == "initialize" {
    send({jsonrpc: "2.0", id: id_value, result: {protocolVersion: "2025-06-18", capabilities: {tools: {}}, serverInfo: {name: "older", version: "1"}}})
    return Ok(())
  }
  if method == "tools/list" {
    let schema: Map[Any] = {type: "object", properties: {text: {type: "string"}}, required: ["text"], additionalProperties: false}
    send({jsonrpc: "2.0", id: id_value, result: {tools: [{name: "echo", description: "Echo text", inputSchema: schema}]}})
    return Ok(())
  }
  if method == "tools/call" {
    let name = (params.get("name") ?? null).require(Str) ?? ""
    let arguments = (params.get("arguments") ?? null).require(Map[Any]) ?? {}
    let text = (arguments.get("text") ?? null).require(Str) ?? ""
    if name != "echo" {
      send({jsonrpc: "2.0", id: id_value, error: {code: -32602, message: "unknown tool"}})
      return Ok(())
    }
    send({jsonrpc: "2.0", id: id_value, result: {content: [{type: "text", text: "ECHO:" + text}], isError: false}})
    return Ok(())
  }
  send({jsonrpc: "2.0", id: id_value, error: {code: -32601, message: "method not found"}})
  Ok(())
}

var buffer = ""
loop {
  let chunk = io.stdin_read(65536) ?? { |_| bytes.from_text("") }
  break when chunk.is_empty()
  buffer += chunk.utf8() ?? ""
  var continuing = true
  while continuing {
    if let at = buffer.find("\n") {
      let line = buffer[0..at]
      buffer = buffer[at + 1..]
      handle_line(line)
    } else {
      continuing = false
    }
  }
}
if buffer.trim() != "" { handle_line(buffer) }
