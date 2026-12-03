import Foundation

/// Corta el dictado en tramos por las pausas para ir transcribiéndolos mientras se habla: al soltar la
/// tecla solo queda el último. Cada muestra se transcribe una sola vez, así que nunca cuesta más CPU que
/// transcribirlo todo de golpe (el streaming de Cactus reprocesa ventanas y con el Mac cargado se atasca).
struct Segmenter {
    static let rate = 16000
    static let minSeconds = 8       // no cortar tramos más cortos: el modelo acierta más con contexto
    static let maxSeconds = 25      // sin pausas, cortar igualmente por el punto más silencioso
    static let frame = rate / 50    // 20 ms
    static let pauseFrames = 15     // 300 ms de silencio cuentan como pausa

    private(set) var pending: [Float] = []

    /// Añade audio; devuelve un tramo cerrado si ya hay uno listo para transcribir.
    mutating func add(_ samples: [Float]) -> [Float]? {
        pending += samples
        guard pending.count >= Self.minSeconds * Self.rate, let cut = cutPoint() else { return nil }
        let segment = Array(pending[..<cut])
        pending.removeFirst(cut)
        return segment
    }

    /// Lo que queda sin cerrar (al soltar la tecla).
    mutating func take() -> [Float] {
        defer { pending = [] }
        return pending
    }

    /// Mitad de la última pausa tras los primeros `minSeconds / 2` s; o, pasados `maxSeconds`, el tramo
    /// de 300 ms más silencioso de la segunda mitad.
    private func cutPoint() -> Int? {
        let db = Self.levels(pending)
        guard db.count > Self.pauseFrames * 2 else { return nil }
        let floor = db.sorted()[db.count / 10]   // ruido de fondo aproximado
        let threshold = floor + 8
        let start = Self.minSeconds * 50 / 2

        var best: Int?
        var run = 0
        for i in start..<db.count {
            run = db[i] < threshold ? run + 1 : 0
            if run >= Self.pauseFrames, i + 1 == db.count || db[i + 1] >= threshold {
                best = i - run / 2
            }
        }
        if let best { return best * Self.frame }

        guard pending.count >= Self.maxSeconds * Self.rate else { return nil }
        var quietest = db.count / 2, lowest = Float.infinity
        for i in (db.count / 2)...(db.count - Self.pauseFrames) {
            let sum = db[i..<(i + Self.pauseFrames)].reduce(0, +)
            if sum < lowest { lowest = sum; quietest = i + Self.pauseFrames / 2 }
        }
        return quietest * Self.frame
    }

    /// Nivel en dB de cada fragmento de 20 ms.
    static func levels(_ pcm: [Float]) -> [Float] {
        (0..<(pcm.count / frame)).map { f in
            var sum: Float = 0
            for i in (f * frame)..<((f + 1) * frame) { sum += pcm[i] * pcm[i] }
            return 10 * log10(max(sum / Float(frame), 1e-12))
        }
    }
}
