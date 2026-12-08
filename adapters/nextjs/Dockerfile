FROM node:22-bookworm-slim AS deps

WORKDIR /app
COPY package.json ./
# No package-lock is committed: the versions in package.json are exact, so
# `npm install` resolves the same tree and writes the lock inside the image.
RUN npm install --no-audit --no-fund

FROM node:22-bookworm-slim AS build

WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY . .

ENV NEXT_TELEMETRY_DISABLED=1
RUN npm run build

FROM node:22-bookworm-slim AS run

WORKDIR /app
ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    PORT=8080 \
    HOSTNAME=0.0.0.0

# `output: "standalone"` traces exactly the files the server needs, so the
# runtime image carries no build toolchain and no full node_modules tree.
COPY --from=build /app/.next/standalone ./
COPY --from=build /app/.next/static ./.next/static

EXPOSE 8080
CMD ["node", "server.js"]
