import DexyCore
import ImageIO
import PhotosUI
import SwiftUI

struct SessionComposer: View {
    @Bindable var session: LiveSession
    @FocusState private var focused: Bool
    @State private var pickedPhotos: [PhotosPickerItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let commandError = session.commandError {
                Text(commandError).font(.caption).foregroundStyle(.secondary)
            }
            if !session.matchingCommands.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(session.matchingCommands) { command in
                            commandRow(command)
                        }
                    }
                }
                .frame(height: min(168, CGFloat(session.matchingCommands.count) * 54))
                .scrollBounceBehavior(.basedOnSize)
                .background(.background, in: .rect(cornerRadius: 12))
                .accessibilityIdentifier("sessionCommands")
            }

            VStack(alignment: .leading, spacing: 4) {
                if !session.images.isEmpty { DraftPhotos(session: session) }
                if photosPending {
                    ProgressView("Importing photos…")
                        .font(.caption)
                        .padding(.horizontal, 12)
                }
                HStack(alignment: .bottom, spacing: 4) {
                    if session.capabilities.contains(.imageAttachments) {
                        PhotosPicker(
                            selection: $pickedPhotos,
                            maxSelectionCount: max(1, session.remainingImageSlots),
                            selectionBehavior: .ordered,
                            matching: .images
                        ) {
                            Image(systemName: "plus")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(photosPending || session.remainingImageSlots == 0)
                        .accessibilityLabel("Add photos")
                        .accessibilityIdentifier("composerAttachments")
                    }

                    TextField("Message", text: $session.draft, axis: .vertical)
                        .lineLimit(1...6)
                        .focused($focused)
                        .padding(.leading, session.capabilities.contains(.imageAttachments) ? 0 : 12)
                        .padding(.vertical, 11)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("sessionComposer")

                    submissionControl
                }
            }
            .padding(4)
            .background(.fill.tertiary, in: .rect(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.quaternary).allowsHitTesting(false) }
            .accessibilityElement(children: .contain)
        }
        .task(id: pickedPhotos) { await importPhotos() }
    }

    private func commandRow(_ command: BackendSlashCommand) -> some View {
        Button {
            if command.argument == .required, !session.hasArgument(for: command) {
                session.draft = command.name + " "
                focused = true
            } else {
                focused = false
                Task { await session.run(command) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(command.name).font(.subheadline.monospaced())
                Text(command.detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(photosPending)
        .accessibilityIdentifier("slashCommand-\(command.name)")
    }

    @ViewBuilder private var submissionControl: some View {
        if session.finishingSubmission {
            ProgressView()
                .frame(width: 44, height: 44)
                .accessibilityLabel(session.stopping ? "Stopping turn" : "Sending message")
        } else if session.canSend {
            action("Send", symbol: "arrow.up", disabled: photosPending) {
                focused = false
                Task { await session.send() }
            }
        } else if session.canStop {
            action("Stop", symbol: "stop.fill") { Task { await session.interrupt() } }
        } else if session.connected, session.activeTurnID != nil {
            ProgressView()
                .frame(width: 44, height: 44)
                .accessibilityLabel("Turn in progress")
        } else {
            action("Send", symbol: "arrow.up", disabled: true) {}
        }
    }

    private func action(_ title: String, symbol: String, disabled: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(disabled ? Color.secondary : Color.accentColor, in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(title)
    }

    private var photosPending: Bool { !pickedPhotos.isEmpty }

    private func importPhotos() async {
        let selection = pickedPhotos
        guard !selection.isEmpty else { return }
        defer {
            if !Task.isCancelled, pickedPhotos == selection { pickedPhotos = [] }
        }

        var jpegs: [Data] = []
        var failure: (any Error)?
        for photo in selection.prefix(session.remainingImageSlots) {
            do {
                guard let data = try await photo.loadTransferable(type: Data.self),
                      let image = MobileImage.thumbnail(from: data, maximumPixelSize: 1600),
                      let jpeg = image.jpegData(compressionQuality: 0.8) else {
                    throw BackendContentError.invalidImage
                }
                try Task.checkCancellation()
                guard jpeg.count <= DraftImage.byteLimit else { throw BackendContentError.attachmentTooLarge }
                jpegs.append(jpeg)
            } catch {
                if Task.isCancelled { return }
                failure = error
            }
        }

        guard !Task.isCancelled else { return }
        do { try session.addImages(jpegs) } catch { failure = error }
        if let failure { session.report(failure) }
    }
}

struct DraftPhotos: View {
    let session: LiveSession

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(session.images) { attachment in
                    ZStack(alignment: .topTrailing) {
                        if let image = UIImage(data: attachment.jpeg) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 60, height: 60)
                                .clipShape(.rect(cornerRadius: 10))
                                .accessibilityLabel("Unsent photo")
                                .accessibilityHidden(!session.readOnly)
                        }
                        if !session.readOnly {
                            Button {
                                session.removeImage(attachment.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.75))
                                    .frame(width: 44, height: 44, alignment: .topTrailing)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove photo")
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("composerPhotoDrafts")
    }
}

private enum MobileImage {
    static func thumbnail(from data: Data, maximumPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }
}
