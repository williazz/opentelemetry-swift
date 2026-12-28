import { createReadStream, existsSync, readFileSync, statSync } from "node:fs";
import type { ServerResponse } from "node:http";
import { fileURLToPath } from "node:url";
import { defineConfig, type Plugin, type ProxyOptions } from "vite";

const here = (path: string) => fileURLToPath(new URL(path, import.meta.url));
const demos: { id: string; port: number | null }[] = JSON.parse(readFileSync(here("./demos.json"), "utf8"));
const embed = here("../../packages/element/dist/otel-session-replay.js");
const staticPage = here("../static/index.html");
const fixtures = here("../../fixtures/");
const recordings = process.env.REPLAY_RECORDINGS_DIR ?? `${process.env.HOME}/.capy/work/fixture/runs`;

function pipeFile(res: ServerResponse, file: string, options?: { start: number; end: number }) {
  createReadStream(file, options)
    .on("error", () => res.destroy())
    .pipe(res);
}

function plainHtmlDemo(): Plugin {
  return {
    name: "plain-html-demo",
    configureServer(server) {
      server.watcher.add([embed, staticPage]);
      server.watcher.on("change", (file) => {
        if (file === embed || file === staticPage) server.ws.send({ type: "full-reload" });
      });
      server.middlewares.use(async (req, res, next) => {
        const path = (req.url ?? "").split("?")[0];
        if (path === "/static") {
          res.writeHead(301, { location: "/static/" }).end();
        } else if (path === "/static/" || path === "/static/index.html") {
          const html = await server.transformIndexHtml("/static/index.html", readFileSync(staticPage, "utf8"));
          res.writeHead(200, { "content-type": "text/html; charset=utf-8" }).end(html);
        } else if (path === "/static/otel-session-replay.js") {
          if (!existsSync(embed)) return res.writeHead(503, { "retry-after": "1" }).end("the embed bundle is rebuilding");
          res.writeHead(200, { "content-type": "text/javascript", "cache-control": "no-store" });
          pipeFile(res, embed);
        } else if (path === "/static/session.json.gz" || path?.startsWith("/fixtures/")) {
          const file = path === "/static/session.json.gz" ? fixtures + "replay-lab.session.json.gz" : fixtures + path.slice("/fixtures/".length);
          if (!existsSync(file) || file.includes("..")) return next();
          res.writeHead(200, { "content-type": "application/gzip" });
          pipeFile(res, file);
        } else if (path?.startsWith("/recordings/") && path.endsWith(".mp4")) {
          const run = path.slice("/recordings/".length, -".mp4".length);
          const file = `${recordings}/${run}/recording.mp4`;
          if (!/^[\w-]+$/.test(run) || !existsSync(file)) return next();
          const size = statSync(file).size;
          const range = /bytes=(\d*)-(\d*)/.exec(req.headers.range ?? "");
          if (range) {
            const start = range[1] ? Number(range[1]) : 0;
            const end = range[2] ? Number(range[2]) : size - 1;
            res.writeHead(206, { "content-type": "video/mp4", "accept-ranges": "bytes", "content-range": `bytes ${start}-${end}/${size}`, "content-length": end - start + 1 });
            pipeFile(res, file, { start, end });
          } else {
            res.writeHead(200, { "content-type": "video/mp4", "accept-ranges": "bytes", "content-length": size });
            pipeFile(res, file);
          }
        } else next();
      });
    },
  };
}

const proxy: Record<string, ProxyOptions> = {};
for (const demo of demos) {
  if (demo.port) proxy[`^/${demo.id}(/|$)`] = { target: `http://127.0.0.1:${demo.port}`, ws: true };
}

export default defineConfig({
  plugins: [plainHtmlDemo()],
  build: { rollupOptions: { input: { main: here("./index.html"), compare: here("./compare/index.html") } } },
  server: { host: "0.0.0.0", port: 5173, strictPort: true, allowedHosts: true, proxy },
});
