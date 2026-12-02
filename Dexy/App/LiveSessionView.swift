import DexyCore
import PhotosUI
import SwiftUI

struct LiveSessionView: View {
    @Environment(ServerStore.self) private var store
    @State private var session: LiveSession
    @State private var retry = 0
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var importingPhoto = false
    @FocusState private var composerFocused: Bool

    init(target: TargetServer, threadID: String? = nil, title: String = "New Session", archived: Bool = false) {
        _session = State(initialValue: LiveSession(target: target, threadID: threadID, title: title, archived: archived))
    }

    var body: some View {
        SessionView(
            title: session.title,
            entries: session.transcript.entries,
            loadEarlier: earlierAction,
            atLatest: true,
            interactions: SessionInteractions(
                approvalsEnabled: session.connected && session.capabilities.contains(.approvals),
                inputEnabled: session.connected && session.capabilities.contains(.structuredInput),
                busy: session.sendingReplies
            ) { reply in
                Task { await session.respond(to: reply) }
            },
            loadRemotePreview: { try await session.loadPreview($0) }
        ) {
            footer
        }
        .overlay {
            if session.thread == nil && session.connecting {
                ProgressView("Connecting…")
            }
        }
        .task(id: retry) {
            await session.run(using: store)
        }
        .task(id: session.modelCatalogKey) { await session.loadModels() }
        .task(id: pickedPhoto) { await importPhoto() }
    }

    private var earlierAction: (() -> Void)? {
        guard session.connected, session.nextCursor != nil else { return nil }
        return {
            _ = Task<Void, Never> { await session.loadEarlier() }
        }
    }

    @ViewBuilder
    private var footer: some View {
        @Bindable var session = session
        VStack(alignment: .leading, spacing: 8) {
            if let notice = session.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !session.connected && !session.connecting {
                Button("Reconnect") { retry += 1 }
            }
            SessionStatusView(status: session.displayStatus, hasModelControls: session.modelSelectionAvailable) {
                SessionModelControls(session: session)
            }
            if !session.archived {
                if !session.images.isEmpty {
                    attachmentRow
                }
                if photoPending {
                    ProgressView("Importing image…").font(.footnote)
                }
                ForEach(session.matchingCommands) { command in
                    Button {
                        composerFocused = false
                        Task { await session.run(command) }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(command.name).font(.body.monospaced())
                            Text(command.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .disabled(photoPending)
                }
                HStack(alignment: .bottom, spacing: 10) {
                    if session.capabilities.contains(.imageAttachments) {
                        PhotosPicker(selection: $pickedPhoto, matching: .images) {
                            Label("Attach Image", systemImage: "photo")
                        }
                        .disabled(photoPending || session.images.count >= 3)
                    }
                    TextField("Message", text: $session.draft, axis: .vertical)
                        .lineLimit(1...6)
                        .focused($composerFocused)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 16))
                        .accessibilityIdentifier("sessionComposer")
                    if session.transcript.activeTurnID != nil && session.capabilities.contains(.interrupt) {
                        Button("Stop", systemImage: "stop.fill") {
                            Task { await session.interrupt() }
                        }
                        .disabled(session.stopping || !session.connected)
                    } else if session.sending || session.startingCommand || session.transcript.awaitingTurnStart != nil {
                        ProgressView()
                            .accessibilityLabel("Starting turn")
                    } else {
                        Button("Send", systemImage: "arrow.up") {
                            composerFocused = false
                            Task { await session.send() }
                        }
                        .disabled(!session.canSend || photoPending)
                    }
                }
                .buttonStyle(.borderedProminent)
                .labelStyle(.iconOnly)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    private var photoPending: Bool { pickedPhoto != nil || importingPhoto }

    private var attachmentRow: some View {
        HStack {
            ForEach(session.images) { attachment in
                if let image = UIImage(data: attachment.jpeg) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(.rect(cornerRadius: 8))
                        .accessibilityHidden(true)
                }
                Button("Remove Image", systemImage: "xmark.circle") {
                    session.removeImage(attachment.id)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
            }
        }
    }

    private func importPhoto() async {
        guard let pickedPhoto else { return }
        importingPhoto = true
        defer {
            importingPhoto = false
            self.pickedPhoto = nil
        }
        do {
            guard let data = try await pickedPhoto.loadTransferable(type: Data.self),
                  let image = MobileImage.thumbnail(from: data, maximumPixelSize: 1600),
                  let jpeg = image.jpegData(compressionQuality: 0.8) else {
                throw BackendContentError.invalidImage
            }
            try Task.checkCancellation()
            try session.addImage(jpeg)
        } catch {
            if !Task.isCancelled { session.report(error) }
        }
    }
}
