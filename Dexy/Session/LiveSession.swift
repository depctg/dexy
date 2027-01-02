import DexyCore
import Foundation
import Observation

@MainActor
protocol SessionEnvironment: AnyObject {
    var interruptedReplies: InterruptedReplyStore { get }
    func connect(to target: TargetServer) async throws -> any AgentBackend
    func recordProtocolError(_ error: BackendConnectionError, for target: TargetServer)
}

@MainActor
@Observable
final class LiveSession {
    let target: TargetServer
    private(set) var archived: Bool
    private(set) var deleted = false

    // A prepared thread must use the connection which started it.
    struct PreparedSession {
        let backend: any AgentBackend
        let session: BackendSession
    }

    private var prepared: PreparedSession?
    let isTemporary: Bool
    let observeOnly: Bool
    private let initialThreadID: String?
    private let initialTitle: String
    private let initialDirectory: String?
    private let newChatOptions: BackendTurnOptions?
    private(set) var thread: BackendSession?
    private(set) var entries: [TranscriptEntry] = []
    private(set) var hasEntries = false
    private(set) var activeTurnID: String?
    private var activeTurnStartedAt: Date?
    private var awaitingTurnStart: String?
    private var threadName: String?
    private var status = SessionStatus()
    private(set) var capabilities: BackendCapabilities = []
    private(set) var connected = false
    private(set) var connecting = true
    private(set) var sending = false
    private(set) var startingCommand = false
    private var stoppingTurnID: String?
    private(set) var notice: String?
    private var openingIssue: SessionOpenIssue?
    private var activeTurnCheckError: String?
    private var receivedTurnState = false
    private var savedHistoryOnly = false
    private var observesExternalWriter = false
    private(set) var historyUnavailable = false
    private(set) var savedRefreshFailed = false
    private(set) var nextCursor: String?
    private var earlierBuffer: [BackendMessage] = []
    private var earlierTurn: String?
    private(set) var editRevision = UUID()
    private enum Replacement { case pending, notified, confirmed }
    @ObservationIgnored private var replacement: Replacement?
    private(set) var earlierTurnInfo: EarlierTurn?
    private(set) var sendingReplies: Set<String> = []
    private(set) var images: [DraftImage] = []
    private(set) var files: [DraftFile] = []
    private(set) var models: [BackendModel] = []
    private(set) var loadingModels = false
    private(set) var modelLoadError: String?
    private(set) var pendingOptions: BackendTurnOptions?
    private(set) var updatingWorkspace = false
    private(set) var slashCommands: [BackendSlashCommand] = []
    var statusPresentation: SessionStatusSection?
    private(set) var loadingEarlier = false
    private(set) var loadingRecent = false
    @ObservationIgnored private var latestPageBytes = 0
    private var commandTurnID: String?
    var draft = ""

    @ObservationIgnored private var transcript: any SessionPlugin {
        didSet { publishTranscriptState() }
    }
    @ObservationIgnored private var entriesUpdate: Task<Void, Never>?
    @ObservationIgnored private var presentedRevision = 0
    @ObservationIgnored private var presentedActiveTurn: String?
    @ObservationIgnored private var backend: (any AgentBackend)?
    @ObservationIgnored private weak var diagnosticStore: (any SessionEnvironment)?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var generationSettingsRevision = 0
    @ObservationIgnored private var modelLoadID = UUID()
    @ObservationIgnored private var stagedTranscript: (any SessionPlugin)?
    @ObservationIgnored private var savedFinishedTurns: Set<String> = []
    @ObservationIgnored private var savedUpdates: Task<Void, Never>?
    @ObservationIgnored private var eventStreamEnded = false
    #if os(iOS)
    @ObservationIgnored private let turnAlert = SessionTurnAlert()
    #else
    @ObservationIgnored var recentPageOptions: (lazyOutput: Bool, lazyToolOutput: Bool)?
    @ObservationIgnored var onCompletion: ((BackendTurn) -> Void)?
    @ObservationIgnored var onRevert: ((_ local: Bool) -> Void)?
    #endif
    @ObservationIgnored private var submittingTurn = false

    init(target: TargetServer, threadID: String?, title: String, archived: Bool, directory: String? = nil,
         newChatOptions: BackendTurnOptions? = nil, observeOnly: Bool = false, prepared: PreparedSession? = nil,
         isTemporary: Bool = false) {
        self.prepared = prepared
        self.isTemporary = isTemporary
        self.observeOnly = observeOnly
        self.target = target
        self.archived = archived
        initialThreadID = threadID
        initialTitle = title
        initialDirectory = directory
        self.newChatOptions = newChatOptions
        transcript = target.backend.makeSessionPlugin()
    }

