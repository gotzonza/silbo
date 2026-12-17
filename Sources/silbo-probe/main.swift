import CCactus
import Foundation

// Memory probe: loads Whistle (mmap), transcribes a 16 kHz mono PCM16 WAV and
// measures RSS/footprint at each phase.

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let r = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

func rssMB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    let r = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    return r == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
}

func report(_ label: String) {
    print(String(format: "%-28@ footprint %6.1f MB   RSS %6.1f MB", label as NSString, footprintMB(), rssMB()))
}

func readWAV(_ url: URL) throws -> [Float] {
    let d = try Data(contentsOf: url)
    var i = 12
    var pcm: [Float] = []
    while i + 8 <= d.count {
        let id = String(decoding: d[i..<i + 4], as: UTF8.self)
        let size = Int(d[i + 4]) | Int(d[i + 5]) << 8 | Int(d[i + 6]) << 16 | Int(d[i + 7]) << 24
        if id == "data" {
            let end = min(i + 8 + size, d.count)
            d[(i + 8)..<end].withUnsafeBytes { raw in
                let s = raw.bindMemory(to: Int16.self)
                pcm = s.map { Float($0) / 32768 }
            }
            break
        }
        i += 8 + size + (size & 1)
    }
    return pcm
}

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: silbo-probe <model.cact> <audio.wav> [language]"); exit(1) }
let lang = args.count > 3 ? args[3] : "es"

report("start")
let model = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .alwaysMapped)
report("model mapped")
let rc = model.withUnsafeBytes { raw in
    cactus_load(raw.bindMemory(to: UInt8.self).baseAddress, UInt64(raw.count))
}
print("cactus_load ->", rc, rc < 0 ? String(cString: cactus_last_error()) : "")
report("after cactus_load")

let pcm = try readWAV(URL(fileURLWithPath: args[2]))
print(String(format: "audio: %.1f s", Double(pcm.count) / 16000))
cactus_set_threads(2)

var out = [CChar](repeating: 0, count: 65536)
for n in 1...3 {
    let t0 = Date()
    let r = cactus_transcribe(pcm, Int32(pcm.count), lang, nil, 0, &out, Int32(out.count))
    let ms = Date().timeIntervalSince(t0) * 1000
    print(String(format: "run %d: rc=%d  %.0f ms", n, r, ms))
    if n == 1 { print(String(cString: out)) }
    report("after transcribing #\(n)")
}
