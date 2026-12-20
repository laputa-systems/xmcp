##! An application-defined stdio server using the XMCP tool registry.

use stdio
use wire

let count_schema: Map[Any] = {
  type: "object",
  properties: {bytes: {type: "integer"}},
  required: ["bytes"],
  additionalProperties: false,
}
let even_schema: Map[Any] = {
  type: "object",
  properties: {even: {type: "boolean"}},
  required: ["even"],
  additionalProperties: false,
}

type TextRequest = {text: Str}

type NumberRequest = {value: Int}

pure decode_text(arguments: Map[Any]) -> Result[TextRequest] {
  let text = (arguments.get("text") ?? null).require(Str) ?? { |_|
    return Err(error.failure("Expected a text argument"))
  }
  return Err(error.failure("Expected one text argument")) when arguments.len() != 1
  Ok({text})
}

pure text_bytes(input: TextRequest) -> Int { input.text.byte_len() }

pure encode_count(output: Int) -> wire.ToolResult {
  let structured: Map[Any] = {bytes: output}
  {text: f"{output} bytes", structured, failed: false}
}

pure invoke_text_bytes(arguments: Map[Any]) -> Result[wire.ToolResult] {
  wire.apply_tool(arguments, decode_text, text_bytes, encode_count)
}

pure decode_number(arguments: Map[Any]) -> Result[NumberRequest] {
  let value = (arguments.get("value") ?? null).require(Int) ?? { |_|
    return Err(error.failure("Expected an integer argument"))
  }
  return Err(error.failure("Expected one integer argument")) when arguments.len() != 1
  Ok({value})
}

pure is_even(input: NumberRequest) -> Bool { input.value % 2 == 0 }

pure encode_even(output: Bool) -> wire.ToolResult {
  let structured: Map[Any] = {even: output}
  {text: if output { "even" } else { "odd" }, structured, failed: false}
}

pure invoke_is_even(arguments: Map[Any]) -> Result[wire.ToolResult] {
  wire.apply_tool(arguments, decode_number, is_even, encode_even)
}

let tools: List[wire.Tool] = [
  {
    name: "text_bytes",
    description: "Count the UTF-8 bytes in text.",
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
    output_schema: count_schema,
    invoke: invoke_text_bytes,
  },
  {
    name: "is_even",
    description: "Tell whether an integer is even.",
    input_schema: {
      type: "object",
      properties: {
        value: {
          type: "integer",
        },
      },
      required: [
        "value",
      ],
      additionalProperties: false,
    },
    output_schema: even_schema,
    invoke: invoke_is_even,
  },
]
stdio.serve(tools)
