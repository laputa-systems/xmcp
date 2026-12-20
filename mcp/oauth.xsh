##! Obtain access tokens for a protected MCP server.
##!
##! This is the authorization-code flow with PKCE for a person present. Every
##! endpoint is reached over HTTPS or loopback, metadata must name the issuer it
##! was fetched for, and registrations and tokens never cross issuers.

use bytes
use fs
use hash
use json
use mcp.protocol
use mcp.url
use net
use random
use time

const patience = 30s
const max_document = 1048576

## Opens the authorization page and returns the full address the authorization
## server finally redirected to. The flow reads the code from that address.
export type Visitor = proc(address: Str) [fs, net, process, env, time, error, io] -> Result[Str, Error]

## A client identity one authorization server issued. `method` is the token
## endpoint authentication method, or null to follow the server's metadata.
export type Identity = {issuer: Str, client_id: Str, secret: Str? = null, method: Str? = null}

## How to sign in. Build it with `login`.
export type Login = {visit: Visitor, redirect_uri: Str, name: Str, clients: List[Identity], document: Str?}

## Sign in through `visit`. `clients` holds identities registered beforehand and
## `document` the HTTPS address of a client ID metadata document.
export pure login(
  visit: Visitor,
  redirect_uri: Str,
  name = "xmcp",
  clients: List[Identity] = [],
  document: Str? = null,
) -> Login {
  {visit, redirect_uri, name, clients, document}
}

## Where a protected server sends its clients.
export type Resource = {resource: Str, issuers: List[Str], scopes: List[Str]?}

type Granted = {
  issuer: Str,
  resource: Str,
  client: Identity,
  access_token: Str,
  refresh_token: Str? = null,
  scope: Str? = null,
}

type Issuer = {
  issuer: Str,
  authorization_endpoint: Str,
  token_endpoint: Str,
  registration_endpoint: Str?,
  scopes_supported: List[Str],
  token_endpoint_auth_methods_supported: List[Str],
  code_challenge_methods_supported: List[Str],
  client_id_metadata_document_supported: Bool,
  authorization_response_iss_parameter_supported: Bool,
}

## The parameters of the Bearer challenge in a refused response.
export pure challenge(headers: List[url.Header]) -> Map[Str] {
  var found: Map[Str] = {}
  for header in headers {
    continue unless header.name.lower() == "www-authenticate"
    let scheme = rx"(?i)(^|,)\s*bearer(\s|$)".find(header.value)
    continue when scheme.is_empty()
    let text = header.value.byte_slice(scheme[0].end, header.value.byte_len() - scheme[0].end)
    for match_ in rx"""[A-Za-z_]+\s*=\s*("([^"\\]|\\.)*"|[^\s,"]+)""".find(text) {
      let pair = match_.text.split("=", maxsplit: 1)
      found[pair[0].trim().lower()] = rx"""^"|"$|\\(.)""".replace(pair[1].trim(), with: "$1")
    }
  }

  found
}

# A remote party may not point this machine at its own local services.
pure permit(address: Str, named_by: Str) -> Result[Unit] {
  let target = url.parse(address)?
  return Err(error.failure(f"{address} is neither HTTPS nor loopback")) unless url.private(target)
  if url.local(target) and ! url.local(url.parse(named_by)?) {
    return Err(error.failure(f"{named_by} names the local address {address}"))
  }

  Ok(())
}

proc fetch(address: Str) -> Result[Map[Any]?] {
  let response = net.request({
    method: "GET",
    url: address,
    headers: [{name: "Accept", value: "application/json"}],
    redirects: 0,
    redirect_limit: "return",
    timeout: patience,
    max_body_bytes: max_document,
  })?
  return Ok(null) when response.status != 200
  Ok(json.decode(response.body as Str)?.require(Map[Any])?)
}

