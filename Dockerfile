FROM node:24-alpine AS build

WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . .
RUN npm run build

FROM node:24-alpine

ENV NODE_ENV=production

WORKDIR /app

COPY package*.json ./
RUN npm ci --omit=dev

COPY --from=build /app/dist ./dist

ARG GIT_SHA
ARG BUILD_DATE
ENV GIT_SHA=${GIT_SHA}
ENV BUILD_DATE=${BUILD_DATE}

USER node
EXPOSE 3000
CMD ["node", "dist/main"]

# À remplacer par VOTRE dépôt avant le premier push : ce lien donne ensuite à la CI le droit de pousser dans le paquet
LABEL org.opencontainers.image.source="https://github.com/<vous>/<dépôt>"
