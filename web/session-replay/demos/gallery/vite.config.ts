import { readFileSync, existsSync, createReadStream } from "node:fs";
import { fileURLToPath } from "node:url";
import { defineConfig, type Plugin, type ProxyOptions } from "vite";

const here = (path: string) => fileURLToPath(new URL(path, import.meta.url));
const demos: { id: string; port: number | null }[] = JSON.parse(readFileSync(here("./demos.json"), "utf8"));
const embed = here("../../packages/element/dist/otel-session-replay.js");
const staticPage = here("../static/index.html");
const fixtures = here("../../fixtures/");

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
          res.writeHead(200, { "content-type": "text/javascript", "cache-control": "no-store" });
          createReadStream(embed).pipe(res);
        } else if (path === "/static/session.json.gz" || path?.startsWith("/fixtures/")) {
          const file = path === "/static/session.json.gz" ? fixtures + "replay-lab.session.json.gz" : fixtures + path.slice("/fixtures/".length);
          if (!existsSync(file) || file.includes("..")) return next();
          res.writeHead(200, { "content-type": "application/gzip" });
          createReadStream(file).pipe(res);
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
  server: { host: "0.0.0.0", port: 5173, strictPort: true, allowedHosts: true, proxy },
});
