##! Keep state a client carries between rounds from being altered or replayed elsewhere.

use bytes
use crypto

const lifetime_ms = 3600000

pure signed(binding: Str, expires: Str, body: Str) -> Bytes {
  bytes.from_text(f"{expires}\n{body}\n{binding}")
}

## Seal state to one method, name and principal for an hour.
export pure close(key: Bytes, binding: Str, state: Str, now: Int) -> Result[Str, Error] {
  let expires = f"{now + lifetime_ms}"
  let body = bytes.from_text(state).base64()
  let tag = crypto.hmac_sha256(key, signed(binding, expires, body))?
  Ok(f"{expires}.{body}.{tag.base64()}")
}

## Recover state sealed by `close`, or fail without saying why.
export pure open(key: Bytes, binding: Str, sealed: Str, now: Int) -> Result[Str, Error] {
  let parts = sealed.split(".")
  return Err(error.failure("invalid state")) unless parts.len() == 3
  let tag = parts[2].base64_decode() ?? b""
  let genuine = crypto.hmac_sha256_verify(key, signed(binding, parts[0], parts[1]), tag)?
  return Err(error.failure("invalid state")) unless genuine
  return Err(error.failure("invalid state")) when parts[0] as Int < now
  parts[1].base64_decode()?.utf8()
}
