FROM node:24.22.3-alpine AS deps
WORKDIR /app
COPY package*.json ./
RUN npm ci --omit=dev

FROM node:24.22.3-alpine
WORKDIR /app

ARG GIT_SHA=dev
ARG BUILD_TIME=unknown
ARG GITHUB_USER=ramsharancse-alt
ENV GIT_SHA=$GIT_SHA \
    BUILD_TIME=$BUILD_TIME \
    GITHUB_USER=$GITHUB_USER \
    NODE_ENV=production

RUN addgroup -S appgroup && adduser -S appuser -G appgroup

COPY --from=deps /app/node_modules ./node_modules
COPY package*.json ./
COPY src ./src
COPY migrations ./migrations

USER appuser

EXPOSE 3000

HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- http://localhost:3000/health || exit 1

CMD ["node", "src/index.js"]