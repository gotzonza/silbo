import CCactus
import Foundation
import Speech

// Silbo helper process: transcribes whatever arrives on stdin with Whistle or, if started with
// `--apple`, with Apple's SpeechTranscriber (macOS 26+) or, with `--tinyasr`, with TinyASR.
//
// Usage: silbo-engine <model.cact> | silbo-engine --apple | silbo-engine --tinyasr <model.tzf> <vad.onnx>
//        [--vocabulary "<word>\n<word>…"]
//
// --vocabulary: names and jargon to favour, one per line (custom vocabulary from Settings). TinyASR ignores them.
//
// Request : u32 language_length | language (UTF-8) | u32 n_samples | n × Float32 (16 kHz mono)
// Response: u32 length | JSON with "text"   (length 0 = error)
//
// With language "clean" the request is a cleanup (Foundation Models, macOS 26+) and carries text, not audio:
// u32 language_length | "clean" | u32 n_bytes | text (UTF-8)
// (little-endian integers). Exits when stdin closes, i.e. when the app lets go of it
// or dies, so no orphaned processes are left.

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
let vocabulary: [String] = {
    guard let i = CommandLine.arguments.firstIndex(of: "--vocabulary"), i + 1 < CommandLine.arguments.count
    else { return [] }
    return CommandLine.arguments[i + 1].split(separator: "\n").map(String.init)
}()
// Cactus takes the keywords as one newline-separated C string (nil = none).
let keywords: [CChar]? = vocabulary.isEmpty ? nil : Array(vocabulary.joined(separator: "\n").utf8CString)

var tinyASR: TinyASREngine?

if CommandLine.arguments[1] == "--tinyasr" {
    guard CommandLine.arguments.count > 3 else { exit(2) }
    tinyASR = TinyASREngine(model: CommandLine.arguments[2], vad: CommandLine.arguments[3])
    guard tinyASR != nil else { exit(3) }
} else if useApple {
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
        let text = AppleEngine.transcribe(pcm, language: code, vocabulary: vocabulary)
        let json = text.flatMap { try? JSONSerialization.data(withJSONObject: ["text": $0]) }
        reply(json.map { Array($0) } ?? [])
        continue
    }

    if let tinyASR {
        let text = tinyASR.transcribe(pcm, language: String(decoding: lang.prefix(langLen), as: UTF8.self))
        let json = text.flatMap { try? JSONSerialization.data(withJSONObject: ["text": $0]) }
        reply(json.map { Array($0) } ?? [])
        continue
    }

    let r = lang.withUnsafeBufferPointer { l in
        l.baseAddress!.withMemoryRebound(to: CChar.self, capacity: l.count) { code in
            if let keywords {
                keywords.withUnsafeBufferPointer { cactus_transcribe(pcm, Int32(count), code, $0.baseAddress, 0, &out, Int32(out.count)) }
            } else {
                cactus_transcribe(pcm, Int32(count), code, nil, 0, &out, Int32(out.count))
            }
        }
    }
    if r < 0 {
        reply([])
    } else {
        reply(out.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) })
    }
}
