import { spawn } from "node:child_process";
import { readFileSync } from "node:fs";

const root = new URL("../..", import.meta.url).pathname;
const demos = JSON.parse(readFileSync(new URL("./demos.json", import.meta.url), "utf8"));
const only = process.argv.slice(2);

const children = [];
function run(name, command, args) {
  const child = spawn(command, args, { cwd: root, stdio: ["ignore", "pipe", "pipe"], env: process.env });
  const prefix = `[${name}] `;
  const forward = (stream, out) => {
    let buffer = "";
    stream.on("data", (chunk) => {
      buffer += chunk;
      const lines = buffer.split("\n");
      buffer = lines.pop();
      for (const line of lines) out.write(prefix + line + "\n");
    });
  };
  forward(child.stdout, process.stdout);
  forward(child.stderr, process.stderr);
  child.on("exit", (code) => process.stdout.write(`${prefix}exited with ${code}\n`));
  children.push(child);
}

run("embed", "pnpm", ["--filter", "@otel-session-replay/element", "exec", "esbuild", "src/define.ts", "--bundle", "--format=esm", "--minify", "--target=es2022", "--outfile=dist/otel-session-replay.js", "--watch=forever"]);
for (const demo of demos) {
  if (!demo.filter || (only.length && !only.includes(demo.id))) continue;
  run(demo.id, "pnpm", ["--filter", demo.filter, "dev"]);
}
run("gallery", "pnpm", ["--filter", "demo-gallery", "dev"]);

const stop = () => {
  for (const child of children) child.kill("SIGTERM");
  process.exit(0);
};
process.on("SIGINT", stop);
process.on("SIGTERM", stop);
