##! A server that exercises every feature for official conformance and interop.
##!
##! Usage: xsh fixtures/everything.xsh -- STATE_DIRECTORY [PORT]
##!
##! Serves stdio, or loopback HTTP when a port is given.

use fs
use json
use mcp
use mcp.http
use mcp.stdio
use net
use time

const pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="
const wave = "UklGRiYAAABXQVZFZm10IBAAAAABAAEAQB8AAAB9AAACABAAZGF0YQIAAAA="
const defaults_schema = """{
  "type": "object",
  "properties": {
    "name": {"type": "string", "description": "User name", "default": "John Doe"},
    "age": {"type": "integer", "description": "User age", "default": 30},
    "score": {"type": "number", "description": "User score", "default": 95.5},
    "status": {"type": "string", "enum": ["active", "inactive", "pending"], "default": "active"},
    "verified": {"type": "boolean", "description": "Verification status", "default": true}
  },
  "required": []
}"""
const enums_schema = """{
  "type": "object",
  "properties": {
    "untitledSingle": {"type": "string", "enum": ["option1", "option2", "option3"]},
    "titledSingle": {
      "type": "string",
      "oneOf": [
        {"const": "value1", "title": "First Option"},
        {"const": "value2", "title": "Second Option"},
        {"const": "value3", "title": "Third Option"}
      ]
    },
    "legacyEnum": {
      "type": "string",
      "enum": ["opt1", "opt2", "opt3"],
      "enumNames": ["Option One", "Option Two", "Option Three"]
    },
    "untitledMulti": {
      "type": "array",
      "minItems": 1,
      "maxItems": 3,
      "items": {"type": "string", "enum": ["option1", "option2", "option3"]}
    },
    "titledMulti": {
      "type": "array",
      "minItems": 1,
      "maxItems": 3,
      "items": {
        "anyOf": [
          {"const": "value1", "title": "First Choice"},
          {"const": "value2", "title": "Second Choice"},
          {"const": "value3", "title": "Third Choice"}
        ]
      }
    }
  },
  "required": []
}"""
const address_schema = """{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "type": "object",
  "$defs": {
    "address": {
      "$anchor": "addressDef",
      "type": "object",
      "properties": {"street": {"type": "string"}, "city": {"type": "string"}}
    }
  },
  "properties": {
    "name": {"type": "string"},
    "address": {"$ref": "#/$defs/address"},
    "contactMethod": {"type": "string", "enum": ["phone", "email"]},
    "phone": {"type": "string"},
    "email": {"type": "string"}
  },
  "allOf": [{"anyOf": [{"required": ["phone"]}, {"required": ["email"]}]}],
  "if": {"properties": {"contactMethod": {"const": "phone"}}, "required": ["contactMethod"]},
  "then": {"required": ["phone"]},
  "else": {"required": ["email"]},
  "additionalProperties": false
}"""

let state_dir = fp"{args[0]}"

proc simple_text(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text("This is a simple text response for testing."))
}

proc image(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.content([mcp.image_block(pixel.base64_decode()?, "image/png")]))
}

proc audio(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.content([mcp.audio_block(wave.base64_decode()?, "audio/wav")]))
}

proc embedded(call: mcp.Call) -> Result[Map[Any], Error] {
  let inside = mcp.text_contents("test://embedded-resource", "This is an embedded resource content.")
  Ok(mcp.content([mcp.resource_block(inside)]))
}

proc mixed(call: mcp.Call) -> Result[Map[Any], Error] {
  let inside = mcp.text_contents(
    "test://mixed-content-resource",
    json.encode({test: "data", value: 123})?,
    mime: "application/json",
  )
  Ok(
    mcp.content(
      [
        mcp.text_block("Multiple content types test:"),
        mcp.image_block(pixel.base64_decode()?, "image/png"),
        mcp.resource_block(inside),
      ],
    ),
  )
}

proc breaks(call: mcp.Call) -> Result[Map[Any], Error] {
  Err(error.failure("This tool intentionally returns an error for testing"))
}

