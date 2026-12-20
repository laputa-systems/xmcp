##! One validated tool, for comparison with dev/oracle/bench-server.mjs.

use json
use mcp
use mcp.http
use mcp.stdio
use net

type Greet = {name: Str}

proc greet(call: mcp.Call) -> Result[Map[Any], Error] {
  let args = call.args.require(Greet)?
  Ok(mcp.text(f"Hello, {args.name}!"))
}

pure build() -> mcp.Server {
  mcp.server("bench", "1.0.0", tools: [mcp.tool("greet", "Greets", greet, input: json.schema(Greet))])
}

if ! args.is_empty() {
  let listener = net.listen("127.0.0.1", args[0] as Int)?
  eprint --flush f"http://127.0.0.1:{listener.port}/mcp"
  http.serve(build(), listener)
} else {
  stdio.serve(build())
}
