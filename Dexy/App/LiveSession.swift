import DexyCore
import Foundation
import Observation

@MainActor
@Observable
final class LiveSession {
    let target: TargetServer
    let archived: Bool

    private let initialThreadID: String?
    private let initialTitle: String
    private(set) var thread: BackendSession?
    private(set) var transcript: any SessionPlugin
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
    private(set) var savedRefreshFailed = false
    private(set) var nextCursor: String?
    private var earlierBuffer: [BackendMessage] = []
    private(set) var sendingReplies: Set<String> = []
    private(set) var images: [DraftImage] = []
    private(set) var models: [BackendModel] = []
    private(set) var loadingModels = false
    private(set) var modelLoadError: String?
    private(set) var pendingOptions: BackendTurnOptions?
    private(set) var updatingWorkspace = false
    private(set) var slashCommands: [BackendSlashCommand] = []
    var statusPresentation: SessionStatusSection?
    private(set) var loadingEarlier = false
    private var commandTurnID: String?
    var draft = ""

    @ObservationIgnored private var backend: (any AgentBackend)?
    @ObservationIgnored private weak var diagnosticStore: ServerStore?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var generationSettingsRevision = 0
    @ObservationIgnored private var modelLoadID = UUID()
    @ObservationIgnored private var stagedTranscript: (any SessionPlugin)?
    @ObservationIgnored private var savedFinishedTurns: Set<String> = []
    @ObservationIgnored private let turnAlert = SessionTurnAlert()
    @ObservationIgnored private var submittingTurn = false

    init(target: TargetServer, threadID: String?, title: String, archived: Bool) {
        self.target = target
        self.archived = archived
        initialThreadID = threadID
        initialTitle = title
        transcript = target.backend.makeSessionPlugin()
    }

    var title: String { transcript.threadName ?? thread?.displayTitle ?? initialTitle }
    var sessionID: String? { thread?.id ?? initialThreadID }
    var readOnly: Bool { archived || savedHistoryOnly }
    var followsSavedHistory: Bool { connected && savedHistoryOnly }
    var hasEarlierHistory: Bool { nextCursor != nil || !earlierBuffer.isEmpty }
    var workingSince: Date? { connected && !archived ? transcript.activeTurnStartedAt : nil }
    var openIssue: SessionOpenIssue? {
        openingIssue ?? activeTurnCheckError.map { .init(title: "Couldn’t check the active turn", detail: $0) }
    }
    private var allowsWrites: Bool { !readOnly && activeTurnCheckError == nil }
    var modelSelectionAvailable: Bool { allowsWrites && capabilities.contains(.modelSelection) }
    var canChangeModel: Bool { modelSelectionAvailable && isIdle }
    var modelCatalogKey: String? {
        guard connected, modelSelectionAvailable, let thread else { return nil }
        return "\(thread.id)/\(transcript.status.modelProvider ?? "")"
    }
    var selectedModel: String? { pendingOptions?.model ?? transcript.status.model }
    var selectedEffort: String? { pendingOptions == nil ? transcript.status.reasoningEffort : pendingOptions?.reasoningEffort }
    var selectedModelInfo: BackendModel? { models.first { $0.id == selectedModel } }

    var displayStatus: SessionStatus {
        var status = transcript.status
        status.model = selectedModelInfo?.displayName ?? selectedModel
        status.reasoningEffort = selectedEffort
        return status
    }

    var canSend: Bool {
        if let command = draftCommand {
            return commandError == nil && canRun(command) && (command.argument != .required || commandArgument != nil)
        }
        return hasDraft && (isIdle || canAppend)
    }
    var stopping: Bool { stoppingTurnID != nil }
    var canStop: Bool {
        connected && allowsWrites && !sending && !stopping && capabilities.contains(.interrupt) && transcript.activeTurnID != nil
    }
    var finishingSubmission: Bool { connected && (sending || startingCommand || stopping || transcript.awaitingTurnStart != nil) }
    var remainingImageSlots: Int { 3 - images.count }