proc with_progress(call: mcp.Call) [fs, net, process, env, time, error, io] -> Result[Map[Any], Error] {
  for step in [0.0, 50.0, 100.0] {
    mcp.progress(call, step, total: 100.0, note: f"Completed step {step} of 100")
    time.sleep(50ms)
  }

  Ok(mcp.text(json.encode(call.meta.get("progressToken") ?? 0)?))
}

proc with_logging(call: mcp.Call) [fs, net, process, env, time, error, io] -> Result[Map[Any], Error] {
  for line in ["Tool execution started", "Tool processing data", "Tool execution completed"] {
    mcp.log(call, mcp.Info, line)
    time.sleep(50ms)
  }

  Ok(mcp.text("Tool with logging executed successfully"))
}

proc needs_sampling(call: mcp.Call) -> Result[Map[Any], Error] {
  mcp.need(call, "sampling")
  Ok(mcp.text("Success"))
}

pure answer(call: mcp.Call, key: Str, member: Str) -> Str? {
  let reply = (call.input.get(key) ?? null).require(Map[Any]) ?? { |_| return null }
  let content = (reply.get("content") ?? null).require(Map[Any]) ?? { |_| return null }
  (content.get(member) ?? null).require(Str) ?? { |_| return null }
}

pure form(message: Str, member: Str, kind: Str) -> Map[Any] {
  let properties: Map[Any] = {}
  mcp.elicit(message, {type: "object", properties: properties.set(member, {type: kind}), required: [member]})
}

pure question(text: Str, tokens: Int) -> Map[Any] {
  mcp.sample({messages: [{role: "user", content: {type: "text", text}}], maxTokens: tokens})
}

proc ask_name(call: mcp.Call) -> Result[Map[Any], Error] {
  if let name = answer(call, "user_name", "name") { return Ok(mcp.text(f"Hello, {name}!")) }
  Ok(mcp.ask({user_name: form("What is your name?", "name", "string")}))
}

proc ask_sample(call: mcp.Call) -> Result[Map[Any], Error] {
  if let text = answer(call, "sample_request", "text") { return Ok(mcp.text(f"Sampling result: {text}")) }
  Ok(mcp.ask({sample_request: question("What is the capital of France?", 100)}))
}

proc ask_roots(call: mcp.Call) -> Result[Map[Any], Error] {
  if "roots_request" in call.input {
    let reply = call.input.get("roots_request")?.require(Map[Any])?
    let found = (reply.get("roots") ?? []).require(List[Any])?
    return Ok(mcp.text(f"Found {found.len()} root(s)"))
  }

  Ok(mcp.ask({roots_request: mcp.roots()}))
}

type Asking = {prompt: Str}

proc sampled(call: mcp.Call) -> Result[Map[Any], Error] {
  let given = call.args.require(Asking)?
  if let text = answer(call, "sample", "text") { return Ok(mcp.text(f"LLM response: {text}")) }
  Ok(mcp.ask({sample: question(given.prompt, 100)}))
}

proc report_form(call: mcp.Call, request: Map[Any]) -> Result[Map[Any], Error] {
  if "form" in call.input {
    let reply = call.input.get("form")?.require(Map[Any])?
    let empty: Map[Any] = {}
    let content = json.encode(reply.get("content") ?? empty)?
    let action = reply.get("action")?.require(Str)?
    return Ok(mcp.text(f"User response: action={action}, content={content}"))
  }

  Ok(mcp.ask({form: request}))
}

type Telling = {message: Str}

proc elicited(call: mcp.Call) -> Result[Map[Any], Error] {
  let given = call.args.require(Telling)?
  report_form(call, form(given.message, "response", "string"))
}

proc elicited_defaults(call: mcp.Call) -> Result[Map[Any], Error] {
  report_form(call, mcp.elicit("Please review the defaults", json.decode(defaults_schema)?.require()?))
}

proc elicited_enums(call: mcp.Call) -> Result[Map[Any], Error] {
  report_form(call, mcp.elicit("Please select options", json.decode(enums_schema)?.require()?))
}

