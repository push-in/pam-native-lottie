// macOS/iOS-SDK check of the shared Swift core (cache, in-flight joins, playback policy, colors,
// bounded file reads and downloads, against a local HTTP server on 127.0.0.1).
// Run on a Mac from the package root:
//   swiftc -O ios/Sources/LottieCore.swift tests/ios-core/main.swift -o .build/lottie-core && .build/lottie-core
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    if condition() { print("PASS \(label)") } else { failures += 1; print("FAIL \(label)") }
}

let lru = LottieLRU<String>(maxEntries: 2, maxBytes: 100)
lru.put("a", "A", bytes: 10)
lru.put("b", "B", bytes: 10)
_ = lru["a"]
lru.put("c", "C", bytes: 10)
check(lru.order == ["a", "c"], "count eviction keeps the recently used entry")
lru.put("d", "D", bytes: 95)
check(lru.order == ["d"] && lru.bytes == 95, "byte eviction")
lru.put("huge", "H", bytes: 101)
check(lru["huge"] == nil, "entries above the budget are not cached")
let trimmed = LottieLRU<String>(maxEntries: 4, maxBytes: 100)
for key in ["a", "b", "c", "d"] { trimmed.put(key, key, bytes: 20) }
trimmed.trim(keeping: 0.5)
check(trimmed.order == ["c", "d"], "memory warning keeps half")
trimmed.trim(keeping: 0)
check(trimmed.count == 0 && trimmed.bytes == 0, "trim to zero")

let inFlight = LottieInFlight<String>()
var seen: [String] = []
check(inFlight.join("k") { seen.append("1:\($0)") }, "first request loads")
check(!inFlight.join("k") { seen.append("2:\($0)") }, "second request joins")
inFlight.complete("k", "ok")
check(seen == ["1:ok", "2:ok"] && inFlight.pending("k") == 0, "both callbacks complete once")

check(lottiePlayback(playing: true, progress: nil, onScreen: true, reduceMotion: false, finished: false) == .run, "runs on screen")
check(lottiePlayback(playing: true, progress: nil, onScreen: false, reduceMotion: false, finished: false) == .pause, "pauses off screen")
check(lottiePlayback(playing: false, progress: nil, onScreen: true, reduceMotion: false, finished: false) == .pause, "pauses when not playing")
check(lottiePlayback(playing: true, progress: nil, onScreen: true, reduceMotion: false, finished: true) == .pause, "one-shot stays finished")
check(lottiePlayback(playing: true, progress: nil, onScreen: true, reduceMotion: true, finished: false) == .firstFrame, "reduced motion")
check(lottiePlayback(playing: true, progress: 0.5, onScreen: true, reduceMotion: false, finished: false) == .pin, "pinned progress")

check(lottieColor("#f00").map { $0.0 == 1 && $0.1 == 0 && $0.3 == 1 } ?? false, "#rgb")
check(lottieColor("#10203080").map { abs($0.3 - 128.0 / 255) < 1e-9 } ?? false, "#rrggbbaa")
check(lottieColor("red") == nil && lottieColor("#12345") == nil, "invalid colors")

// Bounded file reads.
let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lottie-core-\(getpid())")
try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let smallFile = directory.appendingPathComponent("small.json").path
let bigFile = directory.appendingPathComponent("big.json").path
_ = FileManager.default.createFile(atPath: smallFile, contents: Data(repeating: 0x20, count: 1_024))
_ = FileManager.default.createFile(atPath: bigFile, contents: Data(repeating: 0x20, count: 3 * 1_024 * 1_024))
check(lottieReadFile(atPath: smallFile, limit: 1_024)?.count == 1_024, "file at the limit is read")
check(lottieReadFile(atPath: bigFile, limit: 64 * 1_024) == nil, "file above the limit is refused")
check(lottieReadFile(atPath: directory.appendingPathComponent("none").path, limit: 1_024) == nil, "missing file")
try? FileManager.default.removeItem(at: directory)

