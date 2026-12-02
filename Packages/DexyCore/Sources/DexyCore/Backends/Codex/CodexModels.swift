extension CodexBackend {
    public func listModels(for session: BackendSession, provider: String?) async throws -> [BackendModel] {
        var models: [BackendModel] = []
        var knownModels: Set<String> = []
        var seenCursors: Set<String> = []
        var cursor: String?
        repeat {
            let page = try await connection.request(
                "model/list", params: ModelQuery(modelProvider: provider, cursor: cursor), as: Models.self
            )
            for model in page.data where !model.hidden && !model.model.isEmpty && knownModels.insert(model.model).inserted {
                models.append(model.backendModel)
            }
            cursor = page.nextCursor
        } while cursor.map({ seenCursors.insert($0).inserted }) == true
        return models
    }

    private struct ModelQuery: Encodable {
        let modelProvider: String?
        let cursor: String?
    }

    private struct Models: Decodable {
        let data: [Model]
        let nextCursor: String?
    }

    private struct Model: Decodable {
        struct Effort: Decodable { let reasoningEffort: String }

        let model: String
        let displayName: String
        let hidden: Bool
        let supportedReasoningEfforts: [Effort]
        let defaultReasoningEffort: String?

        var backendModel: BackendModel {
            var seen: Set<String> = []
            let efforts = supportedReasoningEfforts.map(\.reasoningEffort).filter { !$0.isEmpty && seen.insert($0).inserted }
            return BackendModel(id: model, displayName: displayName.isEmpty ? model : displayName,
                                reasoningEfforts: efforts, defaultReasoningEffort: defaultReasoningEffort)
        }
    }
}
