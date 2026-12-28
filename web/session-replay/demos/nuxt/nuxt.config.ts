export default defineNuxtConfig({
  compatibilityDate: "2026-12-01",
  ssr: true,
  devtools: { enabled: false },
  telemetry: false,
  app: {
    baseURL: "/nuxt/",
    head: { title: "Session replay: Nuxt", htmlAttrs: { lang: "en" } },
  },
  css: ["~/assets/style.css"],
  devServer: { host: "0.0.0.0", port: 5179, allowedHosts: true, errorChannel: "/nuxt/__nuxt_dev__/error" },
  vue: { compilerOptions: { isCustomElement: (tag) => tag === "otel-session-replay" } },
});
