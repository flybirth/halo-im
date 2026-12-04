FROM node:20-alpine AS build
WORKDIR /workspace
COPY admin-web/package*.json ./admin-web/
RUN cd admin-web && npm install --no-audit --no-fund
COPY admin-web ./admin-web
RUN cd admin-web && npm run build

FROM nginx:1.27-alpine
COPY admin-web/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /workspace/admin-web/dist /usr/share/nginx/html/admin-web
EXPOSE 80