proc mirrored(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.text(json.encode(call.args)?))
}

proc ask_with_state(call: mcp.Call) -> Result[Map[Any], Error] {
  if call.state == "request-state" and "confirm" in call.input {
    return Ok(mcp.text("state-ok: requestState validated"))
  }

  Ok(mcp.ask({confirm: form("Please confirm", "ok", "boolean")}, state: "request-state"))
}

proc ask_many(call: mcp.Call) -> Result[Map[Any], Error] {
  let complete = ["user_name", "greeting", "client_roots"] |> all { |key| key in call.input }
  if call.state == "multiple-inputs" and complete {
    let name = answer(call, "user_name", "name") ?? "unknown"
    let greeting = answer(call, "greeting", "text") ?? "Hello there!"
    let reply = call.input.get("client_roots")?.require(Map[Any])?
    let found = (reply.get("roots") ?? []).require(List[Any])?
    return Ok(mcp.text(f"Name: {name}; Greeting: {greeting}; Roots: {found.len()}"))
  }

  Ok(
    mcp.ask(
      {
        user_name: form("What is your name?", "name", "string"),
        greeting: question("Generate a greeting", 50),
        client_roots: mcp.roots(),
      },
      state: "multiple-inputs",
    ),
  )
}

type Round = {round: Int, name: Str}

proc ask_rounds(call: mcp.Call) -> Result[Map[Any], Error] {
  let at = if let state = call.state { json.decode(state)?.require(Round)? } else { Round(0, "") }
  if at.round == 1 {
    if let name = answer(call, "step1", "name") {
      return Ok(
        mcp.ask(
          {step2: form("Step 2: What is your favorite color?", "color", "string")},
          state: json.encode({round: 2, name})?,
        ),
      )
    }
  }

  if at.round == 2 {
    if let color = answer(call, "step2", "color") {
      return Ok(mcp.text(f"Multi-round complete for {at.name} who likes {color}"))
    }
  }

  Ok(mcp.ask({step1: form("Step 1: What is your name?", "name", "string")}, state: json.encode({round: 1, name: ""})?))
}

proc ask_tamperproof(call: mcp.Call) -> Result[Map[Any], Error] {
  if call.state == "tamper-test" and "confirm" in call.input { return Ok(mcp.text("integrity-ok: state verified")) }
  Ok(mcp.ask({confirm: form("Please confirm", "ok", "boolean")}, state: "tamper-test"))
}

proc ask_capable(call: mcp.Call) -> Result[Map[Any], Error] {
  guard call.input.is_empty() else {
    return Ok(mcp.text(f"capabilities-ok: received {call.input.keys().join(",")}"))
  }

  let declared = mcp.capabilities(call)
  var requests: Map[Map[Any]] = {}
  if "elicitation" in declared { requests["elicit_input"] = form("Elicitation input", "value", "string") }
  if "sampling" in declared { requests["sample_input"] = question("Sample request", 50) }
  return Ok(mcp.text("No supported capabilities declared")) when requests.is_empty()
  Ok(mcp.ask(requests, state: "capabilities-test"))
}

proc bump(name: Str) -> Result[Map[Any], Error] {
  let path = state_dir / name
  path.write((path.read_text() ?? "") + "x")
  Ok(mcp.text("Mutation triggered"))
}

proc change_tools(call: mcp.Call) -> Result[Map[Any], Error] {
  bump("tools")
}

proc change_prompts(call: mcp.Call) -> Result[Map[Any], Error] {
  bump("prompts")
}

proc change_resource(call: mcp.Call) -> Result[Map[Any], Error] {
  bump("resource")
}

type Seen = {tools: Int, prompts: Int, resource: Int}

