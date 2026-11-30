import Combine
import Foundation

/// Pure index maths for the For You carousel. Kept separate from SwiftUI so a
/// shell check can verify wrap-around and clamping without launching the app.
enum HeroPagerMath {
    static func clampedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index, 0), count - 1)
    }

    /// Wraps in both directions. A negative delta from the first slide lands on
    /// the last one, which is what the left chevron should do.
    static func wrappedIndex(from index: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let current = ((index % count) + count) % count
        return (((current + delta) % count) + count) % count
    }
}

/// Owns the carousel index and its auto-advance timer. Explicit pause reasons
/// are a set so hover, keyboard focus and the user's pause button cannot undo
/// one another.
@MainActor
final class HeroPager: ObservableObject {
    enum PauseReason: Hashable {
        case hover
        case focus
        case manual
        case playback
        case sheet
    }

    static let interval: TimeInterval = 8

    @Published private(set) var index = 0
    @Published private(set) var isPaused = false

    private var count = 0
    private var reasons: Set<PauseReason> = []
    private var task: Task<Void, Never>?

    var isManualPaused: Bool { reasons.contains(.manual) }

    func configure(count: Int) {
        self.count = count
        let clamped = HeroPagerMath.clampedIndex(index, count: count)
        if clamped != index { index = clamped }
        restart()
    }

    func move(by delta: Int) {
        guard count > 0 else { return }
        index = HeroPagerMath.wrappedIndex(from: index, delta: delta, count: count)
        restart()
    }

    func jump(to target: Int) {
        index = HeroPagerMath.clampedIndex(target, count: count)
        restart()
    }

    func setPause(_ reason: PauseReason, active: Bool) {
        if active {
            reasons.insert(reason)
        } else {
            reasons.remove(reason)
        }
        let paused = !reasons.isEmpty
        if paused != isPaused { isPaused = paused }
        restart()
    }

    func toggleManualPause() {
        setPause(.manual, active: !reasons.contains(.manual))
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func restart() {
        task?.cancel()
        task = nil
        guard count > 1, reasons.isEmpty else { return }

        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.index = HeroPagerMath.wrappedIndex(from: self.index, delta: 1, count: self.count)
            self.restart()
        }
    }
}
