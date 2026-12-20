##! Match resource URIs against RFC 6570 templates of simple expressions.

## One template split into literal text and variables.
export type Part = {text: Str, variable: Bool, reserved: Bool = false}

## Split a template. Only `{name}` and `{+name}` expressions are supported.
export pure parse(template: Str) -> Result[List[Part], Error] {
  var parts: List[Part] = []
  var names = []
  var rest = template
  while rest != "" {
    let open = rest.find("{") ?? rest.byte_len()
    if open > 0 { parts += [Part(rest.byte_slice(0, open), false)] }
    break when open == rest.byte_len()
    let close = rest.find("}", start: open)
    return Err(error.failure(f"unclosed expression in {template}")) when close == null
    let expression = rest.byte_slice(open + 1, close - open - 1)
    let reserved = expression.starts_with("+")
    let name = if reserved { expression[1..] } else { expression }
    return Err(error.failure(f"unsupported expression {expression} in {template}")) unless rx"^[A-Za-z0-9_]+$".matches(
      name,
    )
    return Err(error.failure(f"repeated variable {name} in {template}")) when name in names
    if ! parts.is_empty() and parts[-1].variable {
      return Err(error.failure(f"adjacent expressions in {template}"))
    }

    names += [name]
    parts += [Part(text: name, variable: true, reserved:)]
    rest = rest.byte_slice(close + 1, rest.byte_len() - close - 1)
  }

  Ok(parts)
}

## The decoded variables of a matching URI, or null when it does not match.
## A simple variable never spans `/`, `?` or `#` before decoding.
export pure match_uri(parts: List[Part], uri: Str) -> Map[Any]? {
  var found: Map[Any] = {}
  var rest = uri
  for i in range(parts.len()) {
    let part = parts[i]
    if ! part.variable {
      return null unless rest.starts_with(part.text)
      rest = rest.byte_slice(part.text.byte_len(), rest.byte_len() - part.text.byte_len())
      continue
    }

    let end = if i + 1 == parts.len() { rest.byte_len() } else { rest.find(parts[i + 1].text) ?? -1 }
    return null when end < 1
    let raw = rest.byte_slice(0, end)
    return null when ! part.reserved and rx"[/?#]".matches(raw)
    let value = raw.percent_decode() ?? { |_| return null }
    found[part.text] = value
    rest = rest.byte_slice(end, rest.byte_len() - end)
  }

  return null unless rest == ""
  found
}