    private func publishTranscriptState() {
        if status != transcript.status { status = transcript.status }
        if threadName != transcript.threadName { threadName = transcript.threadName }
        if activeTurnID != transcript.activeTurnID { activeTurnID = transcript.activeTurnID }
        if activeTurnStartedAt != transcript.activeTurnStartedAt { activeTurnStartedAt = transcript.activeTurnStartedAt }
        if awaitingTurnStart != transcript.awaitingTurnStart { awaitingTurnStart = transcript.awaitingTurnStart }

        guard entriesUpdate == nil,
              presentedRevision != transcript.entriesRevision || presentedActiveTurn != activeTurnID else { return }
        // Keep reducing every event, but present streaming changes at most once per interval.
        entriesUpdate = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
            self?.publishEntries()
        }
    }

    private func publishEntries() {
        entriesUpdate?.cancel()
        entriesUpdate = nil
        presentedRevision = transcript.entriesRevision
        presentedActiveTurn = activeTurnID
        let updated = transcript.entries
        if entries != updated { entries = updated }
        if hasEntries != !updated.isEmpty { hasEntries = !updated.isEmpty }
    }

    var title: String { threadName ?? thread?.previewTitle ?? initialTitle }
    var sessionID: String? { thread?.id ?? prepared?.session.id ?? initialThreadID }
    var freshSettings: BackendSessionSettings? {
        guard connected, allowsWrites, !isTemporary, !updatingWorkspace, !finishingSubmission,
              capabilities.contains(.inheritSessionSettings),
              let directory = status.workingDirectory, let model = selectedModel, let access = status.access else { return nil }
        return .init(directory: directory, model: model, provider: status.modelProvider,
                     effort: selectedEffort, access: access)
    }
    var canFork: Bool {
        connected && allowsWrites && !isTemporary && capabilities.contains(.forkSessions)
            && (activeTurnID != nil || hasEarlierHistory || entries.contains { $0.role != nil })
    }
    var readOnly: Bool { observeOnly || archived || deleted || savedHistoryOnly }
    var followsSavedHistory: Bool { connected && savedHistoryOnly }
    var hasEarlierHistory: Bool { nextCursor != nil || !earlierBuffer.isEmpty }
    var workingSince: Date? { connected && !archived && !deleted ? activeTurnStartedAt : nil }
    var openIssue: SessionOpenIssue? {
        openingIssue ?? activeTurnCheckError.map { .init(title: "Couldn’t check the active turn", detail: $0) }
    }
    private var allowsWrites: Bool { !readOnly && activeTurnCheckError == nil }
    var modelSelectionAvailable: Bool { allowsWrites && capabilities.contains(.modelSelection) }
    var canChangeModel: Bool { modelSelectionAvailable && isIdle }
    var modelCatalogKey: String? {
        guard connected, modelSelectionAvailable, let thread else { return nil }
        return "\(thread.id)/\(status.modelProvider ?? "")"
    }
    var selectedModel: String? { pendingOptions?.model ?? status.model }
    var selectedEffort: String? { pendingOptions == nil ? status.reasoningEffort : pendingOptions?.reasoningEffort }
    var selectedModelInfo: BackendModel? { models.first { $0.id == selectedModel } }

    var displayStatus: SessionStatus {
        var status = self.status
        status.model = selectedModelInfo?.displayName ?? selectedModel
        status.reasoningEffort = selectedEffort
        return status
    }

    var canSend: Bool { canSubmit(literal: false) }

    func canSubmit(literal: Bool) -> Bool {
        if literal { return hasDraft && isIdle }
        if let command = draftCommand {
            return commandError == nil && canRun(command) && (command.argument != .required || commandArgument != nil)
        }
        return hasDraft && (isIdle || canAppend)
    }
    var stopping: Bool { stoppingTurnID != nil }
    var canStop: Bool {
        connected && allowsWrites && !sending && !stopping && capabilities.contains(.interrupt) && activeTurnID != nil
    }
    var finishingSubmission: Bool { connected && (sending || startingCommand || stopping || awaitingTurnStart != nil) }
    var remainingImageSlots: Int { 3 - images.count - files.count }

    private var hasDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !files.isEmpty
    }

    private var canAppend: Bool {
        connected && allowsWrites && !finishingSubmission && activeTurnID != nil && commandTurnID == nil &&
        capabilities.contains(.turnSteering)
    }

    private var isIdle: Bool {
        connected && allowsWrites && !finishingSubmission && !updatingWorkspace && activeTurnID == nil
    }

    func loadModels() async {
        guard modelCatalogKey != nil, models.isEmpty, let backend, let thread else { return }
        let id = generation
        let loadID = UUID()
        modelLoadID = loadID
        let provider = transcript.status.modelProvider
        loadingModels = true
        modelLoadError = nil
        defer { if generation == id, modelLoadID == loadID { loadingModels = false } }
        do {
            let choices = try await backend.listModels(for: thread, provider: provider)
            if isCurrent(id), modelLoadID == loadID { models = choices }
        } catch {
            if isCurrent(id), modelLoadID == loadID { modelLoadError = error.localizedDescription }
        }
    }

    private func resetModelCatalog() {
        modelLoadID = UUID()
        models = []
        loadingModels = false
        modelLoadError = nil
    }

    func selectModel(_ id: String?) {
        guard canChangeModel, id != selectedModel, let model = models.first(where: { $0.id == id }) else { return }
        let effort = model.defaultReasoningEffort.flatMap { model.reasoningEfforts.contains($0) ? $0 : nil } ?? model.reasoningEfforts.first
        pendingOptions = .init(model: model.id, reasoningEffort: effort)
    }

    func selectEffort(_ effort: String?) {
        guard canChangeModel, let model = selectedModelInfo, let effort, model.reasoningEfforts.contains(effort) else { return }
        pendingOptions = .init(model: model.id, reasoningEffort: effort)
    }

    var matchingCommands: [BackendSlashCommand] {
        guard let commandToken, commandError == nil else { return [] }
        let hasArgument = commandArgument != nil
        return slashCommands.filter {
            (hasArgument ? $0.name == commandToken && $0.argument != .none : $0.name.hasPrefix(commandToken)) && canRun($0)
        }
    }

    var commandError: String? {
        guard let draftCommand, draftCommand.argument == .none, commandArgument != nil else { return nil }
        return "\(draftCommand.name) doesn’t take arguments."
    }

    private var commandToken: String? {
        guard images.isEmpty, files.isEmpty, draft.hasPrefix("/") else { return nil }
        return draft.prefix(while: { !$0.isWhitespace }).lowercased()
    }

    private var commandArgument: String? {
        let argument = draft.drop(while: { !$0.isWhitespace }).trimmingCharacters(in: .whitespacesAndNewlines)
        return argument.isEmpty ? nil : argument
    }

    private var draftCommand: BackendSlashCommand? { slashCommands.first { $0.name == commandToken } }

    func hasArgument(for command: BackendSlashCommand) -> Bool {
        command.name == commandToken && commandArgument != nil
    }

    private func canRun(_ command: BackendSlashCommand) -> Bool {
        switch command.operation {
        case .stop: canStop
        case .model: isIdle && modelSelectionAvailable
        case .permissions: isIdle && capabilities.contains(.permissionProfiles)
        case .changeDirectory: isIdle && capabilities.contains(.workingDirectory)
        case .plan: isIdle && status.model != nil
        default: isIdle
        }
    }

    var canChangeWorkspace: Bool { isIdle }

    func loadPermissionProfiles() async throws -> [BackendPermissionProfile] {
        guard let backend, connected else { throw BackendConnectionError.closed }
        let id = generation
        let profiles = try await backend.permissionProfiles(workingDirectory: transcript.status.workingDirectory)
        guard isCurrent(id) else { throw CancellationError() }
        return profiles
    }

    func updateWorkspace(_ update: BackendSessionUpdate) async throws {
        guard canChangeWorkspace, let backend, let thread else { throw BackendConnectionError.closed }
        let id = generation
        updatingWorkspace = true
        defer { if generation == id { updatingWorkspace = false } }
        try await backend.updateSession(update, sessionID: thread.id)
        guard isCurrent(id) else { throw CancellationError() }
    }

    #if os(iOS)
    func enteredBackground(notificationsEnabled: Bool, onEnd: @escaping () -> Void) -> Bool {
        let turnID = transcript.activeTurnID ?? transcript.awaitingTurnStart
        guard notificationsEnabled, !archived, connected, turnID != nil || submittingTurn || startingCommand else { return false }
        return turnAlert.begin(turnID: turnID, onEnd: onEnd)
    }

    func endBackgroundObservation() { turnAlert.end() }

    #endif

    private func alertForCompletion(_ turn: BackendTurn, threadID: String) {
        #if os(iOS)
        turnAlert.finished(turn, identifier: "Dexy.turn.\(target.id).\(threadID).\(turn.id)", title: title)
        #else
        onCompletion?(turn)
        #endif
    }

    func loadPreview(_ request: AppPreview) async throws -> PreviewDocument {
        guard connected, capabilities.contains(.fileResources), let backend else {
            throw BackendContentError.unavailableResource
        }
        let id = generation
        do {
            let document = try await transcript.loadPreview(request, backend: backend)
            guard isCurrent(id), connected else { throw BackendContentError.unavailableResource }
            return document
        } catch {
            if isCurrent(id) { recordProtocolError(error) }
            throw error
        }
    }

    func addImages(_ jpegs: [Data]) throws {
        guard capabilities.contains(.imageAttachments) else { return }
        guard jpegs.count <= remainingImageSlots else { throw BackendContentError.attachmentTooLarge }
        images.append(contentsOf: try jpegs.map(DraftImage.init))
    }

    func removeImage(_ id: UUID) { images.removeAll { $0.id == id } }

    func replaceAttachments(images jpegs: [Data], files: [DraftFile]) throws {
        guard (jpegs.isEmpty || capabilities.contains(.imageAttachments)),
              (files.isEmpty || capabilities.contains(.fileAttachments)) else {
            throw BackendContentError.unsupportedOperation
        }
        guard jpegs.count + files.count <= 3 else { throw BackendContentError.attachmentTooLarge }
        images = try jpegs.map(DraftImage.init)
        self.files = files
    }

    func report(_ error: any Error) {
        notice = error.localizedDescription
        recordProtocolError(error)
    }

    private func recordProtocolError(_ error: any Error) {
        if let failure = error as? BackendConnectionError {
            diagnosticStore?.recordProtocolError(failure, for: target)
        }
    }

    func run(using store: any SessionEnvironment) async {
        editRevision = UUID()
        replacement = nil
        diagnosticStore = store
        let id = UUID()
        generation = id
        connecting = true
        connected = false
        sending = false
        submittingTurn = false
        startingCommand = false
        updatingWorkspace = false
        commandTurnID = nil
        resetModelCatalog()
        stoppingTurnID = nil
        sendingReplies.removeAll()
        loadingEarlier = false
        loadingRecent = false
        notice = nil
        historyUnavailable = false
        savedRefreshFailed = false
        savedFinishedTurns.removeAll()
        openingIssue = nil
        activeTurnCheckError = nil
        receivedTurnState = false
        eventStreamEnded = false
        stopSavedUpdates()
        stagedTranscript = nil
        if let previous = backend {
            backend = nil
            await previous.close()
        }
        do {
            let backend: any AgentBackend
            if let prepared { backend = prepared.backend }
            else { backend = try await store.connect(to: target) }
            await withTaskCancellationHandler {
                if isCurrent(id) { await run(backend: backend, generation: id) }
            } onCancel: {
                Task { await backend.close() }
            }
            await backend.close()
        } catch {
            if isCurrent(id) { reportOpenIssue("Couldn’t connect to the server", error: error) }
        }
        if generation == id {
            stopSavedUpdates()
            if entriesUpdate != nil { publishEntries() }
            backend = nil
            stagedTranscript = nil
            connecting = false
            connected = false
        }
    }

    func loadEarlier() async {
        _ = await loadEarlier(restoring: false, lazyOutput: false)
    }

    func loadEarlier(restoring: Bool, lazyOutput: Bool, lazyToolOutput: Bool = false) async -> Bool {
        guard connected, replacement == nil, !loadingEarlier, hasEarlierHistory, let backend, let thread else { return false }
        let id = generation
        loadingEarlier = true
        defer { if generation == id { loadingEarlier = false } }
        do {
            var turn = earlierTurn
            let batch = try await EarlierHistoryBatch.load(buffer: earlierBuffer, cursor: nextCursor) { messages in
                // A bookmark already identifies the destination. Return a whole
                // page rather than one WebSocket round trip per visible boundary.
                if restoring && !messages.isEmpty { return 0 }
                return transcript.earlierBoundary(in: messages)
            } fetch: { cursor in
                let page = try await backend.history(for: thread, cursor: cursor, limit: 100,
                                                     deferringOutputIn: lazyOutput ? turn : nil, deferToolOutput: lazyToolOutput)
                guard isCurrent(id) else { throw CancellationError() }
                turn = page.singleTurn
                return page
            }
            guard isCurrent(id) else { return false }
            latestPageBytes = batch.messages.reduce(0) { $0 + $1.payload.count }
            transcript.prepend(batch.messages)
            publishEntries()
            earlierBuffer = batch.buffer
            earlierTurn = turn
            nextCursor = batch.cursor
            return true
        } catch {
            if isCurrent(id) { report(error) }
            return false
        }
    }

    // Only resolve references already projected into this conversation. A
    // browser-supplied row key is never treated as a turn or item identifier.
    func actionOutputs(for keys: Set<String>) async throws -> [String: String] {
        guard connected, let backend, let thread else { throw BackendConnectionError.closed }
        var result: [String: String] = [:]
        var bytes = 0
        func append(_ output: String, for key: String) throws {
            bytes += output.utf8.count
            guard bytes <= 16 * 1024 * 1024 else { throw BackendConnectionError.frameTooLarge }
            result[key] = output
        }
        var missing: [String: [String: String]] = [:]
        for entry in entries where keys.contains(entry.id) {
            switch entry.message {
            case let .run(run):
                if let output = run.output, !output.isEmpty { try append(output, for: entry.id) }
                else if let source = run.savedOutput { missing[source.turnID, default: [:]][source.itemID] = entry.id }
            case let .detail(detail):
                switch detail.toolOutput {
                case let .inline(text): try append(text, for: entry.id)
                case let .saved(turn, item): missing[turn, default: [:]][item] = entry.id
                case nil: continue
                }
            default: continue
            }
        }
        for (turn, rowIDs) in missing {
            try Task.checkCancellation()
            let outputs = try await backend.actionOutputs(sessionID: thread.id, turnID: turn, itemIDs: Array(rowIDs.keys))
            for (item, output) in outputs {
                if let key = rowIDs[item] { try append(output, for: key) }
            }
        }
        return result
    }

    // The server can acknowledge a rename without notifying this session's socket.
    func confirmRename(_ name: String) {
        transcript.threadName = name
        stagedTranscript?.threadName = name
    }

    #if !os(iOS)
    var canEdit: Bool {
        isIdle && !isTemporary && !loadingRecent && thread?.canRevertTurns == true
    }

    // A successful revert and a successful replacement are separate outcomes.
    // Never turn a failed edit into a normal append or replay a revert.
    func edit(_ edit: BackendTurnEdit, with input: [BackendInput]) async throws -> Bool {
        guard let backend, canEdit, !loadingEarlier, sessionID == edit.sessionID else { throw BackendContentError.staleEdit }
        let id = generation
        let settingsRevision = generationSettingsRevision
        let options = pendingOptions
        sending = true
        replacement = .pending
        notice = nil
        defer {
            if generation == id {
                sending = false
                replacement = nil
            }
        }
        do {
            let turn = try await backend.replaceTurn(edit, with: input, options: options ?? .init()) { [weak self] in
                try await self?.applyRevert(edit, generation: id)
            }
            guard isCurrent(id) else { throw CancellationError() }
            submitted(turn, options: options, settingsRevision: settingsRevision)
            return true
        } catch {
            guard isCurrent(id) else { throw error }
            // An external revert can invalidate a pending request.
            if replacement == .notified { onRevert?(false) }
            guard replacement == .confirmed else { throw error }
            notice = "History was reverted, but the replacement couldn’t be confirmed. Check the chat before retrying."
            return false
        }
    }

    private func applyRevert(_ edit: BackendTurnEdit, generation id: UUID) throws {
        guard isCurrent(id), connected, allowsWrites, activeTurnID == nil else { throw BackendContentError.staleEdit }
        replacement = .confirmed
        editRevision = UUID()
        earlierTurnInfo = nil
        onRevert?(true)
        if let first = entries.firstIndex(where: { $0.turnID == edit.turnID }),
           let store = diagnosticStore?.interruptedReplies {
            let removed = Set(entries[first...].compactMap(\.turnID))
            Task { [target] in try? await store.discard(removed, for: target, threadID: edit.sessionID) }
        }
        transcript.discardFromTurn(edit.turnID)
        publishEntries()
    }
    #endif

    private func submitted(_ turn: BackendTurn, options: BackendTurnOptions?, settingsRevision: Int) {
        #if os(iOS)
        turnAlert.started(turn)
        #endif
        if let options {
            if settingsRevision == generationSettingsRevision {
                transcript.applyStatus(.settings(
                    workingDirectory: transcript.status.workingDirectory,
                    reasoningLevel: options.reasoningEffort, model: options.model
                ))
            }
            pendingOptions = nil
        }
        transcript.submitted(turn)
    }

    func send(literal: Bool = false) async {
        guard canSubmit(literal: literal) else { return }
        if !literal, let command = draftCommand {
            await run(command)
            return
        }
        let text = draft
        let attachments = images
        var input: [BackendInput] = []
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input.append(.text(text)) }
        input.append(contentsOf: attachments.map { .image(data: $0.jpeg, mimeType: "image/jpeg") })
        input.append(contentsOf: files.map { .file(name: $0.name, data: $0.data) })
        guard await submit(input) else { return }
        if draft == text { draft = "" }
        let sent = Set(attachments.map(\.id))
        images.removeAll { sent.contains($0.id) }
        files.removeAll()
    }

    func answerFollowUp(id: String, answers: [String: String]) async -> Bool {
        // Validate against the current transcript, even during the display coalescing interval.
        guard isIdle || canAppend,
              let prompt = transcript.entries.last(where: { $0.role == .user || $0.followUp != nil })?.followUp,
              prompt.id == id, answers.count == prompt.questions.count else { return false }
        var lines: [String] = []
        for question in prompt.questions {
            guard let text = answers[question.id], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            lines.append(prompt.questions.count == 1 ? text : "\(question.question) \(text)")
        }
        return await submit([.answer(lines.joined(separator: "\n"), promptID: id)])
    }

    private func submit(_ input: [BackendInput]) async -> Bool {
        guard let backend, let thread else { return false }
        let id = generation
        let activeTurn = transcript.activeTurnID
        let options = pendingOptions
        let settingsRevision = generationSettingsRevision
        sending = true
        submittingTurn = activeTurn == nil
        notice = nil
        defer {
            if generation == id {
                sending = false
                submittingTurn = false
            }
        }
        do {
            if let activeTurn {
                try await backend.steer(input, sessionID: thread.id, turnID: activeTurn)
            } else {
                let turn = try await backend.send(input, to: thread.id, options: options ?? .init())
                guard isCurrent(id) else { return false }
                submitted(turn, options: options, settingsRevision: settingsRevision)
            }
            return isCurrent(id)
        } catch let error as BackendConnectionError where activeTurn != nil {
            if isCurrent(id), case .rejected = error {
                notice = "This turn couldn’t accept the follow-up. Your draft is still here."
                recordProtocolError(error)
            } else if isCurrent(id) {
                report(error)
            }
        } catch {
            if isCurrent(id) { report(error) }
        }
        return false
    }

    func run(_ command: BackendSlashCommand) async {
        guard let backend, let thread, matchingCommands.contains(where: { $0.id == command.id }) else { return }
        let argument = command.name == commandToken ? commandArgument : nil
        if command.argument == .required, argument == nil {
            draft = command.name + " "
            return
        }
        if command.operation == .stop {
            draft = ""
            await interrupt()
            return
        }
        let section: SessionStatusSection? = switch command.operation {
        case .status: .overview
        case .model: .generation
        case .permissions: .permissions
        case .changeDirectory where argument == nil: .workspace
        case .goal where argument == nil: .goal
        default: nil
        }
        if let section {
            draft = ""
            statusPresentation = section
            return
        }
        let id = generation
        let text = draft
        sending = true
        startingCommand = command.startsTurn
        notice = nil
        defer { if generation == id { sending = false } }
        do {
            if command.operation == .changeDirectory, let argument {
                try await backend.updateSession(.workingDirectory(argument), sessionID: thread.id)
            } else if command.operation == .plan, let model = transcript.status.model {
                let mode: BackendInteractionMode = transcript.status.interactionMode == .plan ? .standard : .plan
                try await backend.updateSession(.interactionMode(mode, model: model, reasoningEffort: transcript.status.reasoningEffort),
                                                sessionID: thread.id)
            } else {
                let previousTitle = title
                try await backend.run(command.operation, argument: argument, sessionID: thread.id)
                if command.operation == .rename, let argument, isCurrent(id), previousTitle == title {
                    confirmRename(argument)
                }
            }
            if isCurrent(id), draft == text { draft = "" }
        } catch {
            if isCurrent(id) {
                startingCommand = false
                report(error)
            }
        }
    }

    func interrupt() async {
        guard canStop,
              let backend, let thread, let turnID = transcript.activeTurnID else { return }
        let id = generation
        stoppingTurnID = turnID
        notice = nil
        do {
            try await backend.interrupt(sessionID: thread.id, turnID: turnID)
        } catch {
            if isCurrent(id), stoppingTurnID == turnID {
                stoppingTurnID = nil
                report(error)
            }
        }
    }

    @discardableResult
    func respond(to action: SessionReply) async -> Bool {
        guard connected, !readOnly, supports(action), let backend, let reply = transcript.reply(for: action),
              sendingReplies.insert(action.id).inserted else { return false }
        let id = generation
        defer { if generation == id { sendingReplies.remove(action.id) } }
        notice = nil
        do {
            try await backend.respond(to: reply)
            guard isCurrent(id) else { return false }
            let status: String
            switch action {
            case .approval(_, .approve, _): status = "Approval sent"
            case .approval(_, .reject, _): status = "Rejection sent"
            case .approval(_, .cancel, _): status = "Cancellation sent"
            case .input: status = "Answer sent"
            }
            transcript.resolve(action.id, status: status)
            return true
        } catch {
            if isCurrent(id) { report(error) }
            return false
        }
    }

    private func supports(_ action: SessionReply) -> Bool {
        switch action {
        case .approval: capabilities.contains(.approvals)
        case .input: capabilities.contains(.structuredInput)
        }
    }

    private func run(backend: any AgentBackend, generation id: UUID) async {
        do {
            let previousID = isTemporary ? nil : thread?.id ?? initialThreadID
            let thread: BackendSession
            var savedHistoryOnly = false
            var observesExternalWriter = false
            if let prepared {
                thread = prepared.session
                if !isTemporary { self.prepared = nil }
            } else if let previousID {
                if archived || observeOnly {
                    // An agent thread belongs to its writer. Follow saved changes without resuming it.
                    thread = try await backend.readSession(id: previousID)
                    savedHistoryOnly = observeOnly
                    observesExternalWriter = observeOnly
                } else {
                    do {
                        thread = try await backend.resumeSession(id: previousID)
                    } catch {
                        guard isCurrent(id) else { return }
                        let inUse: Bool
                        if let failure = error as? BackendConnectionError, case .sessionInUse = failure {
                            inUse = true
                        } else {
                            inUse = false
                        }
                        reportOpenIssue(inUse ? "Session in use" : "Couldn’t resume live access", error: error)
                        thread = try await backend.readSession(id: previousID)
                        savedHistoryOnly = true
                        observesExternalWriter = inUse
                    }
                }
            } else {
                thread = try await backend.createSession(workingDirectory: initialDirectory)
            }
            guard isCurrent(id) else { return }
            self.savedHistoryOnly = savedHistoryOnly
            self.observesExternalWriter = observesExternalWriter
            stagedTranscript = target.backend.makeSessionPlugin(
                session: thread, capabilities: backend.capabilities, observesExternalWriter: observesExternalWriter
            )
            let reconnecting = self.thread?.id == thread.id
            let previousActiveTurn = reconnecting ? transcript.activeTurnID ?? transcript.awaitingTurnStart : nil
            if reconnecting { stagedTranscript?.retainHistory(from: transcript) }

            async let observer: Void = receiveEvents(from: backend, threadID: thread.id, generation: id)
            async let externalTimings = observesExternalWriter ? try? backend.recentTurns(sessionID: thread.id, limit: 30) : nil
            async let savedReplies = previousID == nil ? [] : loadInterruptedReplies(threadID: thread.id, generation: id)
            var cursor = reconnecting ? nextCursor : nil
            let buffered = reconnecting ? earlierBuffer : []
            var initialSnapshot: SavedHistorySnapshot?
            var turnBoundary: EarlierTurn.Boundary?
            if previousID != nil {
                do {
                    let continuing = reconnecting && transcript.hasSavedItems
                    let page = try await latestHistory(backend, session: thread, continuing: continuing, generation: id)
                    guard isCurrent(id) else { return }
                    turnBoundary = EarlierTurn.Boundary(page)
                    if savedHistoryOnly { initialSnapshot = SavedHistorySnapshot(page.items) }
                    if continuing {
                        stagedTranscript?.refreshSavedHistory(page.items)
                    } else {
                        stagedTranscript?.prepend(page.items)
                        cursor = page.nextCursor
                        earlierTurn = page.singleTurn
                    }
                } catch {
                    guard isCurrent(id) else { return }
                    historyUnavailable = true
                    if savedHistoryOnly {
                        savedRefreshFailed = true
                        recordProtocolError(error)
                    } else if !readOnly, case BackendConnectionError.network = error {
                        openingIssue = .init(title: "Couldn’t load saved messages",
                                             detail: "Live chat is connected. Retry to load history.")
                        recordProtocolError(error)
                    } else {
                        reportOpenIssue("Couldn’t load saved messages", error: error)
                    }
                    if !reconnecting && !savedHistoryOnly && readOnly {
                        return
                    }
                }
                if !readOnly, thread.status == .running {
                    do {
                        let turn = try await backend.latestTurn(sessionID: thread.id)
                        guard isCurrent(id) else { return }
                        if let turn, turn.status != .unknown {
                            stagedTranscript?.started(turn)
                        } else if !receivedTurnState {
                            activeTurnCheckError = "Codex hasn’t reported its current turn. Retry before sending a message."
                        }
                    } catch {
                        guard isCurrent(id) else { return }
                        if !receivedTurnState { activeTurnCheckError = error.localizedDescription }
                        recordProtocolError(error)
                    }
                }
            }
            let initialTurns = await externalTimings
            if let initialTurns, isCurrent(id) { stagedTranscript?.loadTurnTimings(initialTurns) }
            let restoredReplies = await savedReplies
            // Resolve operator preferences only for a new thread. Reuse the catalog in the picker.
            var initialModels: [BackendModel] = []
            if previousID == nil, newChatOptions?.model != nil, backend.capabilities.contains(.modelSelection) {
                initialModels = (try? await backend.listModels(for: thread)) ?? []
            }
            guard isCurrent(id), !eventStreamEnded, let initial = stagedTranscript else { return }
            if transcript.status.modelProvider != initial.status.modelProvider { pendingOptions = nil }
            self.thread = thread
            transcript = initial
            transcript.restoreInterruptedReplies(restoredReplies)
            publishEntries()
            stagedTranscript = nil
            nextCursor = cursor
            earlierBuffer = buffered
            self.backend = backend
            capabilities = backend.capabilities
            slashCommands = backend.slashCommands
            connected = true
            connecting = false
            if let options = newChatOptions, !initialModels.isEmpty,
               initial.status.modelProvider == thread.modelProvider {
                models = initialModels
                if models.contains(where: { $0.id == options.model }) {
                    selectModel(options.model)
                    selectEffort(options.reasoningEffort)
                }
            }
            if self.savedHistoryOnly {
                savedUpdates = Task {
                    await followSavedHistory(backend, session: thread, generation: id,
                                             previousSnapshot: initialSnapshot, previousTurns: initialTurns)
                }
            }
            let recovery = recoverEarlierTurn(turnBoundary, backend: backend, session: thread, generation: id)
            defer { recovery?.cancel() }
            async let timings = previousID == nil || observesExternalWriter ? nil : try? backend.recentTurns(sessionID: thread.id, limit: 30)
            let status = await backend.initialStatus(sessionID: thread.id)
            if isCurrent(id) { transcript.loadInitialStatus(status) }
            if let turns = await timings, isCurrent(id) { loadSavedTurnTimings(turns) }
            if let previousActiveTurn, isCurrent(id) {
                await persistInterruptedReply(turnID: previousActiveTurn, threadID: thread.id, generation: id)
            }
            await observer
        } catch {
            if isCurrent(id) {
                reportOpenIssue(previousFailureTitle, error: error)
            }
        }
    }

    // A page of commands can collapse to a single line. Restore the actual
    // conversation through the normal history cursor, after enabling Send.
    private var needsConversation: Bool {
        var prompts = 0, messages = 0
        for entry in entries where entry.role != nil {
            if entry.role == .user { prompts += 1 }
            messages += 1
            if (messages >= 6 && (activeTurnID == nil || prompts > 0)) || (prompts >= 2 && messages > prompts) { return false }
        }
        return true
    }

    private func recoverEarlierTurn(
        _ boundary: EarlierTurn.Boundary?, backend: any AgentBackend, session: BackendSession, generation id: UUID
    ) -> Task<Void, Never>? {
        #if os(iOS)
        return nil
        #else
        guard !observeOnly, hasEarlierHistory else { return nil }
        let turn = activeTurnID
        loadingRecent = recentPageOptions != nil && needsConversation
        return Task {
            // Limit automatic expansion even on very long or image-heavy turns.
            // Explicit history paging can continue at the exact same cursor.
            var bytes = 0
            var seen: Set<String> = []
            while let options = recentPageOptions, isCurrent(id), connected, activeTurnID == turn,
                  let cursor = nextCursor, seen.count < 24, bytes < 8 * 1024 * 1024,
                  needsConversation, seen.insert(cursor).inserted {
                guard await loadEarlier(restoring: true, lazyOutput: options.lazyOutput,
                                        lazyToolOutput: options.lazyToolOutput) else { break }
                bytes += latestPageBytes
            }
            guard isCurrent(id) else { return }
            loadingRecent = false

            // Only scan the portion of a long active turn that wasn't already
            // loaded into the transcript. Its visible rows supply the other agents.
            guard let boundary, activeTurnID == boundary.turnID, earlierTurn == boundary.turnID,
                  let cursor = nextCursor, earlierTurnInfo?.turnID != boundary.turnID else { return }
            let remaining = EarlierTurn.Boundary(turnID: boundary.turnID, cursor: cursor)
            let earlier = try? await EarlierTurn.load(from: remaining, extract: { transcript.savedTurnPage(in: $0) }) { cursor in
                guard isCurrent(id), connected, activeTurnID == boundary.turnID else { throw CancellationError() }
                return try await backend.history(for: session, cursor: cursor, limit: 100)
            }
            if let earlier, isCurrent(id), connected, activeTurnID == earlier.turnID { earlierTurnInfo = earlier }
        }
        #endif
    }

    private func stopSavedUpdates() {
        savedUpdates?.cancel()
        savedUpdates = nil
    }

    private func followSavedHistory(
        _ backend: any AgentBackend, session: BackendSession, generation id: UUID,
        previousSnapshot: SavedHistorySnapshot?, previousTurns: [BackendTurn]?
    ) async {
        var snapshot = previousSnapshot
        var turns = previousTurns
        while isCurrent(id), connected {
            do { try await Task.sleep(for: .seconds(activeTurnID != nil || savedRefreshFailed ? 3 : 10)) } catch { return }
            guard isCurrent(id), connected else { return }
            let previousTurns = turns
            async let externalTurns = observesExternalWriter
                ? refreshExternalTurns(backend, session: session, generation: id, previous: previousTurns) : nil
            do {
                snapshot = try await refreshSavedHistory(backend, session: session, generation: id, previous: snapshot)
                if isCurrent(id) {
                    historyUnavailable = false
                    savedRefreshFailed = false
                }
            } catch {
                guard isCurrent(id) else { return }
                savedRefreshFailed = true
            }
            if let latest = await externalTurns { turns = latest }
        }
    }

    private func refreshExternalTurns(
        _ backend: any AgentBackend, session: BackendSession, generation id: UUID, previous: [BackendTurn]?
    ) async -> [BackendTurn]? {
        guard let latest = try? await backend.recentTurns(sessionID: session.id, limit: 30), isCurrent(id) else { return nil }
        if latest != previous { loadSavedTurnTimings(latest) }
        return latest
    }

    private func refreshSavedHistory(
        _ backend: any AgentBackend, session: BackendSession, generation id: UUID, previous: SavedHistorySnapshot?
    ) async throws -> SavedHistorySnapshot? {
        let continuing = transcript.hasSavedItems
        let page = try await latestHistory(backend, session: session, continuing: continuing, generation: id)
        guard isCurrent(id) else { throw CancellationError() }
        if !continuing {
            nextCursor = page.nextCursor
            earlierTurn = page.singleTurn
        }
        let unchanged = previous?.matches(page.items) == true
        if !unchanged { transcript.refreshSavedHistory(page.items) }
        if !observesExternalWriter {
            if !unchanged { addSavedFinishedTurns(page.items.compactMap(\.historyTurn)) }
            if page.items.contains(where: { $0.turnID.map { !savedFinishedTurns.contains($0) } == true }),
               let turns = try? await backend.recentTurns(sessionID: session.id, limit: 30), isCurrent(id) {
                loadSavedTurnTimings(turns)
            }
        }
        return unchanged ? previous : SavedHistorySnapshot(page.items)
    }

    private func latestHistory(_ backend: any AgentBackend, session: BackendSession, continuing: Bool,
                               generation id: UUID) async throws -> BackendPage<BackendMessage> {
        var pages: [[BackendMessage]] = []
        var visited: Set<String> = []
        var cursor: String?
        let unfinished = transcript.oldestUnfinishedActivityID
        repeat {
            let page = try await backend.history(for: session, cursor: cursor, limit: cursor == nil ? 30 : 100)
            guard isCurrent(id) else { throw CancellationError() }
            pages.append(page.items)
            if !continuing { return page }
            cursor = page.nextCursor.flatMap { visited.insert($0).inserted ? $0 : nil }
            if transcript.overlapsSavedHistory(page.items, at: unfinished) { break }
        } while cursor != nil
        return .init(items: pages.reversed().flatMap { $0 }, nextCursor: cursor)
    }

    private func loadSavedTurnTimings(_ turns: [BackendTurn]) {
        transcript.loadTurnTimings(turns)
        if savedHistoryOnly {
            addSavedFinishedTurns(turns)
            if let thread {
                for turn in turns where turn.status != .interrupted || turn.completedAt != nil || turn.duration != nil {
                    alertForCompletion(turn, threadID: thread.id)
                }
            }
        }
    }

    private func addSavedFinishedTurns(_ turns: [BackendTurn]) {
        for turn in turns {
            switch turn.status {
            case .completed, .failed, .interrupted: savedFinishedTurns.insert(turn.id)
            default: break
            }
        }
    }

    private var previousFailureTitle: String {
        if openingIssue != nil { return "Couldn’t open saved history" }
        return initialThreadID == nil && thread == nil ? "Couldn’t start the session" : "Couldn’t open the session"
    }

    private func reportOpenIssue(_ title: String, error: any Error) {
        let detail = error.localizedDescription
        if let previous = openingIssue {
            openingIssue = SessionOpenIssue(title: previous.title, detail: "\(previous.detail) \(title). \(detail)")
        } else {
            openingIssue = SessionOpenIssue(title: title, detail: detail)
        }
        recordProtocolError(error)
    }

    private func loadInterruptedReplies(threadID: String, generation id: UUID) async -> [InterruptedReply] {
        guard let store = diagnosticStore else { return [] }
        do {
            return try await store.interruptedReplies.replies(for: target, threadID: threadID)
        } catch {
            if isCurrent(id) { notice = "Couldn’t read interrupted replies saved on this device." }
            return []
        }
    }

    private func persistInterruptedReply(turnID: String, threadID: String, generation id: UUID) async {
        guard !isTemporary, let reply = (stagedTranscript ?? transcript).interruptedReply(for: turnID),
              let store = diagnosticStore else { return }
        do {
            try await store.interruptedReplies.save(reply, for: target, threadID: threadID)
        } catch {
            if isCurrent(id) { notice = "Couldn’t save the interrupted reply on this device." }
        }
    }

    private func receiveEvents(from backend: any AgentBackend, threadID: String, generation id: UUID) async {
        var accountRefresh: Task<Void, Never>?
        var quotaRefresh: Task<Void, Never>?
        defer {
            accountRefresh?.cancel()
            quotaRefresh?.cancel()
            if generation == id {
                eventStreamEnded = true
                stopSavedUpdates()
                connected = false
                #if os(iOS)
                turnAlert.connectionClosed()
                #endif
            }
        }
        do {
            for try await frame in backend.events {
                guard isCurrent(id) else { return }
                // The native list stops observing while this screen is open.
                if case .sessionLifecycle(.deleted) = frame.event, let removedID = frame.sessionID {
                    try? await diagnosticStore?.interruptedReplies.remove(for: target, threadID: removedID)
                    guard isCurrent(id) else { return }
                }
                guard frame.sessionID == nil || frame.sessionID == threadID else { continue }
                if case .metadata = frame.event { continue }
                if frame.sessionID == threadID, case .statusChanged(.settings) = frame.event {
                    generationSettingsRevision += 1
                }
                if frame.sessionID == threadID {
                    switch frame.event {
                    case .sessionLifecycle(.archived), .sessionLifecycle(.deleted):
                        stopSavedUpdates()
                        savedHistoryOnly = false
                        savedRefreshFailed = false
                        openingIssue = nil
                        if case .sessionLifecycle(.deleted) = frame.event {
                            deleted = true
                            notice = "Session deleted."
                        } else {
                            archived = true
                            notice = "Session archived."
                        }
                        continue
                    case .sessionLifecycle(.restored) where archived:
                        archived = false
                        notice = nil
                        openingIssue = .init(title: "Session restored", detail: "Reconnect to continue.")
                        return
                    case .sessionLifecycle(.closed) where !readOnly:
                        openingIssue = .init(title: "Session closed", detail: "Reconnect to continue.")
                        return
                    #if !os(iOS)
                    case .sessionLifecycle(.reverted):
                        switch replacement {
                        case nil: onRevert?(false)
                        case .pending: replacement = .notified
                        case .notified, .confirmed: break
                        }
                        continue
                    #endif
                    case let .turnStarted(turn):
                        editRevision = UUID()
                        #if os(iOS)
                        turnAlert.started(turn)
                        #endif
                        receivedTurnState = true
                        activeTurnCheckError = nil
                    case let .turnCompleted(turn, _):
                        alertForCompletion(turn, threadID: threadID)
                        receivedTurnState = true
                        activeTurnCheckError = nil
                    default: break
                    }
                    if case let .turnCompleted(turn, _) = frame.event, stoppingTurnID == turn.id {
                        if turn.status == .interrupted { transcript.markInterruptedByUser(turn.id) }
                        stoppingTurnID = nil
                    }
                    switch frame.event {
                    case let .turnStarted(turn) where startingCommand:
                        commandTurnID = turn.id
                        startingCommand = false
                    case let .turnCompleted(turn, _) where commandTurnID == turn.id:
                        commandTurnID = nil
                    case .turnCompleted where startingCommand: startingCommand = false
                    default: break
                    }
                }
                if stagedTranscript != nil {
                    stagedTranscript?.receive(frame, sessionID: threadID)
                } else {
                    let previousProvider = transcript.status.modelProvider
                    transcript.receive(frame, sessionID: threadID)
                    if previousProvider != transcript.status.modelProvider {
                        pendingOptions = nil
                        resetModelCatalog()
                    }
                }
                if frame.sessionID == threadID, case let .turnCompleted(turn, _) = frame.event, turn.status == .interrupted {
                    await persistInterruptedReply(turnID: turn.id, threadID: threadID, generation: id)
                }
                guard frame.sessionID == nil else { continue }
                switch frame.event {
                case let .statusChanged(.account(account, invalidatesUsage: true)):
                    accountRefresh?.cancel()
                    quotaRefresh?.cancel()
                    guard case .authenticated = account else { continue }
                    accountRefresh = Task {
                        guard let current = await backend.currentAccount(), isCurrent(id) else { return }
                        applyAccountStatus(.account(current))
                    }
                    quotaRefresh = Task {
                        guard let weekly = await backend.weeklyUsage(for: account), isCurrent(id) else { return }
                        applyAccountStatus(.weeklyUsage(weekly))
                    }
                case .statusChanged(.weeklyUsage):
                    quotaRefresh?.cancel()
                default:
                    break
                }
            }
        } catch {
            if isCurrent(id) { report(error) }
        }
    }

    private func applyAccountStatus(_ update: BackendStatusUpdate) {
        if stagedTranscript != nil {
            stagedTranscript?.applyStatus(update)
        } else {
            transcript.applyStatus(update)
        }
    }

    private func isCurrent(_ id: UUID) -> Bool {
        generation == id && !Task.isCancelled
    }

}

