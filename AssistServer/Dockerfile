FROM node:20-alpine

WORKDIR /app
ENV NODE_ENV=production

COPY package.json ./
RUN npm install --omit=dev --no-audit --no-fund

COPY src ./src

ENV PORT=8787
ENV DATA_DIR=/app/data
EXPOSE 8787
VOLUME ["/app/data"]

CMD ["node", "src/index.js"]
