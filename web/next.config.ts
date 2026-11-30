import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // The Docker image runs Next's standalone server.js (as macroom does).
  output: "standalone",
  // No X-Powered-By header: it says nothing useful to visitors.
  poweredByHeader: false,
};

export default nextConfig;