private struct SavedHistorySnapshot {
    private let messages: [BackendMessage]

    init?(_ messages: [BackendMessage]) {
        let byteLimit = 1024 * 1024
        guard messages.reduce(0, { $0 + $1.payload.count }) <= byteLimit else { return nil }
        self.messages = messages
    }

    func matches(_ other: [BackendMessage]) -> Bool {
        messages.count == other.count && zip(messages, other).allSatisfy { saved, fresh in
            saved.payload == fresh.payload && saved.historyTurn == fresh.historyTurn
        }
    }
}

// A long active turn can start before the first visible page. Follow only that
// turn's contiguous pages, keeping agent metadata apart from transcript paging.
struct EarlierTurn {
    let turnID: String
    let agents: [Subagent]
    let prompt: String?
    let update: String?

    struct Page {
        var agents: [Subagent] = []
        var prompt: String?
        var update: String?
    }

    struct Boundary {
        let turnID: String
        let cursor: String

        init(turnID: String, cursor: String) {
            self.turnID = turnID
            self.cursor = cursor
        }

        init?(_ page: BackendPage<BackendMessage>) {
            // History with whole turns already includes every item of the newest turn.
            guard let cursor = page.nextCursor, let first = page.items.first, first.historyTurn == nil,
                  let turnID = first.turnID, page.items.allSatisfy({ $0.turnID == turnID }) else { return nil }
            self.turnID = turnID
            self.cursor = cursor
        }
    }

