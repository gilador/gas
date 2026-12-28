import Foundation

public struct ProviderRegistry {
    public let providers: [any UsageProvider]

    public init(providers: [any UsageProvider]) {
        self.providers = providers
    }

    public static func makeDefault(tokenReader: TokenReader,
                                   codexAuthReader: CodexAuthReader,
                                   grokAuthReader: GrokAuthReader,
                                   geminiAuthReader: GeminiAuthReader = FileGeminiAuthReader(),
                                   httpClient: UsageHTTPClient,
                                   claudeBaseURL: URL,
                                   openAIBaseURL: URL,
                                   claudeRenewer: TokenRenewer? = nil,
                                   codexRenewer: TokenRenewer? = nil) -> ProviderRegistry {
        ProviderRegistry(providers: [
            ClaudeUsageProvider(tokenReader: tokenReader,
                                httpClient: httpClient,
                                baseURL: claudeBaseURL,
                                renewer: claudeRenewer),
            OpenAIUsageProvider(authReader: codexAuthReader,
                                httpClient: httpClient,
                                baseURL: openAIBaseURL,
                                renewer: codexRenewer),
            XAIUsageProvider(authReader: grokAuthReader, httpClient: GrokHTTPClient()),
            GeminiUsageProvider(authReader: geminiAuthReader, httpClient: GeminiHTTPClient())
        ])
    }
}
