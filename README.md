# xmcp

Model Context Protocol servers and clients in [XSH](https://github.com/laputa-systems/xsh). One small
library covers both sides over stdio and Streamable HTTP, and `xmcp.xsh` uses any MCP server from a
terminal. Nothing but the XSH runtime is needed to run it: no Node.js, Python or packages.

It speaks protocol revision [2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28) and, to
older peers, [2025-11-25](https://modelcontextprotocol.io/specification/2025-11-25). As a client it also
accepts a server that announces
[2025-06-18](https://modelcontextprotocol.io/specification/2025-06-18).
[What is covered](docs/parity.md) and [how that was checked](docs/qualification.md) are written down
separately.

## Set up

`dev/acquire` downloads the XSH release that [sources.lock.json](sources.lock.json) pins, checks its
SHA-256, and prints the directory it is in. It needs the network once.

```sh
export PATH="$(dev/acquire):$PATH"
xsh xmcp.xsh call greet '{"name":"Ada"}' -- xsh examples/greeter.xsh
```

A program elsewhere finds the library through the module path:

```sh
XSH_MODULE_PATH=/path/to/xmcp xsh my-server.xsh
```

## Write a server

This is all of [examples/greeter.xsh](examples/greeter.xsh):

```xsh
use json
use mcp
use mcp.stdio

type Greet = {name: Str}

proc greet(call: mcp.Call) -> Result[Map[Any], Error] {
  let args = call.args.require(Greet)?
  Ok(mcp.text(f"Hello, {args.name}!"))
}

proc main() {
  let greeting = mcp.tool("greet", "Greet someone by name.", greet, input: json.schema(Greet))
  stdio.serve(mcp.server("greeter", "1.0.0", tools: [greeting]))
}
```

`json.schema(Greet)` derives the schema clients see from the type the handler reads, so the two cannot
disagree. Arguments that break the schema never reach the handler. A schema written by hand works too: it is
an ordinary `Map[Any]`, checked in full as JSON Schema 2020-12 when the server starts, and a keyword that
cannot be enforced is refused rather than ignored.

A handler is an ordinary `proc`. One that fails or crashes ends only its own call. It may do what its effects
allow, and it must not print, because standard output carries the protocol. It returns one of these:

| Reply | Meaning |
| --- | --- |
| `mcp.text(…)`, `mcp.content([…])` | Text, images, audio, links and embedded resources |
| `mcp.structured(value)?` | A typed value, checked against the tool's `output` schema |
| `mcp.failed("…")`, or any `Err` | The tool failed, and the model sees why |
| `mcp.ask({…}, state:)` | Ask the user or the client's model, then run again with `call.input` |
| `Err(mcp.Refusal.…)` | A protocol error, such as an unknown resource |

While it runs, a handler can report `mcp.progress`, send `mcp.log`, and stop when `mcp.canceled(call)?`.
[examples/pins.xsh](examples/pins.xsh) is a complete read-only application with typed results, a resource
template, completion and a prompt.

## Serve over HTTP

```xsh
use mcp
use mcp.http
use net

proc hello(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text("hello"))
}

proc main() {
  let server = mcp.server("hello", "1.0.0", tools: [mcp.tool("hello", "Say hello.", hello)])
  http.serve(server, net.listen("127.0.0.1", 8080)?)
}
```

The server listens where you tell it. It refuses requests whose `Host` or `Origin` is not in `hosts`, which
is loopback unless you change it. Put a TLS proxy in front of anything that leaves the machine.

`http.protect(resource, issuers, verify, scopes:)` makes the server an OAuth resource server. It publishes
the metadata clients look for and answers 401 and 403 with the challenges they act on. Your `verify` decides
whether a token is good and must check that it was issued for this resource. The `subject` it returns is who
the caller is: sessions and multi-round calls belong to it. A tool made with `scope: "write"` is listed and can be
called only when the `scopes` it returns hold `write`.

`front:` lets an application answer its own paths on the same listener, such as a health check or a page. It is a
`proc(request: http.Request) -> Result[http.Response?, Error]`, and null leaves the request to the MCP endpoint. It
runs before the gate and must judge its own callers.

## Call a server

```xsh
use mcp.client

proc main() {
  let connection = client.start(["xsh", "examples/greeter.xsh"], client.options("example", "1.0.0"))?
  for tool in client.tools(connection)? { print (tool.get("name")?.require(Str)?) }
  let reply = client.call(connection, "greet", {name: "Ada"})?
  print (reply.get("content")?.require(List[Map[Str]])?[0].get("text")?)
  client.close(connection)
}
```

`client.connect(url, options)` does the same over HTTP. The client finds the newest revision both sides
speak, unless `revision:` names one. Pass `answer:` with the `capabilities:` it supports to let servers ask
questions, `notice:` to receive progress and logs, and `login:` with a private `state:` directory to sign in
with OAuth. Tokens are kept apart for each address. What a server sends is untrusted data: the client never runs, opens or obeys any of it.

A call fails with `client.Fault`: `Replied` with the server's code, `Status` for an HTTP status, `TimedOut`,
`Canceled`, `Closed` or `Malformed`.

## Use one from a terminal

```sh
xsh xmcp.xsh tools -- http://127.0.0.1:8080/mcp
xsh xmcp.xsh read pins://xmcp -- xsh examples/pins.xsh ..
```

`xsh xmcp.xsh --help` describes every command.

## Develop

```sh
export PATH="$(dev/acquire):$PATH" XSH_PREPARED_CACHE=off
xsh dev/check-runtime.xsh
xsht check .
xsht lint .
xsht test
```

The [qualification record](docs/qualification.md) has the commands for the official SDKs and the conformance
suite, which need Node.js during development only. Open work is in the [roadmap](docs/roadmap.md).

Licensed under [MIT](LICENSE).
