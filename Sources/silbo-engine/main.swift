import CCactus
import Foundation
import Speech

// Proceso auxiliar de Silbo: transcribe lo que le llega por stdin con Whistle o, si se arranca con
// `--apple`, con SpeechTranscriber de Apple (macOS 26+).
//
// Uso: silbo-engine <modelo.cact> | silbo-engine --apple
//
// Petición : u32 longitud_idioma | idioma (UTF-8) | u32 n_muestras | n × Float32 (16 kHz mono)
// Respuesta: u32 longitud | JSON con "text"   (longitud 0 = error)
//
// Con idioma "clean" la petición es de limpieza (Foundation Models, macOS 26+) y lleva texto, no audio:
// u32 longitud_idioma | "clean" | u32 n_bytes | texto (UTF-8)
// (enteros little-endian). Termina cuando stdin se cierra, es decir, cuando la app lo suelta
// o muere, así que nunca quedan procesos huérfanos.

func readExact(_ ptr: UnsafeMutableRawPointer, _ n: Int) -> Bool {
    var got = 0
    while got < n {
        let r = read(0, ptr + got, n - got)
        if r <= 0 { return false }
        got += r
    }
    return true
}

func readU32() -> Int? {
    var v: UInt32 = 0
    return readExact(&v, 4) ? Int(UInt32(littleEndian: v)) : nil
}

func writeAll(_ bytes: [UInt8]) {
    var off = 0
    while off < bytes.count {
        let w = bytes.withUnsafeBytes { write(1, $0.baseAddress! + off, bytes.count - off) }
        if w <= 0 { exit(1) }
        off += w
    }
}

func reply(_ body: [UInt8]) {
    var len = UInt32(body.count).littleEndian
    writeAll(withUnsafeBytes(of: &len) { Array($0) } + body)
}

guard CommandLine.arguments.count > 1 else { exit(2) }
let useApple = CommandLine.arguments[1] == "--apple"

if useApple {
    guard #available(macOS 26, *), SpeechTranscriber.isAvailable else { exit(3) }
} else {
    guard let model = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]), options: .alwaysMapped)
    else { exit(2) }
    let rc = model.withUnsafeBytes { raw in
        cactus_load(raw.bindMemory(to: UInt8.self).baseAddress, UInt64(raw.count))
    }
    guard rc == 0 else { exit(3) }
    cactus_set_threads(2)
}

var out = [CChar](repeating: 0, count: 1 << 16)

while let langLen = readU32() {
    guard langLen <= 16 else { exit(4) }
    var lang = [UInt8](repeating: 0, count: langLen + 1)
    guard langLen == 0 || readExact(&lang, langLen), let count = readU32(), count <= 16000 * 130 else { exit(4) }

    if lang.prefix(langLen) == Array("clean".utf8)[...] {
        var bytes = [UInt8](repeating: 0, count: count)
        guard count == 0 || readExact(&bytes, count) else { exit(4) }
        var cleaned: String?
        if #available(macOS 26, *) { cleaned = Cleanup.clean(String(decoding: bytes, as: UTF8.self)) }
        let json = cleaned.flatMap { try? JSONSerialization.data(withJSONObject: ["text": $0]) }
        reply(json.map { Array($0) } ?? [])
        continue
    }

    var pcm = [Float](repeating: 0, count: count)
    guard count == 0 || readExact(&pcm, count * 4) else { exit(4) }

    if useApple, #available(macOS 26, *) {
        let code = String(decoding: lang.prefix(langLen), as: UTF8.self)
        let text = AppleEngine.transcribe(pcm, language: code)
        let json = text.flatMap { try? JSONSerialization.data(withJSONObject: ["text": $0]) }
        reply(json.map { Array($0) } ?? [])
        continue
    }

    let r = lang.withUnsafeBufferPointer { l in
        l.baseAddress!.withMemoryRebound(to: CChar.self, capacity: l.count) { code in
            cactus_transcribe(pcm, Int32(count), code, nil, 0, &out, Int32(out.count))
        }
    }
    if r < 0 {
        reply([])
    } else {
        reply(out.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) })
    }
}
