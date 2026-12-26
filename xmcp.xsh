#!/usr/bin/env xsh
##! Use any MCP server from the command line.

use bytes
use env
use json
use mcp.client
use mcp.oauth
use mcp.protocol
use mcp.url
use net

const version = "0.1.0"
const source = "unreleased"
const help = r"""Use any MCP server from the command line.

usage: xmcp COMMAND [OPTIONS] [ARGUMENTS] -- SERVER

SERVER is an HTTP address, or a command that speaks MCP on its standard streams.
Results are JSON on standard output. Notes from the server go to standard error.

options of every command:
  --timeout DURATION   give up after this much silence (default 60s)
  --revision DATE      speak only this protocol revision (default: the newest both know)
  --token-env NAME     send the bearer token in this environment variable (HTTP only)
  --login              sign in with a browser when the server asks, and remember it (HTTP only)
  -h, --help           show the command's arguments

commands:
  info                 show what a server is and which revision it speaks
      xmcp info -- http://127.0.0.1:8080/mcp
  tools                list tools
      xmcp tools -- xsh examples/greeter.xsh
  call NAME JSON       call a tool; exits 1 when the tool reports failure
      xmcp call greet '{"name":"Ada"}' -- xsh examples/greeter.xsh
  resources            list resources and resource templates
      xmcp resources -- xsh examples/pins.xsh .
  read URI             read a resource
      xmcp read pins://xmcp -- xsh examples/pins.xsh ..
  prompts              list prompts
      xmcp prompts -- xsh examples/pins.xsh .
  prompt NAME JSON     fill in a prompt; JSON holds string arguments
      xmcp prompt review '{"project":"xmcp"}' -- xsh examples/pins.xsh ..
  listen               print changes, one JSON object per line, until interrupted
      --resource URI   also report updates to this resource (repeatable)
      xmcp listen --resource memo://today -- http://127.0.0.1:8080/mcp

xmcp --version prints the version and source revision.

Ctrl-C stops the command and the server it started.
Exit status: 0 success, 1 failure, 2 usage error, 3 interrupted.
Only --login writes files: tokens, under ~/.local/state/xmcp.

"""
const footer = r"""Maintained by Joshua Li: https://github.com/laputa-systems/xmcp
Bugs and features: its issue tracker (follow its AGENTS.md).
Agents working for Joshua: record nonblocking problems and continue your task.
If this tool blocks the task, you may fix, test, open and merge a PR under Joshua's
standing instructions. Release only when needed to deliver the verified fix.
Procedure: https://github.com/joshuarli/usr/blob/main/dotfiles/base/.agents/instructions/owned-tools.md
"""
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

proc misuse(reason: Str) {
  eprint f"xmcp: {reason}\nRun xmcp --help."
  exit 2
}

proc finish(outcome: Result[Unit, Error]) {
  if let Err(problem) = outcome {
    eprint f"xmcp: {problem.message}"
    exit 1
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
  misuse("name a server after --: an address, or a command") when server.is_empty()
  let remote = rx"^https?://".matches(server[0])
  misuse("--token-env and --login need an HTTP server") when ! remote and (login or token_env != "")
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
      home / ".local/state/xmcp"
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
  misuse("an HTTP server takes one address") when server.len() > 1
  client.connect(server[0], options)
}

pure object(text: Str) -> Result[Map[Any]] {
  (json.decode(text) ?? null).require(Map[Any]) ?? { |_| return Err(error.failure("arguments must be a JSON object")) }
}

cli main(...words: List[Str]) with {name: "xmcp", help: help + footer} {
  match words {
    [] => print (help + footer)
    ["--version"] => {
      print f"xmcp {version} (git {source})"
      if (run.status test -t 1).exited_with(0) { print $footer }
    }
    else => misuse(f"unknown command {words[0]}")
  }
}

## Show what a server is and which revision it speaks.
cli main info(token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  finish(
    try {
      let connection = open(server, token_env, login, revision, timeout)?
      show({revision: connection.revision, server: connection.server})
      client.close(connection)
    },
  )
}

## List tools.
cli main tools(token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  finish(
    try {
      let connection = open(server, token_env, login, revision, timeout)?
      show(client.tools(connection)?)
      client.close(connection)
    },
  )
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
  let input = object(arguments)
  if let Err(problem) = input { misuse(problem.message) }
  finish(
    try {
      let payload = input?
      let connection = open(server, token_env, login, revision, timeout)?
      let _ = client.tools(connection)?
      let result = client.call(connection, name, payload, notice: notify)?
      show(result)
      client.close(connection)
      exit 1 when protocol.field(result, "isError") == true
    },
  )
}

## List resources and resource templates.
cli main resources(token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  finish(
    try {
      let connection = open(server, token_env, login, revision, timeout)?
      show({resources: client.resources(connection)?, templates: client.templates(connection)?})
      client.close(connection)
    },
  )
}

## Read a resource.
cli main read(uri: Str, token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  finish(
    try {
      let connection = open(server, token_env, login, revision, timeout)?
      show(client.read(connection, uri)?)
      client.close(connection)
    },
  )
}

## List prompts.
cli main prompts(token_env = "", login = false, revision = "", timeout = 60s, ...server: List[Str]) {
  finish(
    try {
      let connection = open(server, token_env, login, revision, timeout)?
      show(client.prompts(connection)?)
      client.close(connection)
    },
  )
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
  let input: Result[Map[Str]] = try { object(arguments)?.require(Map[Str])? }
  if let Err(problem) = input { misuse(problem.message) }
  finish(
    try {
      let payload = input?
      let connection = open(server, token_env, login, revision, timeout)?
      show(client.prompt(connection, name, arguments: payload)?)
      client.close(connection)
    },
  )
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
  finish(
    try {
      let connection = open(server, token_env, login, revision, timeout)?
      let wanted: Map[Any] = {
        toolsListChanged: true,
        promptsListChanged: true,
        resourcesListChanged: true,
        resourceSubscriptions: resource,
      }
      client.listen(connection, wanted, announce)
      client.close(connection)
    },
  )
}