proc watch(since: Str) -> Result[mcp.Changes, Error] {
  let now = Seen(
    tools: ((state_dir / "tools").read_text() ?? "").byte_len(),
    prompts: ((state_dir / "prompts").read_text() ?? "").byte_len(),
    resource: ((state_dir / "resource").read_text() ?? "").byte_len(),
  )
  let before = if since == "" { now } else { json.decode(since)?.require(Seen)? }
  Ok(
    mcp.Changes(
      cursor: json.encode(now)?,
      tools: now.tools != before.tools,
      prompts: now.prompts != before.prompts,
      updated: if now.resource != before.resource {
        ["test://watched-resource"]
      } else {
        []
      },
    ),
  )
}

proc static_text(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.contents([mcp.text_contents(call.name, "This is the content of the static text resource.")]))
}

proc static_binary(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.contents([mcp.blob_contents(call.name, pixel.base64_decode()?, mime: "image/png")]))
}

proc expanded(call: mcp.Call) -> Result[Map[Any], Error] {
  let id = call.args.get("id")?
  let body = json.encode({id, templateTest: true, data: f"Data for ID: {id.require(Str)?}"})?
  Ok(mcp.contents([mcp.text_contents(call.name, body, mime: "application/json")]))
}

proc simple_prompt(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(mcp.messages([mcp.message(mcp.FromUser, mcp.text_block("This is a simple prompt for testing."))]))
}

type TwoArguments = {arg1: Str, arg2: Str}

proc argued_prompt(call: mcp.Call) -> Result[Map[Any], Error] {
  let given = call.args.require(TwoArguments)?
  let text = f"Prompt with arguments: arg1='{given.arg1}', arg2='{given.arg2}'"
  Ok(mcp.messages([mcp.message(mcp.FromUser, mcp.text_block(text))]))
}

type Embeds = {resourceUri: Str}

proc embedding_prompt(call: mcp.Call) -> Result[Map[Any], Error] {
  let given = call.args.require(Embeds)?
  let inside = mcp.text_contents(given.resourceUri, "Embedded resource content for testing.")
  Ok(
    mcp.messages(
      [
        mcp.message(mcp.FromUser, mcp.resource_block(inside)),
        mcp.message(mcp.FromUser, mcp.text_block("Please process the embedded resource above.")),
      ],
    ),
  )
}

proc image_prompt(call: mcp.Call) -> Result[Map[Any], Error] {
  Ok(
    mcp.messages(
      [
        mcp.message(mcp.FromUser, mcp.image_block(pixel.base64_decode()?, "image/png")),
        mcp.message(mcp.FromUser, mcp.text_block("Please analyze the image above.")),
      ],
    ),
  )
}

proc asking_prompt(call: mcp.Call) -> Result[Map[Any], Error] {
  if let context = answer(call, "user_context", "context") {
    return Ok(mcp.messages([mcp.message(mcp.FromUser, mcp.text_block(f"Prompt with context: {context}"))]))
  }

  Ok(mcp.ask({user_context: form("What context should the prompt use?", "context", "string")}))
}

proc complete_prompt(ask: mcp.Completing) -> Result[List[Str], Error] {
  Ok(["paris", "park", "party"] |> where .starts_with(ask.value))
}

proc validated(call: mcp.Call) -> Result[Map[Any], Error] {
  mcp.structured({echo: call.args, count: call.args.len()})
}

pure object_of(name: Str, property: Map[Any]) -> Map[Any] {
  let properties: Map[Any] = {}
  {type: "object", properties: properties.set(name, property), required: [name]}
}

