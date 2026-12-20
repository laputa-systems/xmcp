// The official v1 SDK (2025-11-25) as a server for XMCP's client.
// Usage: node dev/oracle/legacy-server.mjs stdio | http PORT
import { randomUUID } from "node:crypto";
import { createServer } from "node:http";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { StreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/streamableHttp.js";
import { z } from "zod";

const build = () => {
  const server = new McpServer({ name: "oracle", version: "1.0.0" }, { instructions: "reference peer" });
  server.registerTool(
    "add",
    { description: "Adds", inputSchema: { a: z.number(), b: z.number() }, outputSchema: { sum: z.number() } },
    async ({ a, b }) => ({ content: [{ type: "text", text: String(a + b) }], structuredContent: { sum: a + b } }),
  );
  server.registerTool("fail", { description: "Fails" }, async () => {
    throw new Error("on purpose");
  });
  server.registerTool("ask", { description: "Asks" }, async () => {
    const answer = await server.server.elicitInput({
      message: "Who?",
      requestedSchema: { type: "object", properties: { name: { type: "string" } }, required: ["name"] },
    });
    return { content: [{ type: "text", text: `hello ${answer.content.name}` }] };
  });
  server.registerTool("count", { description: "Reports progress" }, async (extra) => {
    const progressToken = extra._meta?.progressToken;
    for (let progress = 1; progress <= 3; progress++) {
      await extra.sendNotification({ method: "notifications/progress", params: { progressToken, progress, total: 3 } });
    }
    return { content: [{ type: "text", text: "done" }] };
  });
  server.registerTool("hang", { description: "Never ends" }, async (extra) => {
    const progressToken = extra._meta?.progressToken;
    await extra.sendNotification({ method: "notifications/progress", params: { progressToken, progress: 1 } });
    await new Promise((resolve) => extra.signal.addEventListener("abort", resolve));
    console.error("hang aborted");
    return { content: [] };
  });
  server.registerResource("note", "memo://note", { mimeType: "text/plain" }, async (uri) => ({
    contents: [{ uri: uri.href, text: "remember", mimeType: "text/plain" }],
  }));
  server.registerPrompt("greet", { description: "Greets", argsSchema: { name: z.string() } }, ({ name }) => ({
    messages: [{ role: "user", content: { type: "text", text: `Greet ${name}` } }],
  }));
  return server;
};

const [mode, port] = process.argv.slice(2);
if (mode === "http") {
  const sessions = new Map();
  const http = createServer(async (request, response) => {
    const known = sessions.get(request.headers["mcp-session-id"]);
    if (known) return known.handleRequest(request, response);
    const transport = new StreamableHTTPServerTransport({
      sessionIdGenerator: randomUUID,
      onsessioninitialized: (id) => sessions.set(id, transport),
    });
    await build().connect(transport);
    return transport.handleRequest(request, response);
  });
  http.listen(Number(port), "127.0.0.1", () => console.error(`http://127.0.0.1:${http.address().port}/mcp`));
} else {
  await build().connect(new StdioServerTransport());
}
