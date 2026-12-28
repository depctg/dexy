import DexyCore
import Foundation

// The list socket also receives changes to sessions owned by other clients.
// Coalesce a burst into one reload, retaining one more if a change arrives
// while a paginated snapshot is being read.
@MainActor
extension SessionEnvironment {
    func observeSessions(on target: TargetServer, startingWith initial: any AgentBackend,
                         reconnect: Bool = true,
                         onDisconnect: @escaping () -> Void = {},
                         onDeletion: @escaping (String) -> Void = { _ in },
                         refresh: (any AgentBackend) async -> Void) async {
        var backend = initial
        while true {
            let (changes, output) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            var connected = true
            let reader = Task { [backend] in
                defer {
                    connected = false
                    onDisconnect()
                    output.finish()
                }
                do {
                    for try await frame in backend.events {
                        guard let sessionID = frame.sessionID else { continue }
                        if case .sessionLifecycle(.deleted) = frame.event {
                            onDeletion(sessionID)
                            try? await interruptedReplies.remove(for: target, threadID: sessionID)
                        }
                        switch frame.event {
                        case .sessionLifecycle, .sessionNameChanged: output.yield(())
                        default: break
                        }
                    }
                } catch {
                    if let problem = error as? BackendConnectionError, !Task.isCancelled {
                        recordProtocolError(problem, for: target)
                    }
                }
            }
            for await _ in changes {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
                guard connected else { break }
                await refresh(backend)
            }
            reader.cancel()
            await backend.close()
            guard reconnect else { return }
            var delay = 1
            while true {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                do {
                    backend = try await connect(to: target)
                    break
                } catch {
                    delay = min(30, delay * 2)
                }
            }
            if !Task.isCancelled { await refresh(backend) }
        }
    }
}
