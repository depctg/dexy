import Foundation

indirect enum AppMessage: Equatable {
    case text(author: String, body: String)
    case markdown(author: String, body: AttributedString)
    case activity(command: String, status: String, output: String?)
    case reasoning(String)
    case approval(command: String?, reason: String?)
    case preview(AppPreview)
    case group([AppMessage])
    case unsupported(type: String, payload: String)
    case error(String)
}

struct AppPreview: Equatable {
    let title: String
    let text: String
}

struct TranscriptEntry: Identifiable, Equatable {
    let id: String
    var message: AppMessage
}
