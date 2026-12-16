import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

export default defineConfig({
  base: "/react/",
  plugins: [react()],
  server: { host: "0.0.0.0", port: 5174, strictPort: true, allowedHosts: true },
  preview: { host: "0.0.0.0", port: 5174, strictPort: true, allowedHosts: true },
});
