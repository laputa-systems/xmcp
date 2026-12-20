// Drive an XMCP server with the official v1 TypeScript client (2025-11-25).
// Usage: node dev/oracle/legacy-client-against-xmcp.mjs URL | COMMAND [ARGS...]
import assert from "node:assert/strict";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import {
  CreateMessageRequestSchema,
  ElicitRequestSchema,
  ListRootsRequestSchema,
  LoggingMessageNotificationSchema,
  ResourceUpdatedNotificationSchema,
  ToolListChangedNotificationSchema,
} from "@modelcontextprotocol/sdk/types.js";

const [command, ...args] = process.argv.slice(2);
const client = new Client(
  { name: "oracle-v1", version: "1.0.0" },
  { capabilities: { elicitation: {}, sampling: {}, roots: {} } },
);
client.setRequestHandler(ElicitRequestSchema, async (request) => {
  const [name] = Object.keys(request.params.requestedSchema.properties);
  return { action: "accept", content: { [name]: { name: "Ada", color: "green", ok: true }[name] } };
});
client.setRequestHandler(CreateMessageRequestSchema, async () => ({
  role: "assistant",
  model: "oracle",
  content: { type: "text", text: "Paris" },
}));
client.setRequestHandler(ListRootsRequestSchema, async () => ({ roots: [{ uri: "file:///tmp", name: "tmp" }] }));

const timeout = (ms, name) =>
  new Promise((_, reject) => setTimeout(reject, ms, new Error(`${name}: timed out`)).unref());
const passed = [];
const check = async (name, body) => {
  await Promise.race([body(), timeout(10_000, name)]);
  passed.push(name);
};
const notified = (schema) =>
  new Promise((resolve) => client.setNotificationHandler(schema, (message) => resolve(message.params)));
const text = (result) => result.content[0].text;
const call = (name, args = {}, options) => client.callTool({ name, arguments: args }, undefined, options);

const transport = /^https?:/.test(command)
  ? new StreamableHTTPClientTransport(new URL(command))
  : new StdioClientTransport({ command, args, stderr: "inherit" });
await client.connect(transport);
try {
  await check("initializes", () => {
    assert.equal(client.getServerVersion().name, "xmcp-everything");
    assert.ok(client.getServerCapabilities().tools);
  });
  await check("pings", () => client.ping());
  await check("lists and calls tools without modern members", async () => {
    const listed = await client.listTools();
    assert.ok(listed.tools.length > 20);
    for (const member of ["resultType", "ttlMs", "cacheScope"]) assert.ok(!(member in listed));
    assert.equal(text(await call("test_simple_text")), "This is a simple text response for testing.");
  });
  await check("streams progress", async () => {
    const seen = [];
    await call("test_tool_with_progress", {}, { onprogress: (update) => seen.push(update.progress) });
    assert.deepEqual(seen, [0, 50, 100]);
  });
  await check("sends logs at the chosen level", async () => {
    const logged = notified(LoggingMessageNotificationSchema);
    await client.setLoggingLevel("info");
    await call("test_tool_with_logging");
    assert.equal((await logged).level, "info");
  });
  await check("asks the client while a call runs", async () => {
    assert.equal(text(await call("test_input_required_result_elicitation")), "Hello, Ada!");
    assert.equal(text(await call("test_input_required_result_sampling")), "Sampling result: Paris");
    assert.equal(text(await call("test_input_required_result_list_roots")), "Found 1 root(s)");
    assert.equal(text(await call("test_input_required_result_multi_round")), "Multi-round complete for Ada who likes green");
  });
  await check("reads resources and reports a missing one", async () => {
    assert.equal((await client.listResources()).resources.length, 3);
    const read = await client.readResource({ uri: "test://static-text" });
    assert.match(read.contents[0].text, /static text resource/);
    await assert.rejects(client.readResource({ uri: "test://nope" }), (error) => error.code === -32002);
  });
  await check("gets prompts and completes arguments", async () => {
    const prompt = await client.getPrompt({ name: "test_simple_prompt" });
    assert.equal(prompt.messages.length, 1);
    const { completion } = await client.complete({
      ref: { type: "ref/prompt", name: "test_prompt_with_arguments" },
      argument: { name: "arg1", value: "par" },
    });
    assert.equal(completion.values.length, 3);
  });
  await check("notifies list changes and subscribed resources", async () => {
    const changed = notified(ToolListChangedNotificationSchema);
    const updated = notified(ResourceUpdatedNotificationSchema);
    await client.subscribeResource({ uri: "test://watched-resource" });
    await call("test_trigger_tool_change");
    await call("test_trigger_resource_update");
    await changed;
    assert.equal((await updated).uri, "test://watched-resource");
    await client.unsubscribeResource({ uri: "test://watched-resource" });
  });
  await check("cancels a call", async () => {
    const abort = new AbortController();
    const slow = call("test_tool_with_progress", {}, { signal: abort.signal });
    abort.abort();
    await assert.rejects(slow);
    await client.ping();
  });
} finally {
  await client.close();
}
console.log(`${passed.length} checks passed: ${passed.join("; ")}`);