    private var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty }

    private var canAppend: Bool {
        connected && allowsWrites && !finishingSubmission && transcript.activeTurnID != nil && commandTurnID == nil &&
        capabilities.contains(.turnSteering) && draftCommand == nil
    }

    private var isIdle: Bool {
        connected && allowsWrites && !finishingSubmission && !updatingWorkspace && transcript.activeTurnID == nil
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
        guard images.isEmpty, draft.hasPrefix("/") else { return nil }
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
        case .plan: isIdle && transcript.status.model != nil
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

    func enteredBackground(notificationsEnabled: Bool) {
        let turnID = transcript.activeTurnID ?? transcript.awaitingTurnStart
        guard notificationsEnabled, !archived, connected, turnID != nil || submittingTurn || startingCommand else { return }
        turnAlert.begin(turnID: turnID)
    }

    func endBackgroundObservation() { turnAlert.end() }

    private func alertForCompletion(_ turn: BackendTurn, threadID: String) {
        turnAlert.finished(turn, identifier: "Dexy.turn.\(target.id).\(threadID).\(turn.id)", title: title)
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
        guard jpegs.count <= remainingImageSlots, jpegs.allSatisfy({ !$0.isEmpty && $0.count <= DraftImage.byteLimit }) else {
            throw BackendContentError.attachmentTooLarge
        }
        images.append(contentsOf: jpegs.map { DraftImage(jpeg: $0) })
    }

    func removeImage(_ id: UUID) { images.removeAll { $0.id == id } }

    func report(_ error: any Error) {
        notice = error.localizedDescription
        recordProtocolError(error)
    }

    private func recordProtocolError(_ error: any Error) {
        if let failure = error as? BackendConnectionError {
            diagnosticStore?.recordProtocolError(failure, for: target)
        }
    }

    func run(using store: ServerStore) async {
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
        notice = nil
        savedRefreshFailed = false
        savedFinishedTurns.removeAll()
        openingIssue = nil
        activeTurnCheckError = nil
        receivedTurnState = false
        stagedTranscript = nil
        if let previous = backend {
            backend = nil
            await previous.close()
        }
        do {
            let backend = try await store.connect(to: target)
            if isCurrent(id) { await run(backend: backend, generation: id) }
            await backend.close()
        } catch {
            if isCurrent(id) { reportOpenIssue("Couldn’t connect to the server", error: error) }
        }
        if generation == id {
            backend = nil
            stagedTranscript = nil
            connecting = false
            connected = false
        }
    }

    func loadEarlier() async {
        guard connected, !loadingEarlier, hasEarlierHistory, let backend, let thread else { return }
        let id = generation
        loadingEarlier = true
        defer { if generation == id { loadingEarlier = false } }
        do {
            let batch = try await EarlierHistoryBatch.load(buffer: earlierBuffer, cursor: nextCursor) { messages in
                transcript.earlierBoundary(in: messages)
            } fetch: { cursor in
                let page = try await backend.history(for: thread, cursor: cursor, limit: 30)
                guard isCurrent(id) else { throw CancellationError() }
                return page
            }
            guard isCurrent(id) else { return }
            transcript.prepend(batch.messages)
            earlierBuffer = batch.buffer
            nextCursor = batch.cursor
        } catch {
            if isCurrent(id) { report(error) }
        }
    }

    func send() async {
        guard let backend, let thread, canSend else { return }
        if let command = draftCommand {
            await run(command)
            return
        }
        let text = draft
        let attachments = images
        var input: [BackendInput] = []
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input.append(.text(text)) }
        input.append(contentsOf: attachments.map { .image(data: $0.jpeg, mimeType: "image/jpeg") })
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
                guard isCurrent(id) else { return }
                turnAlert.started(turn)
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
            guard isCurrent(id) else { return }
            if draft == text { draft = "" }
            let sent = Set(attachments.map(\.id))
            images.removeAll { sent.contains($0.id) }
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
        case .permissions: .workspace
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
                try await backend.run(command.operation, argument: argument, sessionID: thread.id)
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

    func respond(to action: SessionReply) async {
        guard connected, !readOnly, supports(action), let backend, let reply = transcript.reply(for: action),
              sendingReplies.insert(action.id).inserted else { return }
        let id = generation
        defer { if generation == id { sendingReplies.remove(action.id) } }
        notice = nil
        do {
            try await backend.respond(to: reply)
            guard isCurrent(id) else { return }
            let status: String
            switch action {
            case .approval(_, .approve, _): status = "Approval sent"
            case .approval(_, .reject, _): status = "Rejection sent"
            case .approval(_, .cancel, _): status = "Cancellation sent"
            case .input: status = "Answer sent"
            }
            transcript.resolve(action.id, status: status)
        } catch {
            if isCurrent(id) { report(error) }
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
            let previousID = thread?.id ?? initialThreadID
            let thread: BackendSession
            var savedHistoryOnly = false
            var observesExternalWriter = false
            if let previousID {
                if archived {
                    thread = try await backend.readSession(id: previousID)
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
                thread = try await backend.createSession(workingDirectory: nil)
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
            if previousID != nil {
                do {
                    let continuing = reconnecting && transcript.hasSavedItems
                    let page = try await latestHistory(backend, session: thread, continuing: continuing, generation: id)
                    guard isCurrent(id) else { return }
                    if continuing {
                        stagedTranscript?.refreshSavedHistory(page.items)
                    } else {
                        stagedTranscript?.prepend(page.items)
                        cursor = page.nextCursor
                    }
                } catch {
                    guard isCurrent(id) else { return }
                    if savedHistoryOnly {
                        savedRefreshFailed = true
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
            if let turns = await externalTimings, isCurrent(id) { stagedTranscript?.loadTurnTimings(turns) }
            let restoredReplies = await savedReplies
            guard isCurrent(id), let initial = stagedTranscript else { return }
            if transcript.status.modelProvider != initial.status.modelProvider { pendingOptions = nil }
            self.thread = thread
            transcript = initial
            transcript.restoreInterruptedReplies(restoredReplies)
            stagedTranscript = nil
            nextCursor = cursor
            earlierBuffer = buffered
            self.backend = backend
            capabilities = backend.capabilities
            slashCommands = backend.slashCommands
            connected = true
            connecting = false
            let savedUpdates = savedHistoryOnly ? Task { await followSavedHistory(backend, session: thread, generation: id) } : nil
            defer { savedUpdates?.cancel() }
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

    private func followSavedHistory(_ backend: any AgentBackend, session: BackendSession, generation id: UUID) async {
        while isCurrent(id) {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard isCurrent(id) else { return }
            async let turnUpdate: Void = observesExternalWriter ? refreshExternalTurn(backend, session: session, generation: id) : ()
            do {
                try await refreshSavedHistory(backend, session: session, generation: id)
                if isCurrent(id) { savedRefreshFailed = false }
            } catch {
                guard isCurrent(id) else { return }
                savedRefreshFailed = true
            }
            await turnUpdate
        }
    }

    private func refreshExternalTurn(_ backend: any AgentBackend, session: BackendSession, generation id: UUID) async {
        guard let turns = try? await backend.recentTurns(sessionID: session.id, limit: 30), isCurrent(id) else { return }
        loadSavedTurnTimings(turns)
    }

    private func refreshSavedHistory(_ backend: any AgentBackend, session: BackendSession, generation id: UUID) async throws {
        let continuing = transcript.hasSavedItems
        let page = try await latestHistory(backend, session: session, continuing: continuing, generation: id)
        guard isCurrent(id) else { return }
        if !continuing { nextCursor = page.nextCursor }
        transcript.refreshSavedHistory(page.items)
        guard !observesExternalWriter else { return }
        addSavedFinishedTurns(page.items.compactMap(\.historyTurn))
        if page.items.compactMap(\.turnID).contains(where: { !savedFinishedTurns.contains($0) }),
           let turns = try? await backend.recentTurns(sessionID: session.id, limit: 30), isCurrent(id) {
            loadSavedTurnTimings(turns)
        }
    }

    private func latestHistory(_ backend: any AgentBackend, session: BackendSession, continuing: Bool,
                               generation id: UUID) async throws -> BackendPage<BackendMessage> {
        var pages: [[BackendMessage]] = []
        var visited: Set<String> = []
        var cursor: String?
        let unfinished = transcript.oldestUnfinishedActivityID
        repeat {
            let page = try await backend.history(for: session, cursor: cursor, limit: 30)
            guard isCurrent(id) else { throw CancellationError() }
            pages.append(page.items)
            if !continuing { return page }
            if transcript.overlapsSavedHistory(page.items, at: unfinished) { break }
            cursor = page.nextCursor.flatMap { visited.insert($0).inserted ? $0 : nil }
        } while cursor != nil
        return .init(items: pages.reversed().flatMap { $0 }, nextCursor: nil)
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
        guard let reply = (stagedTranscript ?? transcript).interruptedReply(for: turnID), let store = diagnosticStore else { return }
        do {
            try await store.interruptedReplies.save(reply, for: target, threadID: threadID)
        } catch {
            if isCurrent(id) { notice = "Couldn’t save the interrupted reply on this device." }
        }
    }

    private func receiveEvents(from backend: any AgentBackend, threadID: String, generation id: UUID) async {
        var quotaRefresh: Task<Void, Never>?
        defer { quotaRefresh?.cancel() }
        do {
            for try await frame in backend.events {
                guard isCurrent(id) else { return }
                if frame.sessionID == threadID, case .statusChanged(.settings) = frame.event {
                    generationSettingsRevision += 1
                }
                if frame.sessionID == threadID {
                    switch frame.event {
                    case let .turnStarted(turn):
                        turnAlert.started(turn)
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
                    quotaRefresh?.cancel()
                    quotaRefresh = Task {
                        guard let weekly = await backend.weeklyUsage(for: account), isCurrent(id) else { return }
                        let update = BackendStatusUpdate.weeklyUsage(weekly)
                        if stagedTranscript != nil {
                            stagedTranscript?.applyStatus(update)
                        } else {
                            transcript.applyStatus(update)
                        }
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

    private func isCurrent(_ id: UUID) -> Bool {
        generation == id && !Task.isCancelled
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
}

struct SessionOpenIssue {
    let title: String
    let detail: String
}