pure covers(resource: Str, server: Str) -> Result[Bool] {
  let outer = url.parse(resource)?
  let inner = url.parse(server)?
  let base = rx"/+$".replace(outer.path, with: "")
  Ok(
    url.origin(outer) == url.origin(inner) and (inner.path == base or inner.path.starts_with(base + "/") or base == ""),
  )
}

## Find the metadata a protected server publishes, starting from its challenge.
export proc locate(server: Str, refused: Map[Str]) -> Result[Resource, Error] {
  let at = url.parse(server)?
  let known = url.origin(at) + "/.well-known/oauth-protected-resource"
  let places = if "resource_metadata" in refused {
    [refused.get("resource_metadata")?]
  } else if at.path in ["", "/"] {
    [known]
  } else {
    [known + at.path, known]
  }
  for place in places {
    permit(place, server)
    let document = fetch(place)?
    continue when document == null
    let named = document.get("resource")?.require(Str)?
    if ! covers(named, server) { return Err(error.failure(f"resource metadata describes {named}, not {server}")) }
    let issuers = document.get("authorization_servers")?.require(List[Str])?
    return Err(error.failure("resource metadata names no authorization server")) when issuers.is_empty()
    for issuer in issuers { permit(issuer, server) }
    let scopes = if "scopes_supported" in document {
      document.get("scopes_supported")?.require(List[Str])?
    } else {
      null
    }
    return Ok({resource: named, issuers, scopes})
  }

  Err(error.failure(f"{server} publishes no resource metadata"))
}

pure strings(document: Map[Any], key: Str) -> List[Str] {
  protocol.field(document, key).require(List[Str]) ?? []
}

proc issuer_metadata(issuer: Str) -> Result[Issuer] {
  let at = url.parse(issuer)?
  let base = url.origin(at) + "/.well-known/"
  let path = rx"/+$".replace(at.path, with: "")
  let places = if path == "" {
    [base + "oauth-authorization-server", base + "openid-configuration"]
  } else {
    [
      base + "oauth-authorization-server" + path,
      base + "openid-configuration" + path,
      url.origin(at) + path + "/.well-known/openid-configuration",
    ]
  }
  for place in places {
    let document = fetch(place)?
    continue when document == null
    if document.get("issuer")? != issuer { return Err(error.failure(f"{place} does not describe {issuer}")) }
    let found: Issuer = Issuer(
      issuer:,
      authorization_endpoint: document.get("authorization_endpoint")?.require()?,
      token_endpoint: document.get("token_endpoint")?.require()?,
      registration_endpoint: if "registration_endpoint" in document {
        document.get("registration_endpoint")?.require(Str)?
      } else {
        null
      },
      scopes_supported: strings(document, "scopes_supported"),
      token_endpoint_auth_methods_supported: strings(document, "token_endpoint_auth_methods_supported"),
      code_challenge_methods_supported: strings(document, "code_challenge_methods_supported"),
      client_id_metadata_document_supported: protocol.field(document, "client_id_metadata_document_supported") == true,
      authorization_response_iss_parameter_supported: protocol.field(
        document,
        "authorization_response_iss_parameter_supported",
      ) == true,
    )
    if "S256" not in found.code_challenge_methods_supported {
      return Err(error.failure(f"{issuer} does not support PKCE with S256"))
    }

    permit(found.authorization_endpoint, issuer)
    permit(found.token_endpoint, issuer)
    if let endpoint = found.registration_endpoint { permit(endpoint, issuer) }

    return Ok(found)
  }

  Err(error.failure(f"{issuer} publishes no metadata"))
}

proc post(address: Str, kind: Str, body: Str, headers: List[url.Header] = []) -> Result[Map[Any]] {
  let response = net.request({
    method: "POST",
    url: address,
    headers: [{name: "Content-Type", value: kind}, {name: "Accept", value: "application/json"}] + headers,
    body: bytes.from_text(body),
    redirects: 0,
    redirect_limit: "return",
    timeout: patience,
    max_body_bytes: max_document,
  })?
  let empty: Map[Any] = {}
  let text = response.body.utf8() ?? ""
  let reply = (json.decode(text) ?? empty).require(Map[Any]) ?? empty
  if response.status not in [200, 201] {
    let reason = (reply.get("error") ?? "no reason given").require(Str) ?? "no reason given"
    return Err(error.failure(f"{address} answered {response.status}: {reason}"))
  }

  Ok(reply)
}

