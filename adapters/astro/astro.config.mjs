// language: JavaScript (ESM), file: astro.config.mjs, target: Astro 5 + @astrojs/node
//
// output: 'server' makes every route on-demand. adapter node in standalone mode
// emits dist/server/entry.mjs, a plain Node HTTP server that reads HOST and PORT
// from the environment - no Astro CLI at runtime.
//
// compressHTML is off because the contract compares response bytes; Astro's HTML
// compression does not touch endpoint responses, but leaving it off removes a
// second compression path from the picture.
import { defineConfig } from 'astro/config';
import node from '@astrojs/node';

export default defineConfig({
  output: 'server',
  adapter: node({ mode: 'standalone' }),
  compressHTML: false,
  server: { host: true },
  devToolbar: { enabled: false },
});
