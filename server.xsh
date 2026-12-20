##! Default executable: bounded stdio and the original echo fixture.

use stdio
use wire

pure decode_echo(arguments: Map[Any]) -> Result[Str] {
  let content = arguments.get("text") ?? null
  let value = content.require(Str) ?? { |_| return Err(error.failure("Expected a text argument")) }
  return Err(error.failure("Expected one text argument of at most 8192 bytes")) when arguments.len() != 1 or value.byte_len() > 8192
  Ok(value)
}

pure echo(arguments: Map[Any]) -> Result[wire.ToolResult] {
  let text = decode_echo(arguments)?
  Ok({text, structured: null, failed: false})
}

let tools: List[wire.Tool] = [
  {
    name: "echo",
    description: "Return the supplied fixture text.",
    input_schema: {
      type: "object",
      properties: {
        text: {
          type: "string",
        },
      },
      required: [
        "text",
      ],
      additionalProperties: false,
    },
    invoke: echo,
    output_schema: null,
  },
]
stdio.serve(tools)
