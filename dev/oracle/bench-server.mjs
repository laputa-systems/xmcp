// One validated tool, for comparison with fixtures/bench.xsh.
// Usage: node dev/oracle/bench-server.mjs [PORT]
import { createServer } from "node:http";
import { McpServer, createMcpHandler } from "@modelcontextprotocol/server";
import { serveStdio } from "@modelcontextprotocol/server/stdio";
import { toNodeHandler } from "@modelcontextprotocol/node";
import { z } from "zod";

const build = () => {
  const server = new McpServer({ name: "bench", version: "1.0.0" });
  server.registerTool("greet", { description: "Greets", inputSchema: z.object({ name: z.string() }) }, async ({ name }) => ({
    content: [{ type: "text", text: `Hello, ${name}!` }],
  }));
  return server;
};

const [port] = process.argv.slice(2);
if (port) {
  const handler = toNodeHandler(createMcpHandler(build));
  const http = createServer((request, response) => handler(request, response));
  http.listen(Number(port), "127.0.0.1", () => console.error(`http://127.0.0.1:${http.address().port}/mcp`));
} else {
  serveStdio(build);
}
