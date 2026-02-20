# Serve Angular app with NGINX
FROM nginx:alpine
RUN rm /etc/nginx/conf.d/default.conf
# Copy nginx config from parent services directory
COPY nginx.conf /etc/nginx/conf.d/default.conf
# Copy Angular app dist files
COPY threejs-model-viewer/dist/threejs-model-viewer/ /usr/share/nginx/html/
