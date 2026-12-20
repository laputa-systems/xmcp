##! Use any MCP server from the command line.
##!
##! SERVER is an HTTP address, or a command that speaks MCP on its standard
##! streams. Results are JSON on standard output.
##!
##!   xsh xmcp.xsh tools -- xsh examples/greeter.xsh
##!   xsh xmcp.xsh call greet '{"name":"Ada"}' -- xsh examples/greeter.xsh
##!   xsh xmcp.xsh read memo://today -- http://127.0.0.1:8080/mcp

use bytes
use env
use hash
use json
use mcp.client
use mcp.oauth
use mcp.protocol
use mcp.url
use net

const version = "0.1.0"
const landing_port = 8976
const landing_page = "Signed in. You can close this page."

## Wait for the browser to come back from the authorization page.
proc visit(address: Str) -> Result[Str, Error] {
  let listener = net.listen("127.0.0.1", landing_port)?
  eprint --flush f"Open this address to sign in:\n\n  {address}\n"
  loop {
    let connection = listener.accept(timeout: 5m)?
    let head = (connection.recv(16384, timeout: 10s) ?? b"").utf8() ?? ""
    let found = rx"^GET (/callback\?[^ ]*) HTTP/1\.[01]\r\n".captures(head)
    let page = if found.is_empty() { "Not found." } else { landing_page }
    let status = if found.is_empty() { "404 Not Found" } else { "200 OK" }
    let length = page.byte_len()
    let reply = f"HTTP/1.1 {status}\r\nContent-Type: text/plain\r\nContent-Length: {length}\r\nConnection: close\r\n\r\n{page}"
    let _ = connection.send(bytes.from_text(reply), timeout: 10s)
    let _ = connection.close()
    return Ok(f"http://127.0.0.1:{landing_port}{found[1]}") unless found.is_empty()
  }
}

proc show(value: Any) {
  print (json.encode(value, pretty: true)?)
  Ok(())
}

proc notify(note: Map[Any]) -> Result[Bool, Error] {
  eprint --flush (json.encode(note)?)
  Ok(true)
}

proc announce(note: Map[Any]) -> Result[Bool, Error] {
  print --flush (json.encode(note)?)
  Ok(true)
}

proc open(
  server: List[Str],
  token_env: Str,
  login: Bool,
  revision: Str,
  timeout: Duration,
) -> Result[client.Connection] {
  return Err(error.failure("name a server: an address, or a command after --")) when server.is_empty()
  let remote = rx"^https?://".matches(server[0])
  return Err(error.failure("--token-env and --login need an HTTP server")) when ! remote and (login or token_env != "")
  var headers: Map[Str] = {}
  if token_env != "" { headers["Authorization"] = f"Bearer {env.get(token_env)?}" }
  let home = env.path("HOME")?
  let options = client.options(
    "xmcp",
    version,
    headers:,
    login: if login {
      oauth.login(visit, f"http://127.0.0.1:{landing_port}/callback")
    } else {
      null
    },
    state: if login {
      home / ".local/state/xmcp" / hash.sha256(bytes.from_text(server[0])).hex()
    } else {
      null
    },
    revision: if revision == "" {
      null
    } else {
      revision
    },
    quiet: timeout,
  )
  return client.start(server, options) unless remote
  return Err(error.failure("an HTTP server takes one address")) when server.len() > 1
  client.connect(server[0], options)
}

pure object(text: Str) -> Result[Map[Any]] {
  json.decode(text)?.require()
}

## Show what a server is and which revision it speaks.
cli main info(token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  let connection = open(server, token_env, login, revision, timeout)?
  show({revision: connection.revision, server: connection.server})
  client.close(connection)
}

## List tools.
cli main tools(token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  let connection = open(server, token_env, login, revision, timeout)?
  show(client.tools(connection)?)
  client.close(connection)
}

## Call a tool with a JSON object of arguments. Exits 1 when the tool fails.
cli main call(
  name: Str,
  arguments: Str,
  token_env = "",
  login = false,
  revision = "",
  timeout = 60s,
  ...server: List[Str],
) {
  let connection = open(server, token_env, login, revision, timeout)?
  let _ = client.tools(connection)?
  let result = client.call(connection, name, object(arguments)?, notice: notify)?
  show(result)
  client.close(connection)
  exit 1 when protocol.field(result, "isError") == true
}

## List resources and resource templates.
cli main resources(token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  let connection = open(server, token_env, login, revision, timeout)?
  show({resources: client.resources(connection)?, templates: client.templates(connection)?})
  client.close(connection)
}

## Read a resource.
cli main read(uri: Str, token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  let connection = open(server, token_env, login, revision, timeout)?
  show(client.read(connection, uri)?)
  client.close(connection)
}

## List prompts.
cli main prompts(token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  let connection = open(server, token_env, login, revision, timeout)?
  show(client.prompts(connection)?)
  client.close(connection)
}

## Fill in a prompt with a JSON object of string arguments.
cli main prompt(
  name: Str,
  arguments: Str,
  token_env = "",
  login = false,
  revision = "",
  timeout = 60s,
  ...server: List[Str],
) {
  let connection = open(server, token_env, login, revision, timeout)?
  show(client.prompt(connection, name, arguments: object(arguments)?.require()?)?)
  client.close(connection)
}

## Print change notifications, one JSON object per line, until interrupted.
cli main listen(
  resource: List[Str] = [],
  token_env = "",
  login = false,
  revision = "",
  timeout = 60s,
  ...server: List[Str],
) {
  let connection = open(server, token_env, login, revision, timeout)?
  let wanted: Map[Any] = {
    toolsListChanged: true,
    promptsListChanged: true,
    resourcesListChanged: true,
    resourceSubscriptions: resource,
  }
  client.listen(connection, wanted, announce)
  client.close(connection)
}
