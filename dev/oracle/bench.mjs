// Compare the XMCP and TypeScript servers under one raw driver, so neither SDK's client is measured.
// Usage: node dev/oracle/bench.mjs [--rounds N] [--calls N] [--soak N] [--subjects FILE]
// Prints one JSON object. Runs alternate between the servers, rotating which goes first.
// FILE holds [{"name", "cwd", "command": [...]}] to compare other XSH releases or checkouts.
import { execFileSync, spawn } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { parseArgs } from "node:util";
import { createInterface } from "node:readline";
import { Agent, request as httpRequest } from "node:http";

const { values } = parseArgs({
  options: {
    rounds: { type: "string", default: "7" },
    calls: { type: "string", default: "2000" },
    soak: { type: "string", default: "20000" },
    subjects: { type: "string" },
    raw: { type: "boolean", default: false },
  },
});
const [rounds, calls, soak] = [values.rounds, values.calls, values.soak].map(Number);
const subjects = values.subjects
  ? Object.fromEntries(JSON.parse(readFileSync(values.subjects, "utf8")).map((s) => [s.name, { cwd: s.cwd, command: s.command }]))
  : {
      xmcp: { cwd: process.cwd(), command: ["xsh", "fixtures/bench.xsh"] },
      typescript: { cwd: process.cwd(), command: [process.execPath, "dev/oracle/bench-server.mjs"] },
    };
const meta = {
  "io.modelcontextprotocol/protocolVersion": "2026-07-28",
  "io.modelcontextprotocol/clientInfo": { name: "bench", version: "1" },
  "io.modelcontextprotocol/clientCapabilities": {},
};
const discover = (id) => ({ jsonrpc: "2.0", id, method: "server/discover", params: { _meta: meta } });
const greet = (id) => ({
  jsonrpc: "2.0",
  id,
  method: "tools/call",
  params: { _meta: meta, name: "greet", arguments: { name: `n${id}` } },
});
const verify = (id, reply) => {
  if (reply.id !== id || reply.result?.content?.[0]?.text !== `Hello, n${id}!`) throw new Error(JSON.stringify(reply));
};

const seconds = (clock) => clock.split(/[-:]/).reduce((total, part) => total * 60 + Number(part), 0);
// Resident memory, CPU time and context switches of a process and all its descendants.
const processes = () => {
  if (process.platform !== "linux") {
    return execFileSync("ps", ["-A", "-o", "pid=,ppid=,rss=,time="], { encoding: "utf8" })
      .trim()
      .split("\n")
      .map((line) => line.trim().split(/\s+/))
      .map(([pid, parent, rss, time]) => [pid, parent, Number(rss), seconds(time), Number(rss), 0]);
  }
  return readdirSync("/proc").filter((name) => /^[0-9]+$/.test(name)).flatMap((pid) => {
    try {
      const stat = readFileSync(`/proc/${pid}/stat`, "utf8");
      const fields = stat.slice(stat.lastIndexOf(")") + 2).split(" ");
      const status = readFileSync(`/proc/${pid}/status`, "utf8");
      const rss = /VmRSS:\s+([0-9]+)/.exec(status);
      const peak = /VmHWM:\s+([0-9]+)/.exec(status);
      let switches = 0;
      for (const task of readdirSync(`/proc/${pid}/task`)) {
        const text = readFileSync(`/proc/${pid}/task/${task}/status`, "utf8");
        for (const [, count] of text.matchAll(/ctxt_switches:\s+([0-9]+)/g)) switches += Number(count);
      }
      return [[pid, fields[1], Number(rss?.[1] ?? 0), (Number(fields[11]) + Number(fields[12])) / 100, Number(peak?.[1] ?? 0), switches]];
    } catch {
      return [];
    }
  });
};

const usage = (root) => {
  const rows = processes();
  const tree = new Set([String(root)]);
  for (let before = 0; before !== tree.size; ) {
    before = tree.size;
    for (const [pid, parent] of rows) if (tree.has(parent)) tree.add(pid);
  }
  const own = rows.filter(([pid]) => tree.has(pid));
  return {
    rss_kib: own.reduce((total, row) => total + row[2], 0),
    cpu_s: own.reduce((total, row) => total + row[3], 0),
    peak_kib: own.reduce((total, row) => total + row[4], 0),
    switches: own.reduce((total, row) => total + row[5], 0),
    processes: own.length,
  };
};

const startStdio = async ({ command, cwd }) => {
  const started = performance.now();
  const child = spawn(command[0], command.slice(1), { cwd, stdio: ["pipe", "pipe", "inherit"] });
  const waiting = new Map();
  createInterface({ input: child.stdout }).on("line", (line) => {
    const reply = JSON.parse(line);
    waiting.get(reply.id)(reply);
    waiting.delete(reply.id);
  });
  const send = (message) =>
    new Promise((resolve) => {
      waiting.set(message.id, resolve);
      child.stdin.write(JSON.stringify(message) + "\n");
    });
  const exited = new Promise((_, reject) => child.once("exit", () => reject(new Error("the server exited"))));
  exited.catch(() => {});
  await Promise.race([send(discover("first")), exited]);
  return { child, send, ready_ms: performance.now() - started, stop: () => child.stdin.end() };
};

