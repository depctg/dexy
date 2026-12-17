FROM swift:6.2-noble AS swift-build
WORKDIR /src
COPY Package.swift Package.resolved ./
COPY Packages/DexyCore/Package.swift Packages/DexyCore/
RUN swift package resolve --force-resolved-versions
RUN mkdir -p Server Dexy/Session Dexy/SessionPlugins && \
    mkdir -p Packages/DexyCore/Sources/DexyCore Packages/DexyCore/Tests/DexyCoreTests && \
    touch Packages/DexyCore/Sources/DexyCore/Placeholder.swift Server/main.swift && \
    swift build --target Vapor -c release -j 3 --disable-automatic-resolution && \
    rm Server/main.swift Packages/DexyCore/Sources/DexyCore/Placeholder.swift
COPY Packages/DexyCore/Sources Packages/DexyCore/Sources
COPY Dexy Dexy
COPY Server Server
RUN swift build -c release -j 3 --disable-automatic-resolution && cp .build/release/DexyWeb /usr/local/bin/dexy-web

FROM node:24-slim AS ui
WORKDIR /src
COPY Web/package*.json ./
RUN npm ci
COPY Web .
RUN npm run build

FROM swift:6.2-noble-slim
WORKDIR /app
COPY --from=swift-build /usr/local/bin/dexy-web /usr/local/bin/
COPY --from=ui /src/dist Web/dist
RUN mkdir /data && chown 10001:10001 /data
USER 10001:10001
ARG DEXY_DEFAULT_MODEL=gpt-6.3-astra
ARG DEXY_DEFAULT_EFFORT=medium
ENV DEXY_DATA=/data DEXY_DEFAULT_MODEL=${DEXY_DEFAULT_MODEL} DEXY_DEFAULT_EFFORT=${DEXY_DEFAULT_EFFORT}
EXPOSE 8080
ENTRYPOINT ["dexy-web", "serve", "--hostname", "0.0.0.0"]
