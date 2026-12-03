import CCactus
import Foundation

// Proceso auxiliar de Silbo: carga Whistle y transcribe lo que le llega por stdin.
//
// Petición : u32 longitud_idioma | idioma (UTF-8) | u32 n_muestras | n × Float32 (16 kHz mono)
// Respuesta: u32 longitud | JSON de cactus_transcribe   (longitud 0 = error)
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

guard CommandLine.arguments.count > 1,
      let model = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]), options: .alwaysMapped)
else { exit(2) }

let rc = model.withUnsafeBytes { raw in
    cactus_load(raw.bindMemory(to: UInt8.self).baseAddress, UInt64(raw.count))
}
guard rc == 0 else { exit(3) }
cactus_set_threads(2)

var out = [CChar](repeating: 0, count: 1 << 16)

while let langLen = readU32() {
    guard langLen <= 16 else { exit(4) }
    var lang = [UInt8](repeating: 0, count: langLen + 1)
    guard langLen == 0 || readExact(&lang, langLen), let count = readU32(), count <= 16000 * 130 else { exit(4) }

    var pcm = [Float](repeating: 0, count: count)
    guard count == 0 || readExact(&pcm, count * 4) else { exit(4) }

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
