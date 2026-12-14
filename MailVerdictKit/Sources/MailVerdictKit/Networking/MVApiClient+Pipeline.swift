import Foundation

extension MVApiClient {

    public func getPipeline() async throws -> PipelineDocumentOut {
        try await send(path: "/api/pipeline")
    }

    public func getPipelineHealth() async throws -> [PipelineHealthEntryOut] {
        try await send(path: "/api/pipeline/health")
    }

    public func replacePipeline(_ request: PipelineWriteRequest) async throws -> PipelineDocumentOut {
        try await send(path: "/api/pipeline", method: "PUT", body: try Self.encodeBody(request))
    }

    public func updateStage(id: String, _ request: StageUpdateRequest) async throws -> PipelineDocumentOut {
        try await send(
            path: "/api/pipeline/stages/\(Self.pathSegment(id))", method: "PATCH", body: try Self.encodeBody(request))
    }

    public func deleteStage(id: String, baseRevision: Int?) async throws -> PipelineDocumentOut {
        let query = baseRevision.map { [URLQueryItem(name: "base_revision", value: String($0))] } ?? []
        return try await send(path: "/api/pipeline/stages/\(Self.pathSegment(id))", method: "DELETE", query: query)
    }

    public func reorderStages(_ request: StageReorderRequest) async throws -> PipelineDocumentOut {
        try await send(path: "/api/pipeline/stages/reorder", method: "POST", body: try Self.encodeBody(request))
    }

    public func listPipelineRevisions() async throws -> [PipelineRevisionSummary] {
        try await send(path: "/api/pipeline/revisions")
    }

    public func restorePipelineRevision(_ revision: Int) async throws -> PipelineDocumentOut {
        try await send(path: "/api/pipeline/revisions/\(revision)/restore", method: "POST")
    }
}
