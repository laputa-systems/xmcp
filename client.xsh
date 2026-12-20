##! Client-side correlation and result validation for the modern MCP fixture.

use json

## A correlated server response. Exactly one field is present on success.
export type Response = {result: Map[Any]?, error: Map[Any]?}

pure field(object: Map[Any], key: Str) -> Any {
  object.get(key) ?? null
}

## Decode exactly one modern response and require its expected request ID.
export pure response(frame: Bytes, id: Int) -> Result[Response, Error] {
  if frame.len() > 131072 {
    return Err(error.failure("xmcp: response exceeds 131072 bytes"))
  }

  let value = json.decode(frame as Str)?
  let envelope = value.require(Map[Any])?
  if field(envelope, "jsonrpc") != "2.0" or "method" in envelope {
    return Err(error.failure("xmcp: invalid response envelope"))
  }

  let got_id = field(envelope, "id")
  if ! (got_id is Int) or got_id != id {
    return Err(error.failure("xmcp: unexpected response ID"))
  }

  if "result" in envelope and ! ("error" in envelope) {
    let result = field(envelope, "result").require(Map[Any])?
    return Err(error.failure("xmcp: missing result type")) unless field(result, "resultType") is Str
    return Ok({result, error: null})
  }

  if "error" in envelope and ! ("result" in envelope) {
    let remote = field(envelope, "error").require(Map[Any])?
    let code = field(remote, "code")
    let message = field(remote, "message")
    return Ok({result: null, error: remote}) when code is Int and message is Str
  }

  Err(error.failure("xmcp: invalid response body"))
}