proc identify(how: Login, at: Issuer, state: Path) -> Result[Identity] {
  for client in how.clients {
    return Ok(client) when client.issuer == at.issuer
  }

  if let document = how.document {
    if at.client_id_metadata_document_supported {
      return Ok(Identity(issuer: at.issuer, client_id: document, method: "none"))
    }
  }

  let kept = state / f"client-{hash.sha256(bytes.from_text(at.issuer)).hex()}"
  return Ok(json.read(kept)?.require()?) when kept.exists()
  let endpoint = at.registration_endpoint
  if endpoint == null {
    return Err(error.failure(f"no client identity is registered with {at.issuer}"))
  }

  let local = url.private(url.parse(how.redirect_uri)?) and ! how.redirect_uri.starts_with("https:")
  let offered = at.token_endpoint_auth_methods_supported
  let wanted = if "none" in offered or offered.is_empty() { "none" } else { offered[0] }
  let reply = post(
    endpoint,
    "application/json",
    json.encode({
      client_name: how.name,
      redirect_uris: [how.redirect_uri],
      grant_types: ["authorization_code", "refresh_token"],
      response_types: ["code"],
      token_endpoint_auth_method: wanted,
      application_type: if local { "native" } else { "web" },
    })?,
  )?
  let secret = if "client_secret" in reply { reply.get("client_secret")?.require(Str)? } else { null }
  let method = if "token_endpoint_auth_method" in reply {
    reply.get("token_endpoint_auth_method")?.require(Str)?
  } else {
    null
  }
  let client = Identity(issuer: at.issuer, client_id: reply.get("client_id")?.require()?, secret:, method:)
  kept.write_atomic(json.encode(client)?)
  Ok(client)
}

proc exchange(at: Issuer, client: Identity, resource: Str, scope: Str?, grant: Map[Str]) -> Result[Granted] {
  let offered = at.token_endpoint_auth_methods_supported
  let secret = client.secret ?? ""
  let method = client.method ?? (if secret == "" {
    "none"
  } else if offered.is_empty() or "client_secret_basic" in offered {
    "client_secret_basic"
  } else {
    "client_secret_post"
  })
  var members = grant.set("resource", resource)
  let headers: List[url.Header] = collect {
    match method {
      "none" => members["client_id"] = client.client_id
      "client_secret_post" => {
        members["client_id"] = client.client_id
        members["client_secret"] = secret
      }
      "client_secret_basic" => {
        let pair = f"{url.encode(client.client_id)}:{url.encode(secret)}"
        yield {name: "Authorization", value: "Basic " + bytes.from_text(pair).base64()}
      }
      else => return Err(error.failure(f"token endpoint authentication {method} is not supported"))
    }
  }

  let reply = post(at.token_endpoint, "application/x-www-form-urlencoded", url.form(members), headers)?
  if (reply.get("token_type")?.require(Str)?).lower() != "bearer" {
    return Err(error.failure("the authorization server issued a token that is not a bearer token"))
  }

  let renewed = if "refresh_token" in reply {
    reply.get("refresh_token")?.require(Str)?
  } else if "refresh_token" in grant {
    grant.get("refresh_token")?
  } else {
    null
  }
  Ok(
    Granted(
      issuer: at.issuer,
      resource:,
      client:,
      access_token: reply.get("access_token")?.require()?,
      refresh_token: renewed,
      scope:,
    ),
  )
}

proc url_safe(data: Bytes) -> Str {
  rx"=+$".replace(data.base64().translate("+/", "-_"), with: "")
}

