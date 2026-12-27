import Foundation
import LyrinotchCore
import Observation

/// One visible lyric and at most one speculative next line. The owner
/// invalidates the line identity whenever the timeline is replaced.
@MainActor
@Observable
final class TranslationCoordinator {
    typealias Translate = @MainActor (String, String) async -> String?

    private let translate: Translate
    @ObservationIgnored private var task: Task<Void, Never>?
    private var index: Int?
    private var source: String?
    private var target: String?
    private(set) var current: String?

    init(translate: @escaping Translate) {
        self.translate = translate
    }

    func text(for index: Int?, target: String) -> String? {
        guard let index, self.index == index, self.target == target else { return nil }
        return current
    }

    func update(
        lines: [LyricLine],
        index: Int?,
        target: String,
        isAllowed: @escaping @MainActor () -> Bool,
        onChange: @escaping @MainActor () -> Void
    ) {
        guard let index, lines.indices.contains(index), isAllowed() else {
            cancel()
            return
        }
        // Display updates within the same line need no string processing.
        guard self.index != index || self.target != target else { return }
        let source = lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { cancel(); return }
        self.index = index
        if self.source == source, self.target == target {
            if current != nil { onChange() }
            return
        }
        self.source = source
        self.target = target
        task?.cancel()
        current = nil
        task = Task { [weak self, translate] in
            guard !Task.isCancelled, self != nil, isAllowed() else { return }
            let text = await translate(source, target)
            guard let self, !Task.isCancelled, isAllowed() else { return }
            self.current = target == "zh-TW" ? text.map(TrackQueryNormalizer.traditionalChinese) : text
            if self.current != nil { onChange() }
            // Rendering may have hidden the last window or advanced the line.
            guard !Task.isCancelled, isAllowed() else { return }
            let next = lines.dropFirst(index + 1).lazy
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0 != source }
            if let next { _ = await translate(next, target) }
            if !Task.isCancelled { self.task = nil }
        }
    }

    func cancel(keepingCurrentLine: Bool = false) {
        guard task != nil || index != nil else { return }
        task?.cancel()
        task = nil
        guard !keepingCurrentLine else { return }
        current = nil
        index = nil
        source = nil
        target = nil
    }

    deinit { task?.cancel() }
}
