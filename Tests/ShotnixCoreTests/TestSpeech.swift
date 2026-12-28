import Foundation

/// Speech made by macOS's `say`. It sometimes never returns (its speech
/// service hangs), which held up a whole run: each try gets 20 seconds.
enum TestSpeech {
    /// `say`'s exit status, or -1 when it hung twice.
    @discardableResult
    static func say(_ arguments: [String]) throws -> Int32 {
        for _ in 0..<2 {
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = arguments
            let done = DispatchSemaphore(value: 0)
            say.terminationHandler = { _ in done.signal() }
            try say.run()
            if done.wait(timeout: .now() + 20) == .success { return say.terminationStatus }
            say.terminate()
        }
        return -1
    }
}
