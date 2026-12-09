import vue from "@vitejs/plugin-vue";
import { defineConfig } from "vite";

export default defineConfig({
  base: "/vue/",
  plugins: [vue({ template: { compilerOptions: { isCustomElement: (tag) => tag === "otel-session-replay" } } })],
  server: { host: "0.0.0.0", port: 5175, strictPort: true, allowedHosts: true },
});