const startHttp = async ({ command, cwd }) => {
  const started = performance.now();
  const child = spawn(command[0], [...command.slice(1), "0"], { cwd, stdio: ["ignore", "ignore", "pipe"] });
  const address = new URL(
    await new Promise((resolve, reject) => {
      createInterface({ input: child.stderr }).once("line", resolve);
      child.once("exit", () => reject(new Error("the server exited")));
    }),
  );
  const agent = new Agent({ keepAlive: true, maxSockets: 64 });
  const send = (message) =>
    new Promise((resolve, reject) => {
      const headers = {
        "content-type": "application/json",
        accept: "application/json, text/event-stream",
        "mcp-protocol-version": "2026-07-28",
        "mcp-method": message.method,
      };
      if (message.params.name) headers["mcp-name"] = message.params.name;
      const call = httpRequest(address, { method: "POST", headers, agent }, (response) => {
        let body = "";
        response.setEncoding("utf8").on("data", (part) => (body += part));
        response.on("end", () => {
          const text = response.headers["content-type"].startsWith("text/event-stream")
            ? body.split("\n").filter((line) => line.startsWith("data: ")).at(-1).slice(6)
            : body;
          resolve(JSON.parse(text));
        });
      });
      call.on("error", reject).end(JSON.stringify(message));
    });
  await send(discover("first"));
  const stop = () => {
    agent.destroy();
    child.kill();
  };
  return { child, send, ready_ms: performance.now() - started, stop };
};

const at = (sorted, fraction) => sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * fraction))];
const load = async (send, total, width) => {
  const latencies = [];
  let next = 0;
  const started = performance.now();
  await Promise.all(
    Array.from({ length: width }, async () => {
      while (next < total) {
        const id = next++;
        const sent = performance.now();
        verify(id, await send(greet(id)));
        latencies.push(performance.now() - sent);
      }
    }),
  );
  const elapsed = performance.now() - started;
  latencies.sort((a, b) => a - b);
  return {
    per_second: (total / elapsed) * 1000,
    p50_ms: at(latencies, 0.5),
    p95_ms: at(latencies, 0.95),
    p99_ms: at(latencies, 0.99),
  };
};

const median = (list) => at([...list].sort((a, b) => a - b), 0.5);
const summary = (samples) =>
  Object.fromEntries(
    Object.keys(samples[0]).map((key) => {
      const list = samples.map((sample) => sample[key]);
      const round = (value) => Number(value.toPrecision(4));
      return [key, { median: round(median(list)), min: round(Math.min(...list)), max: round(Math.max(...list)) }];
    }),
  );

const report = { node: process.version, platform: `${process.platform}-${process.arch}`, rounds, calls, soak };
for (const [transport, start] of Object.entries({ stdio: startStdio, http: startHttp })) {
  const samples = Object.fromEntries(Object.keys(subjects).map((name) => [name, []]));
  for (let round = 0; round < rounds; round++) {
    const order = Object.entries(subjects);
    order.push(...order.splice(0, round % order.length));
    for (const [name, command] of order) {
      const server = await start(command);
      const idle = usage(server.child.pid);
      const serial = await load(server.send, calls, 1);
      const wide = await load(server.send, calls, 32);
      const after = usage(server.child.pid);
      samples[name].push({
        ready_ms: server.ready_ms,
        start_cpu_ms: idle.cpu_s * 1000,
        idle_rss_mib: idle.rss_kib / 1024,
        loaded_rss_mib: after.rss_kib / 1024,
        processes: after.processes,
        peak_rss_mib: after.peak_kib / 1024,
        cpu_us_per_call: ((after.cpu_s - idle.cpu_s) * 1e6) / (2 * calls),
        switches_per_call: (after.switches - idle.switches) / (2 * calls),
        serial_per_second: serial.per_second,
        serial_p50_ms: serial.p50_ms,
        serial_p95_ms: serial.p95_ms,
        serial_p99_ms: serial.p99_ms,
        wide_per_second: wide.per_second,
        wide_p99_ms: wide.p99_ms,
      });
      server.stop();
    }
  }
  report[transport] = Object.fromEntries(Object.entries(samples).map(([name, list]) => [name, summary(list)]));
  if (values.raw) report[`${transport}_samples`] = samples;
  if (soak > 0) {
    for (const [name, command] of Object.entries(subjects)) {
      const server = await start(command);
      const rss_mib = [];
      for (let part = 0; part < 5; part++) {
        await load(server.send, soak / 5, 16);
        rss_mib.push(Math.round(usage(server.child.pid).rss_kib / 102.4) / 10);
      }
      report[transport][name].soak_rss_mib = rss_mib;
      server.stop();
    }
  }
}
console.log(JSON.stringify(report, null, 2));
