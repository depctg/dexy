import Foundation
import Synchronization
import Testing
@testable import DexyCore

struct CodexConnectionTests {
    @Test func closingTheSessionClosesItsActiveReaderOnlyOnce() async throws {
        let sessionTransport = CloseTrackingTransport()
        let readerTransport = CloseTrackingTransport()
        let session = CodexConnection(transport: sessionTransport)
        let reader = CodexConnection(transport: readerTransport, receivesEvents: false)

        try await session.addReader(reader, id: UUID())
        await session.close()
        await reader.close()

        #expect(sessionTransport.closeCount == 1)
        #expect(readerTransport.closeCount == 1)
    }
}

private final class CloseTrackingTransport: BackendTransport {
    private let closes = Mutex(0)

    var closeCount: Int { closes.withLock { $0 } }

    func send(_ frame: Data) async throws {}
    func receive() async throws -> Data { throw BackendConnectionError.closed }
    func close() { closes.withLock { $0 += 1 } }
}
