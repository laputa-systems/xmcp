// The official v2 SDK as a server for XMCP's client.
// Usage: node dev/oracle/server.mjs stdio | http PORT
import { createServer } from "node:http";
import { McpServer, createMcpHandler, inputRequired } from "@modelcontextprotocol/server";
import { serveStdio } from "@modelcontextprotocol/server/stdio";
import { toNodeHandler } from "@modelcontextprotocol/node";
import { z } from "zod";

const build = () => {
  const server = new McpServer({ name: "oracle", version: "1.0.0" }, { instructions: "reference peer" });
  server.registerTool(
    "add",
    {
      description: "Adds",
      inputSchema: z.object({ a: z.number(), b: z.number() }),
      outputSchema: z.object({ sum: z.number() }),
    },
    async ({ a, b }) => ({ content: [{ type: "text", text: String(a + b) }], structuredContent: { sum: a + b } }),
  );
  server.registerTool("fail", { description: "Fails", inputSchema: z.object({}) }, async () => {
    throw new Error("on purpose");
  });
  server.registerTool("ask", { description: "Asks", inputSchema: z.object({}) }, async (_, ctx) => {
    const answer = ctx.mcpReq.inputResponses?.who;
    if (answer) return { content: [{ type: "text", text: `hello ${answer.content.name}` }] };
    return inputRequired({
      inputRequests: {
        who: inputRequired.elicit({
          message: "Who?",
          requestedSchema: { type: "object", properties: { name: { type: "string" } }, required: ["name"] },
        }),
      },
    });
  });
  server.registerTool("count", { description: "Reports progress", inputSchema: z.object({}) }, async (_, ctx) => {
    const progressToken = ctx.mcpReq._meta?.progressToken;
    for (let progress = 1; progress <= 3; progress++) {
      await ctx.mcpReq.notify({ method: "notifications/progress", params: { progressToken, progress, total: 3 } });
    }
    return { content: [{ type: "text", text: "done" }] };
  });
  server.registerTool("hang", { description: "Never ends", inputSchema: z.object({}) }, async (_, ctx) => {
    const progressToken = ctx.mcpReq._meta?.progressToken;
    await ctx.mcpReq.notify({ method: "notifications/progress", params: { progressToken, progress: 1 } });
    await new Promise((resolve) => ctx.mcpReq.signal.addEventListener("abort", resolve));
    console.error("hang aborted");
    return { content: [] };
  });
  server.registerResource("note", "memo://note", { mimeType: "text/plain" }, async (uri) => ({
    contents: [{ uri: uri.href, text: "remember", mimeType: "text/plain" }],
  }));
  server.registerPrompt(
    "greet",
    { description: "Greets", argsSchema: z.object({ name: z.string() }) },
    ({ name }) => ({ messages: [{ role: "user", content: { type: "text", text: `Greet ${name}` } }] }),
  );
  return server;
};

const [mode, port] = process.argv.slice(2);
if (mode === "http") {
  const handler = toNodeHandler(createMcpHandler(build));
  const http = createServer((request, response) => handler(request, response));
  http.listen(Number(port), "127.0.0.1", () => console.error(`http://127.0.0.1:${http.address().port}/mcp`));
} else {
  serveStdio(build);
}
