import Foundation

public enum BackendConnectionError: LocalizedError {
    case timeout
    case network(URLError.Code?)
    case invalidResponse
    case eventBufferFull
    case frameTooLarge
    case missingPath
    case sessionInUse
    case rejected(Int)
    case closed

    public var errorDescription: String? {
        switch self {
        case .timeout, .network(.timedOut):
            "The server didn’t respond in time."
        case .network(.badServerResponse), .network(.userAuthenticationRequired):
            "The server didn’t accept the connection. Check the endpoint and credentials."
        case .network(.appTransportSecurityRequiresSecureConnection), .network(.secureConnectionFailed),
             .network(.serverCertificateUntrusted), .network(.serverCertificateHasBadDate),
             .network(.serverCertificateHasUnknownRoot), .network(.serverCertificateNotYetValid):
            "Dexy couldn’t establish a trusted connection to the server."
        case .network:
            "Dexy couldn’t reach the server. Check the endpoint and network settings."
        case .invalidResponse:
            "The server returned an unreadable response."
        case .eventBufferFull:
            "The server sent events faster than Dexy could process them."
        case .frameTooLarge:
            "The server’s reply was too large to receive."
        case .missingPath:
            "The file or directory couldn’t be found on this server."
        case .sessionInUse:
            "Another Codex client has this session open for writing. Close it there to continue here."
        case let .rejected(code):
            "The server rejected the request (\(code))."
        case .closed:
            "The connection is closed."
        }
    }

    static func transportFailure(_ error: any Error) -> Self {
        // A receive-queue overflow is distinct from an unreachable server.
        if let failure = error as? Self, case .eventBufferFull = failure { return failure }
        let urlError = (error as? URLError)?.code
        let problem = error as NSError
        let underlying = problem.userInfo[NSUnderlyingErrorKey] as? NSError
        let sizeError = [problem, underlying].compactMap { $0 }.contains { cause in
            cause.domain == NSPOSIXErrorDomain && cause.code == Int(POSIXErrorCode.EMSGSIZE.rawValue)
        }
        return sizeError || urlError == .dataLengthExceedsMaximum ? .frameTooLarge : .network(urlError)
    }
}