    @MainActor
    static func load(
        from boundary: Boundary, extract: ([BackendMessage]) -> Page,
        fetch: (String) async throws -> BackendPage<BackendMessage>
    ) async throws -> Self {
        var pages: [[Subagent]] = []
        var prompt: String?
        var update: String?
        func excerpt(_ text: String?) -> String? {
            guard let text else { return nil }
            let prefix = text.prefix(2000)
            return String(prefix) + (prefix.endIndex == text.endIndex ? "" : "…")
        }
        var visited: Set<String> = []
        var cursor: String? = boundary.cursor
        while let current = cursor, visited.insert(current).inserted {
            let page = try await fetch(current)
            let matching = page.items.filter { $0.turnID == boundary.turnID }
            guard !matching.isEmpty else { break }
            let details = extract(matching)
            pages.append(details.agents)
            if prompt == nil {
                if update == nil { update = excerpt(details.update) }
                prompt = excerpt(details.prompt)
            }
            guard matching.count == page.items.count else { break }
            cursor = page.nextCursor
        }
        return Self(turnID: boundary.turnID, agents: pages.reversed().flatMap { $0 }, prompt: prompt, update: update)
    }
}

private extension BackendPage where Item == BackendMessage {
    var singleTurn: String? {
        guard let turn = items.first?.turnID, items.allSatisfy({ $0.turnID == turn }) else { return nil }
        return turn
    }
}

