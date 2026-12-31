import Foundation
import SilboCore

/// Where the downloaded TinyASR models live: ~/Library/Application Support/Silbo/TinyASR/<revision>.
/// Read by both processes; only the menu bar app downloads (see `TinyASRDownloader`).
enum TinyASRStore {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Silbo/TinyASR/\(TinyASR.revision.prefix(12))", isDirectory: true)

    static func url(_ file: TinyASR.File) -> URL { folder.appendingPathComponent(file.name) }

    /// The compressed file while it downloads.
    static func partial(_ file: TinyASR.File) -> URL { folder.appendingPathComponent(file.name + ".gz.part") }

    private static func exists(_ file: TinyASR.File) -> Bool { FileManager.default.fileExists(atPath: url(file).path) }

    /// What's left to download to dictate in `language`.
    static func missing(for language: String) -> [TinyASR.File] {
        guard let pack = TinyASR.pack(for: language) else { return [] }
        return [TinyASR.vad, pack.file].filter { !exists($0) }
    }

    static func isInstalled(for language: String) -> Bool {
        TinyASR.pack(for: language) != nil && missing(for: language).isEmpty
    }

    /// 0…1, from the size of the files on disk.
    static func progress(for language: String) -> Double {
        guard let pack = TinyASR.pack(for: language) else { return 0 }
        let files = [TinyASR.vad, pack.file]
        let done = files.reduce(0) { sum, f in
            if exists(f) { return sum + f.bytes }
            let size = (try? FileManager.default.attributesOfItem(atPath: partial(f).path)[.size]) as? Int
            return sum + min(size ?? 0, f.bytes)
        }
        return Double(done) / Double(files.reduce(0) { $0 + $1.bytes })
    }
}

/// Downloads TinyASR models from Hugging Face, one group of languages at a time. curl, shasum and gunzip do
/// the work in a subprocess, so the menu bar app spends no memory on it (like `Updater`). Main thread only.
final class TinyASRDownloader {
    private var process: Process?
    private var file: TinyASR.File?   // the model being downloaded
    /// The language being downloaded, if any.
    private(set) var language: String?

    /// Called when a download ends by itself (not when it's cancelled or replaced).
    var onEnd: (Bool) -> Void = { _ in }

    /// Downloads what `language` needs, unless it's already on its way. Replaces a download for other languages.
    func start(_ language: String) {
        guard let pack = TinyASR.pack(for: language) else { return }
        if process != nil, file == pack.file { return }
        cancel()
        let missing = TinyASRStore.missing(for: language)
        guard !missing.isEmpty else { return }

        // $1 = folder; then URL, SHA-256 and final path of each file. The file appears under its final name
        // only once verified. The trap stops curl too when this is cancelled.
        let script = """
        set -e
        mkdir -p "$1"; shift
        trap 'kill $! 2>/dev/null; exit 1' TERM
        while [ $# -gt 0 ]; do
            part="$3.gz.part"
            /usr/bin/curl -fsSL --retry 2 --connect-timeout 15 --speed-limit 1000 --speed-time 30 -o "$part" "$1" & wait $!
            echo "$2  $part" | /usr/bin/shasum -a 256 -c -s || { rm -f "$part"; exit 2; }
            /usr/bin/gunzip -c "$part" > "$3.tmp"
            mv "$3.tmp" "$3"
            rm -f "$part"
            shift 3
        done
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", script, "tinyasr", TinyASRStore.folder.path]
            + missing.flatMap { [$0.url, $0.sha256, TinyASRStore.url($0).path] }
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] dead in
            DispatchQueue.main.async {
                guard let self, self.process === dead else { return }
                self.process = nil
                self.file = nil
                self.language = nil
                let ok = dead.terminationStatus == 0
                if ok { Log.engine.info("TinyASR model downloaded") }
                else { Log.engine.error("TinyASR download failed (status \(dead.terminationStatus, privacy: .public))") }
                self.onEnd(ok)
            }
        }
        for f in missing { try? FileManager.default.removeItem(at: TinyASRStore.partial(f)) }
        do { try p.run() } catch {
            Log.engine.error("Couldn't start the TinyASR download")
            DispatchQueue.main.async { self.onEnd(false) }
            return
        }
        Log.engine.info("Downloading TinyASR model \(pack.file.name, privacy: .public)")
        process = p
        file = pack.file
        self.language = language
    }

    func cancel() {
        let p = process
        process = nil   // first, so its termination isn't reported
        file = nil
        language = nil
        p?.terminate()
        p?.waitUntilExit()   // it dies at once; two downloads must not write the same file
    }
}
