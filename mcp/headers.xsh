##! HTTP headers that mirror parts of a request body, for clients and servers.

use bytes
use mcp.protocol

const prefix = "=?base64?"
const suffix = "?="

## One argument mirrored into `Mcp-Param-{name}`, found at `path`.
export type Mirror = {name: Str, path: List[Str]}

## Encode a value so that it survives as an ASCII header.
export pure encode(value: Str) -> Str {
  let sentinel = value.starts_with(prefix) and value.ends_with(suffix)
  return value when rx"^[\x21-\x7e]([\x20-\x7e\t]*[\x21-\x7e])?$".matches(value) and ! sentinel
  f"{prefix}{bytes.from_text(value).base64()}{suffix}"
}

## Decode a header written by `encode`.
export pure decode(value: Str) -> Result[Str, Error] {
  return Err(error.failure("header holds invalid characters")) unless rx"^[\x20-\x7e\t]*$".matches(value)
  return Ok(value) unless value.starts_with(prefix) and value.ends_with(suffix)
  let length = value.byte_len() - prefix.byte_len() - suffix.byte_len()
  return Err(error.failure("header holds invalid base64")) when length < 0
  let text = value.byte_slice(prefix.byte_len(), length)
  return Err(error.failure("header holds invalid base64")) when text.byte_len() % 4 != 0
  text.base64_decode()?.utf8()
}

pure count_marks(schema: Any) -> Int {
  match schema {
    listed is List[Any] => {
      var total = 0
      for item in listed { total += count_marks(item) }
      total
    }
    members is Map[Any] => {
      var total = if "x-mcp-header" in members { 1 } else { 0 }
      for key in members.keys() {
        if key not in ["enum", "const", "default", "examples"] { total += count_marks(members.get(key)?) }
      }

      total
    }
    else => 0
  }
}

pure collect_marks(schema: Map[Any], path: List[Str]) -> Result[List[Mirror]] {
  var found: List[Mirror] = []
  let properties = protocol.object(schema, "properties")
  for key in properties.keys() {
    let property = protocol.object(properties, key)
    let here = [@path, key]
    if "x-mcp-header" in property {
      let name = protocol.field(property, "x-mcp-header").require(Str)?
      if ! rx"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$".matches(name) {
        return Err(error.failure("x-mcp-header is not a header name"))
      }

      if protocol.field(property, "type") not in ["integer", "string", "boolean"] {
        return Err(error.failure(f"x-mcp-header {name} marks a parameter that is not primitive"))
      }

      found += [Mirror(name:, path: here)]
    }

    found += collect_marks(property, here)?
  }

  Ok(found)
}

## The mirrored arguments of a tool's input schema, or why they are invalid.
export pure mirrors(schema: Map[Any]) -> Result[List[Mirror], Error] {
  let found = collect_marks(schema, [])?
  if count_marks(schema) != found.len() {
    return Err(error.failure("x-mcp-header is only allowed on statically reachable properties"))
  }

  var names = []
  for mirror in found {
    let name = mirror.name.lower()
    return Err(error.failure(f"x-mcp-header {mirror.name} is repeated")) when name in names
    names += [name]
  }

  Ok(found)
}

## The text a mirrored argument has in its header, or null when it is absent.
export pure mirrored(mirror: Mirror, arguments: Map[Any]) -> Str? {
  var here: Any = arguments
  for key in mirror.path {
    let object = here.require(Map[Any]) ?? { |_| return null }
    here = protocol.field(object, key)
  }

  match here {
    text is Str => text
    number is Int => f"{number}"
    flag is Bool => f"{flag}"
    else => null
  }
}

## The body value that `Mcp-Name` mirrors, for the methods that have one.
export pure target(method: Str, params: Map[Any]) -> Str? {
  let key = match method {
    "tools/call" | "prompts/get" => "name",
    "resources/read" => "uri",
    else => { return null },
  }
  protocol.field(params, key).require(Str) ?? { |_| return null }
}
