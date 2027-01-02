FROM swift:6.2-noble AS swift-build
WORKDIR /src
COPY Package.swift Package.resolved ./
COPY Packages/DexyCore/Package.swift Packages/DexyCore/
RUN --mount=type=cache,id=roxy-swiftpm,target=/root/.cache/org.swift.swiftpm,sharing=locked \
    swift package resolve --force-resolved-versions

# Cache third-party dependencies and DexyCore independently of host changes.
RUN mkdir -p Server Dexy/Session Dexy/SessionPlugins && \
    mkdir -p Packages/DexyCore/Sources/DexyCore Packages/DexyCore/Tests/DexyCoreTests && \
    touch Packages/DexyCore/Sources/DexyCore/Placeholder.swift Server/main.swift && \
    swift build --target Vapor -c release -debug-info-format none -j 3 --disable-automatic-resolution && \
    rm Packages/DexyCore/Sources/DexyCore/Placeholder.swift
COPY Packages/DexyCore/Sources Packages/DexyCore/Sources
RUN swift build --target DexyCore -c release -debug-info-format none -j 3 --disable-automatic-resolution && \
    rm Server/main.swift
COPY Dexy/Session Dexy/Session
COPY Dexy/SessionPlugins Dexy/SessionPlugins
COPY Server Server
RUN swift build -c release -debug-info-format none -j 3 --disable-automatic-resolution && \
    strip --strip-unneeded .build/release/DexyWeb && \
    mv .build/release/DexyWeb /usr/local/bin/dexy-web
# Include the ELF interpreter as well as every linked shared library.
RUN ldd /usr/local/bin/dexy-web | awk '\
    $2 == "=>" { if ($3 == "not") exit 1; print $3 } \
    $1 ~ /^\// { print $1 }' > /runtime-libs

# The library list is stable across most host edits. Keep the runtime layer
# independent of both the executable and the JavaScript bundle.
FROM swift:6.2-noble AS runtime
COPY --from=swift-build /runtime-libs /
RUN mkdir /rootfs && \
    xargs -a /runtime-libs cp -L --parents -t /rootfs && \
    strip --strip-unneeded /rootfs/usr/lib/swift/linux/*.so && \
    cp -a --parents /etc/nsswitch.conf /etc/passwd /etc/group /etc/localtime \
        /etc/ssl/certs/ca-certificates.crt /etc/ssl/openssl.cnf /usr/lib/ssl/cert.pem \
        /usr/lib/ssl/openssl.cnf /usr/share/zoneinfo /usr/share/swift/LICENSE.txt \
        /usr/share/common-licenses /usr/share/doc/*/copyright /rootfs && \
    install -d -m 1777 /rootfs/tmp && install -d -o 10001 -g 10001 /rootfs/data

FROM node:24-slim AS ui
WORKDIR /src
COPY Web/package*.json ./
RUN --mount=type=cache,id=roxy-npm,target=/root/.npm npm ci --no-audit --no-fund
COPY Web/tsconfig.json Web/vite.config.ts Web/index.html ./
COPY Web/src src
COPY Web/public public
RUN npm run build

FROM scratch
COPY --from=runtime /rootfs/ /
WORKDIR /app
COPY --link --from=swift-build /usr/local/bin/dexy-web /usr/local/bin/
COPY --link --from=ui /src/dist Web/dist
USER 10001:10001
ARG DEXY_DEFAULT_MODEL=gpt-6.3-astra
ARG DEXY_DEFAULT_EFFORT=medium
ENV PATH=/usr/local/bin DEXY_DATA=/data DEXY_DEFAULT_MODEL=${DEXY_DEFAULT_MODEL} DEXY_DEFAULT_EFFORT=${DEXY_DEFAULT_EFFORT}
EXPOSE 8080
ENTRYPOINT ["dexy-web", "serve", "--hostname", "0.0.0.0"]
