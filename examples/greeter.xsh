##! The smallest useful MCP server.
##!
##!   xsh xmcp.xsh call greet '{"name":"Ada"}' -- xsh examples/greeter.xsh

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
