##! Call a tool from a program.
##!
##!   xsh examples/client.xsh Ada

use mcp.client

type Block = {type: Str, text: Str}

proc main(name: Str) {
  let connection = client.start(["xsh", "examples/greeter.xsh"], client.options("example", "1.0.0"))?
  let result = client.call(connection, "greet", {name})?
  for block in result.get("content")?.require(List[Block])? { print $block.text }
  client.close(connection)
}
