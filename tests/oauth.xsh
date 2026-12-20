##! Signing in to a protected server, against local fixtures only.

use fixtures.support
use fs
use mcp.client
use mcp.oauth
use mcp.protocol
use net

proc visit(address: Str) -> Result[Str, Error] {
  let response = net.request({method: "GET", url: address, redirects: 0, redirect_limit: "return", timeout: 10s})?
  for header in response.headers {
    return Ok(header.value) when header.name.lower() == "location"
  }

  Err(error.failure("no redirect"))
}

proc visit_forged(address: Str) -> Result[Str, Error] {
  Ok(rx"iss=[^&]*".replace(visit(address)?, with: "iss=https%3A%2F%2Fevil.example"))
}

proc open(address: Str, state: Path, how: oauth.Login?) -> Result[client.Connection] {
  client.connect(address, client.options("tests", "1.0.0", login: how, state:))
}

proc start_protected(xsh: Path, tokens: Path, issuer: Str) -> Result[support.Running] {
  support.start(xsh, "protected", [f"{tokens}", issuer])
}

test test_sign_in_step_up_and_reuse { |ctx|
  let tokens = ctx.temp_root / "tokens"
  let state = ctx.temp_root / "state"
  tokens.mkdir()
  let issuer = support.start(ctx.xsh_bin, "authorization-server", [f"{tokens}"])?
  let server = start_protected(ctx.xsh_bin, tokens, issuer.address)?
  let how = oauth.login(visit, "http://127.0.0.1:1/callback")
  let connection = open(server.address, state, how)?
  let first = oauth.token(connection.tokens)?
  assert first != null
  let called = client.call(connection, "whoami")?
  let text = called.get("content")?.require(List[Map[Any]])?[0].get("text")?.require(Str)?
  assert "ada" in text and "read" in text and "write" in text
  let second = oauth.token(connection.tokens)?
  assert second != first
  client.close(connection)
  let again = open(server.address, state, null)?
  assert client.call(again, "whoami")?.get("content")? == called.get("content")?
  client.close(again)
}

test test_a_kept_token_goes_only_where_it_was_issued_for { |ctx|
  let state = ctx.temp_root / "state"
  let tokens = ctx.temp_root / "tokens"
  let log = ctx.temp_root / "log"
  tokens.mkdir()
  let issuer = support.start(ctx.xsh_bin, "authorization-server", [f"{tokens}"])?
  let server = start_protected(ctx.xsh_bin, tokens, issuer.address)?
  client.close(open(server.address, state, oauth.login(visit, "http://127.0.0.1:1/callback"))?)
  let other = support.start(ctx.xsh_bin, "hostile", [f"{log}", "http"])?
  let _ = open(other.address + "/mcp", state, null)
  let seen = log.read_text()?
  assert "POST /mcp" in seen and "authorization:" not in seen.lower()
}

test test_a_remote_server_cannot_point_at_local_services { |ctx|
  let log = ctx.temp_root / "log"
  let local = support.start(ctx.xsh_bin, "hostile", [f"{log}", "http"])?
  let named: Map[Str] = {resource_metadata: local.address + "/admin"}
  assert oauth.locate("https://remote.example/mcp", named) is Err(_)
  assert ! log.exists()?
}

test test_an_older_session_survives_step_up { |ctx|
  let tokens = ctx.temp_root / "tokens"
  tokens.mkdir()
  let issuer = support.start(ctx.xsh_bin, "authorization-server", [f"{tokens}"])?
  let server = start_protected(ctx.xsh_bin, tokens, issuer.address)?
  let how = oauth.login(visit, "http://127.0.0.1:1/callback")
  let connection = client.connect(
    server.address,
    client.options("tests", "1.0.0", login: how, state: ctx.temp_root / "state", revision: "2025-11-25"),
  )?
  let session = (connection.state / "session").read_text()?
  assert protocol.field(client.call(connection, "whoami")?, "isError") == false
  assert (connection.state / "session").read_text()? == session
  client.close(connection)
}

test test_expired_token_is_renewed_without_signing_in { |ctx|
  let tokens = ctx.temp_root / "tokens"
  let state = ctx.temp_root / "state"
  tokens.mkdir()
  let issuer = support.start(ctx.xsh_bin, "authorization-server", [f"{tokens}"])?
  let server = start_protected(ctx.xsh_bin, tokens, issuer.address)?
  let connection = open(server.address, state, oauth.login(visit, "http://127.0.0.1:1/callback"))?
  let first = oauth.token(connection.tokens)? ?? ""
  (tokens / first).remove()
  let renewing = open(server.address, state, oauth.login(visit_forged, "http://127.0.0.1:1/callback"))?
  assert client.tools(renewing)?.len() == 1
  assert (oauth.token(renewing.tokens)? ?? "") != first
  client.close(renewing)
  client.close(connection)
}

test test_forged_issuer_and_missing_token_are_refused { |ctx|
  let tokens = ctx.temp_root / "tokens"
  tokens.mkdir()
  let issuer = support.start(ctx.xsh_bin, "authorization-server", [f"{tokens}"])?
  let server = start_protected(ctx.xsh_bin, tokens, issuer.address)?
  if let Err(client.Fault.Status {code: code, ..}) = open(server.address, ctx.temp_root / "a", null) {
    assert code == 401
  } else {
    fail "an anonymous client was let in"
  }

  assert open(server.address, ctx.temp_root / "b", oauth.login(visit_forged, "http://127.0.0.1:1/callback")) is Err(_)
  for kept in fs.children(ctx.temp_root / "b")? { assert oauth.token(kept.path)? == null }
}