proc build() -> Result[mcp.Server, Error] {
  let schema = json.decode(address_schema)?.require(Map[Any])?
  let counted: Map[Any] = {
    type: "object",
    properties: {count: {type: "integer"}, echo: {type: "object"}},
    required: ["count", "echo"],
  }
  Ok(
    mcp.server(
      "xmcp-everything",
      "1.0.0",
      instructions: "Conformance fixture",
      tools: [
        mcp.tool("test_simple_text", "Tests simple text content", simple_text),
        mcp.tool("test_image_content", "Tests image content", image),
        mcp.tool("test_audio_content", "Tests audio content", audio),
        mcp.tool("test_embedded_resource", "Tests embedded resources", embedded),
        mcp.tool("test_multiple_content_types", "Tests mixed content", mixed),
        mcp.tool("test_error_handling", "Tests error handling", breaks),
        mcp.tool("test_tool_with_progress", "Tests progress notifications", with_progress),
        mcp.tool("test_tool_with_logging", "Tests log notifications", with_logging),
        mcp.tool("test_logging_tool", "Tests that logs need a log level", with_logging),
        mcp.tool("test_streaming_elicitation", "Tests a progress stream", with_progress),
        mcp.tool("test_missing_capability", "Requires sampling", needs_sampling),
        mcp.tool("test_input_required_result_elicitation", "Asks for a name", ask_name),
        mcp.tool("test_input_required_result_sampling", "Asks for a sample", ask_sample),
        mcp.tool("test_input_required_result_list_roots", "Asks for roots", ask_roots),
        mcp.tool("test_input_required_result_request_state", "Round-trips state", ask_with_state),
        mcp.tool("test_input_required_result_multiple_inputs", "Asks for three inputs", ask_many),
        mcp.tool("test_input_required_result_multi_round", "Asks twice", ask_rounds),
        mcp.tool("test_input_required_result_tampered_state", "Rejects altered state", ask_tamperproof),
        mcp.tool("test_input_required_result_capabilities", "Asks only what is declared", ask_capable),
        mcp.tool("test_sampling", "Asks the model", sampled, input: object_of("prompt", {type: "string"})),
        mcp.tool("test_elicitation", "Asks the user", elicited, input: object_of("message", {type: "string"})),
        mcp.tool("test_elicitation_sep1034_defaults", "Asks with defaults", elicited_defaults),
        mcp.tool("test_elicitation_sep1330_enums", "Asks with enums", elicited_enums),
        mcp.tool(
          "test_mirrored_header",
          "Mirrors an argument into a header",
          mirrored,
          input: object_of("region", {type: "string", "x-mcp-header": "Region"}),
        ),
        mcp.tool("test_trigger_tool_change", "Announces a tool change", change_tools),
        mcp.tool("test_trigger_prompt_change", "Announces a prompt change", change_prompts),
        mcp.tool("test_trigger_resource_update", "Announces a resource update", change_resource),
        mcp.tool("json_schema_2020_12_tool", "Validates a rich schema", validated, input: schema, output: counted),
      ],
      resources: [
        mcp.resource("test://static-text", "Static Text Resource", static_text, more: {mimeType: "text/plain"}),
        mcp.resource("test://static-binary", "Static Binary Resource", static_binary, more: {mimeType: "image/png"}),
        mcp.resource("test://watched-resource", "Watched Resource", static_text, more: {mimeType: "text/plain"}),
      ],
      templates: [
        mcp.resource_template(
          "test://template/{id}/data",
          "Resource Template",
          expanded,
          more: {
            mimeType: "application/json",
          },
        ),
      ],
      prompts: [
        mcp.prompt("test_simple_prompt", "A prompt without arguments", simple_prompt),
        mcp.prompt(
          "test_prompt_with_arguments",
          "A prompt with arguments",
          argued_prompt,
          arguments: [
            mcp.Argument(name: "arg1", required: true),
            mcp.Argument(name: "arg2", required: true),
          ],
          complete: complete_prompt,
        ),
        mcp.prompt(
          "test_prompt_with_embedded_resource",
          "A prompt with an embedded resource",
          embedding_prompt,
          arguments: [
            mcp.Argument(name: "resourceUri", required: true),
          ],
        ),
        mcp.prompt("test_prompt_with_image", "A prompt with an image", image_prompt),
        mcp.prompt("test_input_required_result_prompt", "A prompt that asks for input", asking_prompt),
      ],
      watch:,
      ttl_ms: 300000,
      shared: true,
      logs: true,
    ),
  )
}

if args.len() > 1 {
  let listener = net.listen("127.0.0.1", args[1] as Int)?
  eprint --flush f"http://127.0.0.1:{listener.port}/mcp"
  http.serve(build()?, listener)
} else {
  stdio.serve(build()?)
}