// Bounded downloads, against a local server: one thread per connection, the route picks the answer.
signal(SIGPIPE, SIG_IGN)
func sendAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
    var offset = 0
    while offset < bytes.count {
        let sent = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        if sent <= 0 { return false }
        offset += sent
    }
    return true
}
let threeMiB = 3 * 1_024 * 1_024
func serve(_ client: Int32) {
    defer { close(client) }
    var request = [UInt8](repeating: 0, count: 4_096)
    let length = read(client, &request, request.count)
    guard length > 0, let line = String(decoding: request[0..<length], as: UTF8.self).split(separator: "\r\n").first else { return }
    let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
    func head(_ status: String, _ headers: String) -> Bool { sendAll(client, Array("HTTP/1.1 \(status)\r\n\(headers)Connection: close\r\n\r\n".utf8)) }
    switch path {
    case "/small":
        _ = head("200 OK", "Content-Length: 2\r\n") && sendAll(client, Array("{}".utf8))
    case "/length":
        // announces 3 MiB, then sends it
        guard head("200 OK", "Content-Length: \(threeMiB)\r\n") else { return }
        _ = sendAll(client, [UInt8](repeating: 0x20, count: threeMiB))
    case "/unannounced":
        // 3 MiB without a length, until the connection closes
        guard head("200 OK", "") else { return }
        for _ in 0..<(threeMiB / 65_536) where sendAll(client, [UInt8](repeating: 0x20, count: 65_536)) {}
    case "/trickle":
        // one byte every 100 ms: never idle long enough for the request timeout
        guard head("200 OK", "Content-Length: 1000\r\n") else { return }
        for _ in 0..<1_000 {
            usleep(100_000)
            if !sendAll(client, [0x20]) { return }
        }
    default:
        _ = head("404 Not Found", "Content-Length: 0\r\n")
    }
}
#if canImport(Glibc)
let listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
#else
let listener = socket(AF_INET, SOCK_STREAM, 0)
#endif
var address = sockaddr_in()
address.sin_family = sa_family_t(AF_INET)
address.sin_addr.s_addr = inet_addr("127.0.0.1")
address.sin_port = 0
var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
_ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, addressLength) } }
_ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &addressLength) } }
listen(listener, 16)
let port = UInt16(bigEndian: address.sin_port)
Thread {
    while true {
        let client = accept(listener, nil, nil)
        if client < 0 { return }
        Thread { serve(client) }.start()
    }
}.start()

let downloads = LottieDownloads(limit: 64 * 1_024, requestTimeout: 5, resourceTimeout: 1.5, maxConnectionsPerHost: 2)
func fetch(_ path: String) -> (LottieDownloads.Outcome?, TimeInterval) {
    let done = DispatchSemaphore(value: 0)
    var result: LottieDownloads.Outcome?
    let started = Date()
    downloads.fetch(URL(string: "http://127.0.0.1:\(port)\(path)")!) { outcome in
        result = outcome
        done.signal()
    }
    _ = done.wait(timeout: .now() + 10)
    return (result, Date().timeIntervalSince(started))
}
func failure(_ outcome: LottieDownloads.Outcome?) -> String? {
    if case let .failed(message)? = outcome { return message }
    return nil
}
if case let (.data(data)?, _) = fetch("/small") { check(data == Data("{}".utf8), "download under the limit") } else { check(false, "download under the limit") }
check(failure(fetch("/length").0) == LottieDownloads.tooLarge, "announced length above the limit is refused")
check(failure(fetch("/unannounced").0) == LottieDownloads.tooLarge, "body above the limit is refused while it arrives")
check(failure(fetch("/missing").0) == "HTTP 404", "HTTP status")
let (trickled, trickleTime) = fetch("/trickle")
check(failure(trickled) == LottieDownloads.timedOut && trickleTime < 5, "a trickling response ends at the total timeout (\(Int(trickleTime * 1_000)) ms)")

print(failures == 0 ? "OK" : "\(failures) failures")
exit(failures == 0 ? 0 : 1)
