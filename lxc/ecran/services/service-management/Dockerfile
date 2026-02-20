# Dockerfile for service-management Node.js API server
FROM node:20-alpine

WORKDIR /app

# Copy the compiled dist directory
COPY dist/ ./dist/

# Install production dependencies
COPY package.json ./
RUN npm install --only=production

# Create logs directory
RUN mkdir -p /app/logs

# Expose API and WebSocket ports
EXPOSE 3000 4401

# Set environment variables
ENV API_PORT=3000
ENV WS_PORT=4401
ENV NODE_ENV=development
ENV SERVICES_CONFIG_PATH=/app/dist/services.json
ENV LOGS_DIR=/app/logs
ENV CONTAINER_HOST=10.0.3.100
ENV CONTAINER_PORT=2375

# Install curl for healthcheck (lightweight)
RUN apk add --no-cache curl

# Health check using /health endpoint
HEALTHCHECK --interval=10s --timeout=5s --start-period=30s --retries=3 \
  CMD curl -f http://localhost:3000/health || exit 1

# Start the server
CMD ["node", "dist/api.js"]

