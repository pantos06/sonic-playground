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

# Start the server
CMD ["node", "dist/api.js"]