struct EarlierHistoryBatch {
    let messages: [BackendMessage]
    let buffer: [BackendMessage]
    let cursor: String?

    @MainActor
    static func load(
        buffer: [BackendMessage], cursor: String?, boundary: ([BackendMessage]) -> Int?,
        fetch: (String) async throws -> BackendPage<BackendMessage>
    ) async throws -> Self {
        var page = buffer
        var next = cursor
        var newerPages: [[BackendMessage]] = []
        var visited: Set<String> = []
        while true {
            if let index = boundary(page) {
                return Self(messages: Array(page[index...]) + newerPages.reversed().flatMap { $0 },
                            buffer: Array(page[..<index]), cursor: next)
            }
            newerPages.append(page)
            guard let current = next, visited.insert(current).inserted else {
                return Self(messages: newerPages.reversed().flatMap { $0 }, buffer: [], cursor: nil)
            }
            let result = try await fetch(current)
            page = result.items
            next = result.nextCursor.flatMap { visited.contains($0) ? nil : $0 }
        }
    }
}

struct DraftImage: Identifiable {
    static let byteLimit = 2 * 1024 * 1024

    let id = UUID()
    let jpeg: Data

    init(jpeg: Data) throws {
        guard !jpeg.isEmpty, jpeg.count <= Self.byteLimit else { throw BackendContentError.attachmentTooLarge }
        self.jpeg = jpeg
    }
}

struct DraftFile: Decodable {
    let name: String
    let data: Data
}

struct SessionOpenIssue {
    let title: String
    let detail: String
}
