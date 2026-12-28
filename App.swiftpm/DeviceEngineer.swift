import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Ingegnere sul dispositivo
// Il modello di Apple, dove c'è Apple Intelligence. Memoria piccola: niente strumenti, i dati glieli prepara l'app.

enum DeviceEngineer {
    static let name = "On device"

    private static let instructions = """
    The person's locale is en_GB. You MUST respond in English, unless the question is written in another language: then respond in that language.
    You are a Formula 1 race engineer. You explain to a fan the data you receive in <data>.
    Use only the numbers written there, with their unit, and do no calculations. What is estimated or likely stays estimated or likely.
    First the conclusion in one sentence, then at most four short points. If a piece of data is missing, say so.
    """

    /// nil: si può usare. Altrimenti il motivo, da mostrare.
    static var problem: String? {
        #if canImport(FoundationModels)
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.supportsLocale(Locale(identifier: "en_GB")) ? nil : "The model on this device does not support English yet."
        case .unavailable(.deviceNotEligible):
            return "This device does not have Apple Intelligence, so there is no built-in model."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "There is a built-in model, but Apple Intelligence is off: turn it on in Settings."
        case .unavailable(.modelNotReady):
            return "The built-in model is still downloading: try again later."
        case .unavailable:
            return "The built-in model is not available."
        }
        #else
        return "The built-in model is not available."
        #endif
    }

    /// `onText` riceve ogni volta tutto il testo scritto finora.
    static func answer(_ question: String, data: String, onText: @MainActor (String) -> Void) async throws {
        #if canImport(FoundationModels)
        var limit = PaneBrief.characters(context: SystemLanguageModel.default.contextSize)
        for attempt in 0..<2 {
            let session = LanguageModelSession(instructions: instructions)
            let prompt = "<data>\n\(PaneBrief.fit(data, characters: limit))\n</data>\n\n\(question)"
            do {
                for try await part in session.streamResponse(to: prompt) { await onText(part.content) }
                try Task.checkCancellation()
                return
            } catch let e as LanguageModelSession.GenerationError {
                if case .exceededContextWindowSize = e, attempt == 0 {
                    limit /= 2                      // la stima dei token era ottimista
                    continue
                }
                throw AIFailure(status: 0, message: text(e))
            }
        }
        #else
        throw AIFailure(status: 0, message: problem ?? "")
        #endif
    }

    #if canImport(FoundationModels)
    private static func text(_ e: LanguageModelSession.GenerationError) -> String {
        switch e {
        case .exceededContextWindowSize: return "This panel has too much data for the on-device model."
        case .guardrailViolation, .refusal: return "The on-device model declined to answer. Try rephrasing."
        case .assetsUnavailable: return "The on-device model is not ready: try again later."
        case .unsupportedLanguageOrLocale: return "The on-device model does not support this language yet."
        case .rateLimited, .concurrentRequests: return "The on-device model is busy: try again shortly."
        default: return "The on-device model stopped."
        }
    }
    #endif
}
