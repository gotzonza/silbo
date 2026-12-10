import os

/// Registro del dictado. Para verlo:
/// `log show --last 30m --predicate 'subsystem == "dev.silbo.Silbo"' --info`
/// (o `log stream` con el mismo predicado mientras se dicta). Nunca registra el texto dictado.
enum Log {
    static let dictation = Logger(subsystem: "dev.silbo.Silbo", category: "dictation")
    static let engine = Logger(subsystem: "dev.silbo.Silbo", category: "engine")
}

/// Segundos de audio a 16 kHz, para los mensajes de registro.
func seconds(_ samples: Int) -> String { String(format: "%.1f s", Double(samples) / 16000) }
