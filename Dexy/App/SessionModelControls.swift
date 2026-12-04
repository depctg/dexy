import SwiftUI

struct SessionModelControls: View {
    let session: LiveSession

    var body: some View {
        Section {
            if session.displayStatus.interactionMode == .plan {
                LabeledContent("Mode", value: "Plan")
            }
            if session.loadingModels {
                ProgressView("Loading models…")
            } else if let error = session.modelLoadError {
                Text(error).foregroundStyle(.secondary)
                Button("Retry") { Task { await session.loadModels() } }
            } else if session.models.isEmpty {
                Text("No models available").foregroundStyle(.secondary)
            } else {
                modelPicker
                if let model = session.selectedModelInfo, !model.reasoningEfforts.isEmpty {
                    Picker("Reasoning Effort", selection: Binding(get: { session.selectedEffort }, set: session.selectEffort)) {
                        if !model.reasoningEfforts.contains(session.selectedEffort ?? "") {
                            Text(session.displayStatus.reasoningLevel ?? "Default").tag(session.selectedEffort)
                        }
                        ForEach(model.reasoningEfforts, id: \.self) { effort in
                            Text(SessionStatus.effortLabel(effort)).tag(Optional(effort))
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .disabled(!session.canChangeModel)
                    .accessibilityIdentifier("reasoningPicker")
                }
            }
        } header: {
            Text("Generation")
        } footer: {
            if session.pendingOptions != nil { Text("Applies when you send your next message.") }
        }
        .task(id: session.modelCatalogKey) { await session.loadModels() }
    }

    private var modelPicker: some View {
        Picker("Model", selection: Binding(get: { session.selectedModel }, set: session.selectModel)) {
            if session.selectedModelInfo == nil {
                Text(session.selectedModel ?? "Default").tag(session.selectedModel)
            }
            ForEach(session.models) { model in
                Text(model.displayName).tag(Optional(model.id))
            }
        }
        .pickerStyle(.navigationLink)
        .disabled(!session.canChangeModel)
        .accessibilityIdentifier("modelPicker")
    }
}
