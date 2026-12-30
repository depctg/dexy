import Vapor

@main
enum DexyWeb {
    static func main() async throws {
        umask(0o077)
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: env["DEXY_PUBLIC"] ?? "Web/dist").resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("index.html").path) else {
            print("Build the client with npm --prefix Web run build or set DEXY_PUBLIC.")
            exit(1)
        }
        let stores = try AssignedBackend.load(env, publicDirectory: root)
        let app = try await Application.make(.production)
        app.middleware.use(WebHeaders())
        app.middleware.use(FileMiddleware(publicDirectory: root.path, defaultFile: "index.html"))
        // Authentication belongs to the deployment. Reject cross-site browser upgrades.
        app.webSocket("ws", maxFrameSize: 10_485_760, shouldUpgrade: { req in
            let host = req.headers.first(name: .host) ?? ""
            let origin = req.headers.first(name: .origin)
            let sameHost = origin == nil || origin == "https://" + host || origin == "http://" + host
            return req.eventLoop.makeSucceededFuture(sameHost ? HTTPHeaders() : nil)
        }) { _, socket in
            WebClient.attach(socket, stores: stores)
        }
        do {
            try await app.execute()
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}

private struct WebHeaders: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let response = try await next.respond(to: request)
        if request.url.path == "/manifest.webmanifest" {
            response.headers.replaceOrAdd(name: .contentType, value: "application/manifest+json")
        }
        if request.url.path == "/sign-in.html" {
            // Every sign-in navigation must pass through the deployment's access layer.
            response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        } else if ["/", "/index.html", "/sw.js", "/manifest.webmanifest"].contains(request.url.path) {
            response.headers.replaceOrAdd(name: .cacheControl, value: "no-cache")
        }
        response.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
        let policy = request.url.path == "/visualization.html"
            ? "frame-ancestors 'self'; sandbox allow-scripts"
            : "frame-ancestors 'none'"
        response.headers.replaceOrAdd(name: "Content-Security-Policy", value: policy)
        return response
    }
}
