##! Frames, headers, URLs and event streams, without any transport.

use bytes
use json
use mcp.headers
use mcp.protocol
use mcp.seal
use mcp.sse
use mcp.uri_template
use mcp.url

pure refusal(text: Str) -> Result[Int] {
  let frame = protocol.decode(text)
  assert frame.kind == .Refused
  protocol.object(frame.body, "error").get("code")?.require()
}

test test_decode_keeps_string_and_integer_ids_apart {
  let number = protocol.decode("""{"jsonrpc":"2.0","id":7,"method":"tools/list"}""")
  let text = protocol.decode("""{"jsonrpc":"2.0","id":"7","method":"tools/list"}""")
  assert number.kind == .Asked
  assert number.id == 7
  assert text.id == "7"
  assert number.id != text.id
}

test test_decode_refuses_malformed_frames {
  assert refusal("{")? == protocol.parse_error
  assert refusal("[]")? == protocol.invalid_request
  assert refusal("""{"jsonrpc":"1.0","id":1,"method":"x"}""")? == protocol.invalid_request
  assert refusal("""{"jsonrpc":"2.0","id":1.5,"method":"x"}""")? == protocol.invalid_request
  assert refusal("""{"jsonrpc":"2.0","id":null,"method":"x"}""")? == protocol.invalid_request
  assert refusal("""{"jsonrpc":"2.0","id":1,"method":"x","params":[]}""")? == protocol.invalid_params
}

test test_metadata_refusal_names_the_supported_revision {
  let empty: Map[Any] = {}
  let current = protocol.with_metadata(empty, {name: "t", version: "1"}, empty)
  let good = protocol.Frame(kind: protocol.Asked, id: 1, method: "tools/list", params: current)
  assert protocol.metadata_refusal(good) == null
  let meta = protocol.object(current, "_meta").set(protocol.version_key, "2099-01-01")
  let wrong = protocol.metadata_refusal({...good, params: current.set("_meta", meta)}) ?? empty
  let problem = protocol.object(wrong, "error")
  assert problem.get("code")? == protocol.unsupported_version
  assert protocol.object(problem, "data").get("supported")? == ["2026-07-28"]
}

test test_header_values_survive_encoding {
  for value in ["plain", "with space", " padded ", "é", "line\nbreak", "", "=?base64?eA==?="] {
    assert headers.decode(headers.encode(value))? == value
  }

  assert headers.encode("plain") == "plain"
  assert headers.decode("=?base64?abc?=") is Err(_)
  assert headers.decode("é") is Err(_)
}

test test_mirrored_headers_must_be_reachable_unique_and_primitive {
  let marked: Map[Any] = {
    type: "object",
    properties: {where: {type: "object", properties: {region: {type: "string", "x-mcp-header": "Region"}}}},
  }
  let found = headers.mirrors(marked)?
  assert found.len() == 1
  assert headers.mirrored(found[0], {where: {region: "eu"}}) == "eu"
  let empty: Map[Any] = {}
  assert headers.mirrored(found[0], empty) == null
  for bad in [
    """{"properties":{"a":{"type":"number","x-mcp-header":"A"}}}""",
    """{"properties":{"a":{"type":"string","x-mcp-header":"A b"}}}""",
    """{"properties":{"a":{"type":"string","x-mcp-header":"A"},"b":{"type":"string","x-mcp-header":"a"}}}""",
    """{"anyOf":[{"properties":{"a":{"type":"string","x-mcp-header":"A"}}}]}""",
  ] {
    assert headers.mirrors(json.decode(bad)?.require()?) is Err(_)
  }
}

test test_event_reader_joins_split_and_multiline_events {
  let first = sse.feed(sse.Reader(), b"id: 7\r\nretry: 5\ndata: \n\n: note\ndata: {\"a\"", 100)?
  assert first.messages == []
  let second = sse.feed(first.reader, b":1}\n\ndata: x\ndata: y\n\n", 100)?
  assert second.messages == ["""{"a":1}""", "x\ny"]
  assert second.reader.last_id == "7"
  assert second.reader.retry_ms == 5
  assert sse.feed(sse.Reader(), b"data: 0123456789", 10) is Err(_)
}

test test_urls_are_split_without_guessing {
  let found = url.parse("https://A.example:8443/x/y?a=b")?
  assert url.origin(found) == "https://a.example:8443"
  assert found.path == "/x/y"
  assert found.query == "a=b"
  for bad in ["https://user@a.example/", "ftp://a.example/", "https://a.example/#x", "/x", "https://a.example\\@b/"] {
    assert url.parse(bad) is Err(_)
  }

  assert url.private(url.parse("https://a.example/")?)
  assert url.private(url.parse("http://127.0.0.1:80/")?)
  assert ! url.private(url.parse("http://127.0.0.1.example/")?)
  let sent: Map[Str] = {"a b": "é&=+~"}
  assert url.form(sent) == "a%20b=%C3%A9%26%3D%2B~"
  assert url.members(url.form(sent))? == sent
  assert url.members("a=1&a=2") is Err(_)
}

test test_uri_templates_match_one_segment_unless_reserved {
  let simple = uri_template.parse("note://{id}/text")?
  assert (uri_template.match_uri(simple, "note://a%2Fb/text") ?? {}).get("id")? == "a/b"
  assert uri_template.match_uri(simple, "note://a/b/text") == null
  let reserved = uri_template.parse("file:///{+path}")?
  assert (uri_template.match_uri(reserved, "file:///a/b") ?? {}).get("path")? == "a/b"
  assert uri_template.parse("x://{a}{b}") is Err(_)
  assert uri_template.parse("x://{?q}") is Err(_)
}

test test_sealed_state_is_bound_and_expires {
  let key = bytes.from_text("k".repeat(32)?)
  let sealed = seal.close(key, "tools/call a", "step 2", 1000)?
  assert seal.open(key, "tools/call a", sealed, 2000)? == "step 2"
  assert seal.open(key, "tools/call b", sealed, 2000) is Err(_)
  assert seal.open(bytes.from_text("x".repeat(32)?), "tools/call a", sealed, 2000) is Err(_)
  assert seal.open(key, "tools/call a", sealed, 999999999) is Err(_)
  assert seal.open(key, "tools/call a", "9" + sealed, 2000) is Err(_)
  assert seal.open(key, "tools/call a", "", 2000) is Err(_)
}
