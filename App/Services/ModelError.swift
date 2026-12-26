import FoundationModels

/// What went wrong in the language model. iOS 27 throws other error types than iOS 26, for the same reasons.
enum ModelError {
    case refused, tooLong
    /// Worth another try later, such as when iOS limits use in the background.
    case temporary
    case other

    init(_ error: Error) {
        self = Self.current(error) ?? Self.older(error) ?? .other
    }

    private static func current(_ error: Error) -> ModelError? {
        guard #available(iOS 27, *) else { return nil }
        if let error = error as? LanguageModelError {
            return switch error {
            case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: .refused
            case .contextSizeExceeded: .tooLong
            case .rateLimited, .timeout: .temporary
            default: .other
            }
        }
        if error is SystemLanguageModel.Error || error is LanguageModelSession.Error { return .temporary }
        return nil
    }

    private static func older(_ error: Error) -> ModelError? {
        guard let error = error as? LanguageModelSession.GenerationError else { return nil }
        return switch error {
        case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: .refused
        case .exceededContextWindowSize: .tooLong
        case .rateLimited, .assetsUnavailable, .concurrentRequests: .temporary
        default: .other
        }
    }
}
