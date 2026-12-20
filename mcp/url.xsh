##! The parts of URLs and form encoding that MCP and OAuth need.

use bytes

## An absolute HTTP URL split without normalization. `path` excludes the query.
export type Url = {scheme: Str, authority: Str, path: Str, query: Str}

## Split an absolute HTTP or HTTPS URL. A fragment or user information is refused.
export pure parse(text: Str) -> Result[Url, Error] {
  let parts = rx"^([Hh][Tt][Tt][Pp][Ss]?)://([^/?#@\\\s]+)(/[^?#\s]*)?(?:\?([^#\s]*))?$".captures(text)
  return Err(error.failure("not an absolute HTTP URL")) when parts.is_empty()
  Ok({scheme: parts[1].lower(), authority: parts[2].lower(), path: parts[3], query: parts[4]})
}

## One HTTP header.
export type Header = {name: Str, value: Str}

## Scheme and authority.
export pure origin(url: Url) -> Str {
  f"{url.scheme}://{url.authority}"
}

## True when the URL names this machine.
export pure local(url: Url) -> Bool {
  rx"^(localhost|127(\.[0-9]+){1,3}|\[::1\]|0(\.0){0,3}|\[::\])(:[0-9]+)?$".matches(url.authority)
}

## True when the URL is protected in transit: HTTPS, or plain HTTP that never
## leaves this machine.
export pure private(url: Url) -> Bool {
  url.scheme == "https" or rx"^(localhost|127\.0\.0\.1|\[::1\])(:[0-9]+)?$".matches(url.authority)
}

## Percent-encode everything but unreserved characters.
export pure encode(text: Str) -> Str {
  return text when rx"^[A-Za-z0-9._~-]*$".matches(text)
  let escaped = rx"(..)".replace(bytes.from_text(text).hex().upper(), with: "%$1")
  var result = ""
  for part in escaped.split("%") {
    result += if rx"^(2D|2E|3[0-9]|4[1-9A-F]|5[0-9AF]|6[1-9A-F]|7[0-9AE])$".matches(part) {
      f"%{part}".percent_decode() ?? ""
    } else if part == "" {
      ""
    } else {
      f"%{part}"
    }
  }

  result
}

## Encode members as a query or form body.
export pure form(members: Map[Str]) -> Str {
  var parts = [f"{encode(key)}={encode(members.get(key) ?? "")}" for key in members.keys()]
  parts.join("&")
}

## Decode a query or form body. A repeated member is refused.
export pure members(text: Str) -> Result[Map[Str], Error] {
  var found: Map[Str] = {}
  return Ok(found) when text == ""
  for part in text.split("&") {
    let pair = part.split("=", maxsplit: 1)
    let key = pair[0].percent_decode(plus_as_space: true)?
    return Err(error.failure(f"repeated parameter {key}")) when key in found
    found[key] = if pair.len() == 2 { pair[1].percent_decode(plus_as_space: true)? } else { "" }
  }

  Ok(found)
}