proc sign_in(how: Login, at: Issuer, client: Identity, resource: Str, scope: Str?) -> Result[Granted] {
  let verifier = url_safe(random.secure_bytes(32)?)
  let state = url_safe(random.secure_bytes(32)?)
  let proof = hash.sha256(bytes.from_text(verifier)).base64().translate("+/", "-_")
  var members: Map[Str] = {
    response_type: "code",
    client_id: client.client_id,
    redirect_uri: how.redirect_uri,
    state,
    code_challenge: rx"=+$".replace(proof, with: ""),
    code_challenge_method: "S256",
    resource,
  }
  if scope != null { members["scope"] = scope }
  let endpoint = at.authorization_endpoint
  let joint = if "?" in endpoint { "&" } else { "?" }
  let visit = how.visit
  let landed = visit(endpoint + joint + url.form(members))?
  let query = rx"^[^?#]*\?([^#]*)".captures(landed)
  return Err(error.failure("the authorization server returned no parameters")) when query.is_empty()
  let answer = url.members(query[1])?
  return Err(error.failure("the authorization response has the wrong state")) when (answer.get("state") ?? "") != state
  if "iss" in answer {
    return Err(error.failure("the authorization response came from another issuer")) when answer.get("iss")? != at.issuer
  } else if at.authorization_response_iss_parameter_supported {
    return Err(error.failure("the authorization response does not name its issuer"))
  }

  if "error" in answer { return Err(error.failure(f"authorization was refused: {answer.get("error")?}")) }
  let code = answer.get("code")?
  let grant: Map[Str] = {
    grant_type: "authorization_code",
    code,
    redirect_uri: how.redirect_uri,
    code_verifier: verifier,
  }
  exchange(at, client, resource, scope, grant)
}

pure pick_scope(refused: Map[Str], known: Resource, at: Issuer, held: Granted?) -> Str? {
  var wanted = (refused.get("scope") ?? "").words()
  if held != null {
    for scope in (held.scope ?? "").words() {
      if scope not in wanted { wanted += [scope] }
    }
  }

  if wanted.is_empty() { wanted = known.scopes ?? [] }
  return null when wanted.is_empty()
  if "offline_access" in at.scopes_supported and "offline_access" not in wanted { wanted += ["offline_access"] }
  wanted.join(" ")
}

proc load(state: Path) -> Result[Granted?] {
  let kept = state / "token"
  return Ok(null) unless kept.exists()
  Ok(json.read(kept)?.require(Granted)?)
}

## The access token held for this server, if any.
export proc token(state: Path) -> Result[Str?, Error] {
  let held = load(state)?
  return Ok(null) when held == null
  Ok(held.access_token)
}

## Answer a refusal by renewing or replacing the token in `state`. `used` is
## the token that was refused; when another worker has already replaced it there
## is nothing to do. `renew` allows the refresh token to be tried first.
export proc authorize(
  how: Login,
  server: Str,
  state: Path,
  refused: Map[Str],
  used: Str?,
  renew: Bool,
) -> Result[Unit, Error] {
  let turn = fs.lock(state)?
  let held = load(state)?
  return Ok(()) when held != null and used != held.access_token
  let known = locate(server, refused)?
  var chosen = known.issuers[0]
  for issuer in known.issuers {
    for client in how.clients {
      if client.issuer == issuer { chosen = issuer }
    }
  }

  let at = issuer_metadata(chosen)?
  let same = if held != null and held.issuer == at.issuer { held } else { null }
  if same != null and renew and (refused.get("error") ?? "") != "insufficient_scope" {
    let old = same.refresh_token
    if old != null {
      let renewed = exchange(
        at,
        same.client,
        known.resource,
        same.scope,
        {grant_type: "refresh_token", refresh_token: old},
      )
      if let Ok(granted) = renewed {
        (state / "token").write_atomic(json.encode(granted)?)
        return Ok(())
      }
    }
  }

  let client = identify(how, at, state)?
  let granted = sign_in(how, at, client, known.resource, pick_scope(refused, known, at, same))?
  (state / "token").write_atomic(json.encode(granted)?)
  Ok(())
}
