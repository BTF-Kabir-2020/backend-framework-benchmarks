FROM node:22-bookworm-slim AS deps

WORKDIR /app
COPY package.json ./
# No package-lock is committed: the versions in package.json are exact, so
# `npm install` resolves the same tree and writes the lock inside the image.
RUN npm install --omit=dev --no-audit --no-fund

FROM node:22-bookworm-slim

WORKDIR /app
ENV NODE_ENV=production

COPY --from=deps /app/node_modules ./node_modules
COPY package.json server.js ./

ENV PORT=8080
EXPOSE 8080
CMD ["node", "server.js"]
