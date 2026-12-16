import Vapor

@main
enum DexyWeb {
    static func main() async throws {
        umask(0o077)
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: env["DEXY_PUBLIC"] ?? "Web/dist").standardizedFileURL
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("index.html").path) else {
            print("Build the client with npm --prefix Web run build or set DEXY_PUBLIC.")
            exit(1)
        }
        let directory = URL(fileURLWithPath: env["DEXY_DATA"] ?? ".dexy-web").standardizedFileURL
        guard !directory.path.hasPrefix(root.path + "/"), directory != root else { throw Abort(.badRequest) }
        let stores = try AssignedBackend.load(env)
        let app = try await Application.make(.production)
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
