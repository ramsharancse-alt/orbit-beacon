FROM node:24.22.3-alpine AS deps
WORKDIR /app
COPY package*.json ./
RUN npm ci --omit=dev

FROM node:24.22.3-alpine
WORKDIR /app
ENV NODE_ENV=production
RUN addgroup -S appgroup && adduser -S appuser -G appgroup
COPY --from=deps /app/node_modules ./node_modules
COPY package*.json ./
COPY src ./src
USER appuser
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
  CMD node -e "const fs=require('fs'); const age=Date.now()-fs.statSync('/tmp/worker.heartbeat').mtimeMs; process.exit(age < 30000 ? 0 : 1)"
CMD ["node", "src/index.js"]