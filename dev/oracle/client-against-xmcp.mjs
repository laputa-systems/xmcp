// Drive an XMCP server with the official TypeScript client, pinned to one revision.
// Usage: node dev/oracle/client-against-xmcp.mjs URL | COMMAND [ARGS...]
import assert from "node:assert/strict";
import { Client, StreamableHTTPClientTransport } from "@modelcontextprotocol/client";
import { StdioClientTransport } from "@modelcontextprotocol/client/stdio";

const revision = "2026-07-28";
const [command, ...args] = process.argv.slice(2);
const client = new Client(
  { name: "oracle", version: "1.0.0" },
  {
    capabilities: { elicitation: { form: {} }, sampling: {}, roots: {} },
    versionNegotiation: { mode: { pin: revision } },
  },
);
client.setRequestHandler("elicitation/create", async (request) => {
  const [name] = Object.keys(request.params.requestedSchema.properties);
  const value = { name: "Ada", color: "green", ok: true, value: "v", context: "c" }[name];
  return { action: "accept", content: { [name]: value } };
});
client.setRequestHandler("sampling/createMessage", async () => ({
  role: "assistant",
  model: "oracle",
  content: { type: "text", text: "Paris" },
}));
client.setRequestHandler("roots/list", async () => ({ roots: [{ uri: "file:///tmp", name: "tmp" }] }));

const timeout = (ms, name) =>
  new Promise((_, reject) => setTimeout(reject, ms, new Error(`${name}: timed out`)).unref());
const passed = [];
const check = async (name, body) => {
  await Promise.race([body(), timeout(10_000, name)]);
  passed.push(name);
};
const text = (result) => result.content[0].text;
const call = (name, args = {}, options) => client.callTool({ name, arguments: args }, options);

const transport = /^https?:/.test(command)
  ? new StreamableHTTPClientTransport(new URL(command))
  : new StdioClientTransport({ command, args, stderr: "inherit" });
await client.connect(transport);
try {
  await check("negotiates the pinned revision", () => {
    assert.equal(client.getProtocolEra(), "modern");
    assert.equal(client.getNegotiatedProtocolVersion(), revision);
    assert.equal(client.getServerVersion().name, "xmcp-everything");
  });
  await check("lists tools", async () => {
    const { tools } = await client.listTools();
    assert.ok(tools.some((tool) => tool.name === "test_simple_text"));
  });
  await check("calls tools", async () => {
    assert.equal(text(await call("test_simple_text")), "This is a simple text response for testing.");
    const mixed = await call("test_multiple_content_types");
    assert.deepEqual(mixed.content.map((block) => block.type), ["text", "image", "resource"]);
  });
  await check("reports tool failure as a result", async () => {
    const result = await call("test_error_handling");
    assert.equal(result.isError, true);
  });
  await check("validates arguments and structured output", async () => {
    const bad = await call("json_schema_2020_12_tool", { name: "Ada" });
    assert.equal(bad.isError, true);
    const good = await call("json_schema_2020_12_tool", { email: "ada@example.com" });
    assert.deepEqual(good.structuredContent, { count: 1, echo: { email: "ada@example.com" } });
  });
  await check("streams progress", async () => {
    const seen = [];
    await call("test_tool_with_progress", {}, { onprogress: (update) => seen.push(update.progress) });
    assert.deepEqual(seen, [0, 50, 100]);
  });
  await check("rejects unknown tools", () => assert.rejects(call("missing"), (error) => error.code === -32602));
  await check("completes multi-round calls", async () => {
    assert.equal(text(await call("test_input_required_result_elicitation")), "Hello, Ada!");
    assert.equal(text(await call("test_input_required_result_sampling")), "Sampling result: Paris");
    assert.equal(text(await call("test_input_required_result_list_roots")), "Found 1 root(s)");
    assert.equal(text(await call("test_input_required_result_multi_round")), "Multi-round complete for Ada who likes green");
    assert.equal(text(await call("test_input_required_result_tampered_state")), "integrity-ok: state verified");
  });
  await check("reads resources and templates", async () => {
    const { resources } = await client.listResources();
    assert.equal(resources.length, 3);
    const { resourceTemplates } = await client.listResourceTemplates();
    assert.equal(resourceTemplates.length, 1);
    const read = await client.readResource({ uri: "test://template/a%20b/data" });
    assert.equal(JSON.parse(read.contents[0].text).id, "a b");
    await assert.rejects(client.readResource({ uri: "test://nope" }), (error) => error.code === -32602);
  });
  await check("gets and completes prompts", async () => {
    const { prompts } = await client.listPrompts();
    assert.equal(prompts.length, 5);
    const prompt = await client.getPrompt({
      name: "test_prompt_with_arguments",
      arguments: { arg1: "x", arg2: "y" },
    });
    assert.equal(prompt.messages[0].content.text, "Prompt with arguments: arg1='x', arg2='y'");
    const { completion } = await client.complete({
      ref: { type: "ref/prompt", name: "test_prompt_with_arguments" },
      argument: { name: "arg1", value: "par" },
    });
    assert.deepEqual(completion.values, ["paris", "park", "party"]);
  });
  await check("runs calls concurrently and cancels one", async () => {
    const abort = new AbortController();
    const slow = call("test_tool_with_progress", {}, { signal: abort.signal });
    const quick = await call("test_simple_text");
    assert.equal(quick.isError, false);
    abort.abort();
    await assert.rejects(slow);
    assert.equal(text(await call("test_simple_text")), "This is a simple text response for testing.");
  });
  await check("delivers subscribed changes", async () => {
    let changed;
    const arrived = new Promise((resolve) => (changed = resolve));
    client.setNotificationHandler("notifications/tools/list_changed", () => changed());
    const subscription = await client.listen({ toolsListChanged: true });
    await call("test_trigger_tool_change");
    await arrived;
    await subscription.close();
  });
} finally {
  await client.close();
}
console.log(`${passed.length} checks passed: ${passed.join("; ")}`);
