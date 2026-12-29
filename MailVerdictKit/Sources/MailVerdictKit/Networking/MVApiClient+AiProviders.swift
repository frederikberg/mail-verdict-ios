import Foundation

extension MVApiClient {
    private static let aiProvidersPath = "/api/me/ai-providers"

    /// The AI providers in use that concern this person, with their answer to each.
    public func listAiProviders() async throws -> [AiProvider] { try await send(path: Self.aiProvidersPath) }

    /// Says yes or no per address and answers the list as it is then. A 409 is an address no longer in
    /// use: the list has changed under the question.
    public func answerAiProviders(
        _ answers: [String: Bool], timeout: TimeInterval? = nil
    ) async throws -> [AiProvider] {
        try await send(
            path: Self.aiProvidersPath, method: "PUT", body: try Self.encodeBody(["answers": answers]),
            timeout: timeout)
    }
}
