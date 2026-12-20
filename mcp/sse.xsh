##! Read a server-sent event stream.

use bytes

## Where reading stands. Start from `Reader()`.
export type Reader = {
  pending: List[Bytes] = [],
  held: Int = 0,
  data: List[Str] = [],
  last_id: Str? = null,
  retry_ms: Int = 1000,
}

## A reader and the messages its latest bytes completed.
export type Fed = {reader: Reader, messages: List[Str]}

## Add received bytes. Holding more than `limit` bytes of one event is refused.
export pure feed(reader: Reader, received: Bytes, limit: Int) -> Result[Fed, Error] {
  let held = reader.held + received.len()
  return Err(error.failure("event exceeds the size limit")) when held > limit
  if received.find(b"\n") == null {
    return Ok({reader: {...reader, pending: [@reader.pending, received], held: held}, messages: []})
  }

  let lines = bytes.concat([@reader.pending, received]).split(b"\n")
  var data = reader.data
  var last_id = reader.last_id
  var retry_ms = reader.retry_ms
  var messages = []
  for i in range(lines.len() - 1) {
    let line = rx"\r$".replace(lines[i] as Str, with: "")
    if line == "" {
      if ! data.is_empty() and data != [""] { messages += [data.join("\n")] }
      data = []
      continue
    }

    let colon = line.find(":") ?? line.byte_len()
    let name = line.byte_slice(0, colon)
    let rest = line.byte_slice(colon, line.byte_len() - colon)
    let value = rx"^: ?".replace(rest, with: "")
    match name {
      "data" => data += [value]
      "id" => last_id = value
      "retry" => if rx"^[0-9]{1,9}$".matches(value) { retry_ms = value as Int }
      else => ()
    }
  }

  let tail = lines[-1]
  var waiting = tail.len()
  for part in data { waiting += part.byte_len() }
  Ok({reader: {pending: [tail], held: waiting, data, last_id, retry_ms}, messages})
}
