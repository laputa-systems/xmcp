##! An observable local child for the CLI's argument validation tests.

use mcp
use mcp.stdio

proc greet(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text(f"Hello, {call.args.get("name")?.require(Str)?}!"))
}

proc review(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok({messages: [{role: "user", content: {type: "text", text: call.args.get("project")?.require(Str)?}}]})
}

fp"{args[0]}".write("started")
stdio.serve(
  mcp.server(
    "cli-probe",
    "1.0.0",
    tools: [mcp.tool("greet", "Greet", greet)],
    prompts: [mcp.prompt("review", "Review", review, arguments: [mcp.Argument(name: "project", required: true)])],
  ),
)
