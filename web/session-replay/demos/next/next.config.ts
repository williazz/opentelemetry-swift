import { fileURLToPath } from "node:url";
import type { NextConfig } from "next";

const ANY_MULTI_LABEL_HOST = "**.*";

const config: NextConfig = {
  basePath: "/next",
  allowedDevOrigins: [ANY_MULTI_LABEL_HOST],
  agentRules: false,
  devIndicators: false,
  experimental: { agentUpgrade: false },
  turbopack: { root: fileURLToPath(new URL("../..", import.meta.url)) },
};

export default config;
