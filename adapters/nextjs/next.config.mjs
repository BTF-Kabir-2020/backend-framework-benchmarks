/** @type {import('next').NextConfig} */
const nextConfig = {
  // Standalone emits a self-contained server.js plus the traced node_modules,
  // so the runtime image does not need the full build tree.
  output: "standalone",
  // The framework's default X-Powered-By header is removed: the contract says
  // not to add banner headers, and this is the framework's own opt-out.
  poweredByHeader: false,
};

export default nextConfig;
