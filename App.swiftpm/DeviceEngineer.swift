import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Ingegnere sul dispositivo
// Il modello di Apple, dove c'è Apple Intelligence. Memoria piccola: niente strumenti, i dati glieli prepara l'app.

enum DeviceEngineer {
    static let name = "Sul dispositivo"

    private static let instructions = """
    The person's locale is it_IT. You MUST respond in Italian.
    Sei un ingegnere di pista della Formula 1. Spieghi a un appassionato i dati che ricevi in <dati>.
    Usa solo i numeri scritti lì, con la loro unità, e non fare calcoli. Ciò che è stimato o probabile resta stimato o probabile.
    Prima la conclusione in una frase, poi al massimo quattro punti brevi. Se un dato manca, dillo.
    """

    /// nil: si può usare. Altrimenti il motivo, da mostrare.
    static var problem: String? {
        #if canImport(FoundationModels)
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.supportsLocale(Locale(identifier: "it_IT")) ? nil : "Il modello di questo dispositivo non parla ancora italiano."
        case .unavailable(.deviceNotEligible):
            return "Questo dispositivo non ha Apple Intelligence, quindi il modello integrato non c'è."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Il modello integrato c'è, ma Apple Intelligence è spenta: si accende nelle Impostazioni."
        case .unavailable(.modelNotReady):
            return "Il modello integrato si sta ancora scaricando: riprova più tardi."
        case .unavailable:
            return "Il modello integrato non è disponibile."
        }
        #else
        return "Il modello integrato non è disponibile."
        #endif
    }

    /// `onText` riceve ogni volta tutto il testo scritto finora.
    static func answer(_ question: String, data: String, onText: @MainActor (String) -> Void) async throws {
        #if canImport(FoundationModels)
        var limit = PaneBrief.characters(context: SystemLanguageModel.default.contextSize)
        for attempt in 0..<2 {
            let session = LanguageModelSession(instructions: instructions)
            let prompt = "<dati>\n\(PaneBrief.fit(data, characters: limit))\n</dati>\n\n\(question)"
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
        case .exceededContextWindowSize: return "I dati di questo pannello sono troppi per il modello del dispositivo."
        case .guardrailViolation, .refusal: return "Il modello del dispositivo non ha voluto rispondere. Prova a riformulare."
        case .assetsUnavailable: return "Il modello del dispositivo non è pronto: riprova più tardi."
        case .unsupportedLanguageOrLocale: return "Il modello del dispositivo non parla ancora italiano."
        case .rateLimited, .concurrentRequests: return "Il modello del dispositivo è occupato: riprova tra poco."
        default: return "Il modello del dispositivo si è fermato."
        }
    }
    #endif
}
