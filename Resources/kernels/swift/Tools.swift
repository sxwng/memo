// What Memo adds to a Swift block, available in every one.
import Foundation

@_silgen_name("memo_send") func memoSend(_ kind: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>)
@_silgen_name("memo_failed") func memoFailed(_ text: UnsafePointer<CChar>)

/// Shows the value of a block's last line, unless it has none.
public func memoShow<T>(_ value: T) {
    if T.self == Void.self { return }
    let text = value is String ? String(reflecting: value) : "\(value)"
    memoSend("result", text)
}

/// Runs a block that uses await outside a function, and returns when it is done.
public func memoWait(_ body: @escaping @MainActor () async throws -> Void) {
    var done = false
    Task { @MainActor in
        do { try await body() } catch { memoFailed("\(error)") }
        done = true
    }
    while !done { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
}
