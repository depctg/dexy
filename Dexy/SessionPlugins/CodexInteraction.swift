import DexyCore
import Foundation

struct CodexInteraction {
    private enum Content {
        case approval(title: String, command: String?, reason: String?, decisions: [ApprovalChoice: String])
        case input([InputQuestion])
    }

    let requestID: BackendRequestID
    let turnID: String
    let fileItemKey: String?
    private var content: Content
    private var revision: UUID?

    init?(_ message: CodexMessage, fileChange: String?) {
        guard let requestID = message.requestID, let params = message.params,
              let turnID = params["turnId"] as? String, !turnID.isEmpty,
              let sessionID = params["threadId"] as? String, !sessionID.isEmpty,
              let itemID = params["itemId"] as? String, !itemID.isEmpty else { return nil }
        self.requestID = requestID
        self.turnID = turnID
        let fileKey = message.method == "item/fileChange/requestApproval" ? "\(turnID)/\(itemID)" : nil
        fileItemKey = fileKey
        revision = fileKey.map { _ in UUID() }

        switch message.method {
        case "item/commandExecution/requestApproval":
            guard let approval = Self.commandApproval(params) else { return nil }
            content = approval
        case "item/fileChange/requestApproval":
            let description = Self.details(params["reason"] as? String, (params["grantRoot"] as? String).map { "Requested path \($0)" })
            var decisions: [ApprovalChoice: String] = [.reject: "decline"]
            if fileChange != nil { decisions[.approve] = "accept" }
            content = .approval(title: "File Change Approval", command: fileChange, reason: description, decisions: decisions)
        case "item/tool/requestUserInput":
            guard let questions = Self.questions(params["questions"]) else { return nil }
            content = .input(questions)
        default:
            return nil
        }
    }

    func message(resolution: String? = nil) -> AppMessage {
        switch content {
        case let .approval(title, command, reason, decisions):
            let choices: [ApprovalChoice] = [.reject, .cancel, .approve].filter { decisions[$0] != nil }
            let notice = fileItemKey != nil && command == nil ? Self.details(reason, "Patch details are unavailable.") : reason
            return .approval(command: command, reason: notice, prompt: ApprovalPrompt(
                id: requestID.key, title: title, choices: choices, revision: revision, resolution: resolution
            ))
        case let .input(questions):
            return .inputRequest(InputPrompt(id: requestID.key, questions: questions, resolution: resolution))
        }
    }

    func reply(for action: SessionReply) -> BackendInteractionReply? {
        guard action.id == requestID.key else { return nil }
        switch (content, action) {
        case let (.approval(_, _, _, decisions), .approval(_, choice, shownRevision)):
            guard shownRevision == revision, let decision = decisions[choice] else { return nil }
            return .decision(id: requestID, value: decision)
        case let (.input(questions), .input(_, answers)):
            guard answers.count == questions.count, questions.allSatisfy({ question in
                guard let answer = answers[question.id], !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return false
                }
                return question.options.isEmpty || question.allowsOther || question.options.contains { $0.label == answer }
            }) else { return nil }
            return .input(id: requestID, answers: answers)
        default:
            return nil
        }
    }

    mutating func updateFileChange(_ patch: String?) -> Bool {
        guard fileItemKey != nil, case let .approval(title, command, reason, decisions) = content, command != patch else { return false }
        var choices = decisions
        choices[.approve] = patch == nil ? nil : "accept"
        content = .approval(title: title, command: patch, reason: reason, decisions: choices)
        revision = UUID()
        return true
    }

    private static func commandApproval(_ params: [String: Any]) -> Content? {
        let command = params["command"] as? String
        let reason = params["reason"] as? String
        let choices: [String]?
        if let offered = params["availableDecisions"], !(offered is NSNull) {
            guard let list = offered as? [Any],
                  list.allSatisfy({ $0 is String || $0 is [String: Any] }) else { return nil }
            choices = list.compactMap { $0 as? String }
        } else {
            choices = nil
        }
        var decisions: [ApprovalChoice: String] = [:]
        if choices?.contains("accept") ?? true { decisions[.approve] = "accept" }
        if choices?.contains("decline") ?? true {
            decisions[.reject] = "decline"
        } else if choices?.contains("cancel") == true {
            decisions[.cancel] = "cancel"
        }
        guard !decisions.isEmpty else { return nil }

        var extra: String?
        if let permissions = params["additionalPermissions"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: permissions, options: [.prettyPrinted, .sortedKeys]) {
            extra = String(decoding: data, as: UTF8.self)
        }
        if let network = params["networkApprovalContext"] as? [String: Any] {
            guard let host = network["host"] as? String, !host.isEmpty else { return nil }
            let networkProtocol = network["protocol"] as? String
            let destination = networkProtocol.map { "\($0.uppercased()) · \(host)" } ?? host
            return .approval(title: "Network Access Approval", command: nil, reason: details(destination, reason, extra), decisions: decisions)
        }
        if let context = params["networkApprovalContext"], !(context is NSNull) { return nil }

        switch params["kind"] as? String {
        case "writeStdin":
            guard command?.isEmpty == false else { return nil }
            return .approval(title: "Terminal Input Approval", command: command, reason: details(reason, extra), decisions: decisions)
        case "humanCommand", "command", nil:
            guard command?.isEmpty == false else { return nil }
            return .approval(title: "Command Approval", command: command, reason: details(reason, extra), decisions: decisions)
        default:
            return nil
        }
    }

    private static func questions(_ value: Any?) -> [InputQuestion]? {
        guard let list = value as? [[String: Any]], !list.isEmpty else { return nil }
        var seen: Set<String> = []
        var result: [InputQuestion] = []
        for question in list {
            guard let id = question["id"] as? String, !id.isEmpty, seen.insert(id).inserted,
                  let text = question["question"] as? String else { return nil }
            var options: [InputQuestion.Option] = []
            var labels: Set<String> = []
            let offered: [[String: Any]]
            if let value = question["options"], !(value is NSNull) {
                guard let values = value as? [[String: Any]] else { return nil }
                offered = values
            } else {
                offered = []
            }
            for option in offered {
                guard let label = option["label"] as? String, !label.isEmpty,
                      labels.insert(label).inserted else { return nil }
                options.append(.init(label: label, detail: option["description"] as? String ?? ""))
            }
            result.append(InputQuestion(
                id: id, header: question["header"] as? String ?? "", question: text,
                options: options, allowsOther: question["isOther"] as? Bool ?? false,
                isSecret: question["isSecret"] as? Bool ?? false
            ))
        }
        return result
    }

    private static func details(_ parts: String?...) -> String? {
        let description = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return description.isEmpty ? nil : description
    }
}
