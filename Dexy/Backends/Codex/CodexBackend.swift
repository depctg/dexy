import Foundation

struct CodexBackend: Sendable {
    let connection: CodexConnection
    let serverVersion: String?

    static func connect(transport: any BackendTransport, clientVersion: String) async throws -> Self {
        let connection = CodexConnection(transport: transport)
        await connection.start()

        do {
            let params = InitializeParams(clientInfo: .init(name: "dexy", title: "Dexy", version: clientVersion))
            let reply = try await connection.request("initialize", params: params, as: InitializeReply.self)
            try await connection.notify("initialized", params: EmptyParams())
            return Self(connection: connection, serverVersion: reply.serverVersion)
        } catch {
            await connection.close()
            throw error
        }
    }

    var events: AsyncThrowingStream<Data, any Error> { connection.events }

    func close() async {
        await connection.close()
    }

    private struct InitializeParams: Encodable {
        struct ClientInfo: Encodable {
            let name: String
            let title: String
            let version: String
        }

        let clientInfo: ClientInfo
    }

    private struct InitializeReply: Decodable {
        let userAgent: String

        var serverVersion: String? {
            guard let product = userAgent.split(separator: " ").first,
                  let version = product.split(separator: "/").last,
                  product.contains("/"), version.count <= 32,
                  version.utf8.first.map({ (48...57).contains($0) }) == true,
                  version.utf8.allSatisfy({ byte in
                      (48...57).contains(byte) || (65...90).contains(byte) ||
                      (97...122).contains(byte) || [43, 45, 46].contains(byte)
                  }) else { return nil }
            return String(version)
        }
    }

    private struct EmptyParams: Encodable {}
}
