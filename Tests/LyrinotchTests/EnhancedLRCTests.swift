import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class EnhancedLRCTests: XCTestCase {
    func testWordStartsPreserveGraphemesWhitespacePunctuationAndTerminalTag() throws {
        let lrc = "[00:12] <00:12.25>  🌙  <00:12.5>e\u{301}!\t<00:13.005>入港。  <00:15.00>"
        let line = try XCTUnwrap(LRCParser.parse(lrc).first)
        XCTAssertEqual(line.text, "🌙  e\u{301}!\t入港。")
        XCTAssertEqual(line.wordTimings, [
            LyricWordTiming(time: 12.25, characterOffset: 0),
            LyricWordTiming(time: 12.5, characterOffset: 3),
            LyricWordTiming(time: 13.005, characterOffset: 6)
        ])
        XCTAssertEqual(line.highlightedPrefix(at: 12.24), "")
        XCTAssertEqual(line.nextWordTime(after: 12), 12.25)
        XCTAssertEqual(line.highlightedPrefix(at: 12.25), "🌙  ")
        XCTAssertEqual(line.nextWordTime(after: 12.25), 12.5)
        XCTAssertEqual(line.highlightedPrefix(at: 12.5), "🌙  e\u{301}!\t")
        XCTAssertEqual(line.highlightedPrefix(at: 13.005), line.text)
        XCTAssertNil(line.nextWordTime(after: 13.005))
        XCTAssertEqual(line.highlightedPrefix(at: .nan), "")
        XCTAssertNil(line.nextWordTime(after: .infinity))
    }

    func testRepeatedTimestampsShiftWordsByTheSameDeltaAsEachLine() throws {
        let lines = LRCParser.parse("[offset:+125]\n[00:03.4][00:10.1]One <00:03.70>two")
        XCTAssertEqual(lines.map(\.time), [3.525, 10.225])
        XCTAssertEqual(lines.map(\.text), ["One two", "One two"])
        XCTAssertEqual(lines.first?.wordTimings.map(\.time), [3.525, 3.825])
        let repeatLine = try XCTUnwrap(lines.last)
        XCTAssertEqual(repeatLine.wordTimings.map(\.time), [10.225, 10.525])
        XCTAssertEqual(repeatLine.highlightedPrefix(at: 10.225), "One ")
        XCTAssertEqual(repeatLine.highlightedPrefix(at: 10.525), "One two")
    }

    func testNegativeOffsetCanClipSeveralWordsToZeroWithoutShiftingLaterWords() throws {
        let lines = LRCParser.parse("[offset:-500]\n[00:00][00:20]<00:00>月<00:00.3>光<00:00.7>入港")
        let line = try XCTUnwrap(lines.first)
        XCTAssertEqual(line.time, 0)
        XCTAssertEqual(line.highlightedPrefix(at: 0), "月光")
        XCTAssertEqual(line.nextWordTime(after: 0), 0.2)
        XCTAssertEqual(lines.last?.wordTimings.map(\.time), [19.5, 19.8, 20.2])
    }

    func testBlankMarkersDoNotCreateExtraWordsOrInventWordTiming() throws {
        let lines = LRCParser.parse("""
        [00:01]<00:01>One<00:01.15> <00:01.4><00:01.5>two<00:02>
        [00:02]<00:02>  <00:02.1>
        [00:03]Line only<00:04>
        [00:05]I <3 this <chorus>
        """)
        let line = try XCTUnwrap(lines.first)
        XCTAssertEqual(line.wordTimings.map(\.time), [1, 1.5])
        XCTAssertEqual(line.highlightedPrefix(at: 1), "One ")
        XCTAssertEqual(lines.dropFirst().map(\.text), ["", "Line only", "I <3 this <chorus>"])
        for plain in lines.dropFirst() {
            XCTAssertFalse(plain.hasWordTiming)
            XCTAssertEqual(plain.highlightedPrefix(at: 100), "")
            XCTAssertNil(plain.nextWordTime(after: 0))
        }
    }

    func testBadTimeMarkersOnlyDisableTheirOwnLine() throws {
        for bad in ["<00:00.5>", "<00:60>", "<00:02.x>", "<00:02.1234>", "<999:01.00>"] {
            let lines = LRCParser.parse("[00:01]<00:01.5>Safe \(bad)text\n[00:03]<00:03>Next")
            XCTAssertEqual(lines.first, LyricLine(time: 1, text: "Safe text"))
            XCTAssertEqual(lines.last?.hasWordTiming, true)
        }
        let joined = try XCTUnwrap(LRCParser.parse("[00:01]<00:01>e<00:02>\u{301}x").first)
        XCTAssertEqual(joined.text, "e\u{301}x")
        XCTAssertFalse(joined.hasWordTiming)
    }

    func testLegacyOrDamagedTablesKeepTheUnderlyingLyrics() throws {
        let plain = LyricLine(time: 1, text: "AB")
        let legacy = Data(#"{"time":1,"text":"AB"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(LyricLine.self, from: legacy), plain)
        let damaged = Data(#"{"time":1,"text":"AB","wordTimings":[{"time":1,"characterOffset":0},{}]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(LyricLine.self, from: damaged), plain)
        for word in [LyricWordTiming(time: .nan, characterOffset: 1),
                     LyricWordTiming(time: 0.5, characterOffset: 1),
                     LyricWordTiming(time: 2, characterOffset: 0),
                     LyricWordTiming(time: 2, characterOffset: .max)] {
            let line = LyricLine(time: 1, text: "AB", wordTimings: [
                LyricWordTiming(time: 1, characterOffset: 0), word
            ])
            XCTAssertEqual(line, plain)
        }
    }

    func testRepeatedRowsCannotMultiplyTheWordTimingBudget() throws {
        let limit = LyricsInputLimits.maximumWordTimingsPerLine
        let row = String(repeating: "<00:01>a", count: limit)
        let copies = LyricsInputLimits.maximumWordTimingsPerTimeline / limit
        let repeated = String(repeating: "[00:01]", count: copies + 1) + row
        let imported = try LocalLRCImporter().load(data: Data(repeated.utf8))
        let lines = imported.snapshot.lines
        XCTAssertEqual(lines.count, copies + 1)
        XCTAssertEqual(lines.first?.wordTimings.count, limit)
        XCTAssertEqual(lines.last?.hasWordTiming, false)
        XCTAssertEqual(lines.last?.text.count, limit)
        XCTAssertEqual(LRCParser.parse(repeated, maximumLines: 2).count, 2)
        let overlong = try XCTUnwrap(LRCParser.parse("[00:01]" + row + "<00:02>b").first)
        XCTAssertFalse(overlong.hasWordTiming)
        XCTAssertEqual(overlong.text.count, limit + 1)
    }

    func testLocalImportAndPinnedSnapshotKeepWordTimings() throws {
        let importer = LocalLRCImporter()
        let imported = try importer.load(data: Data("[00:12]<00:12>月<00:12.50>光<00:13>入<00:13.50>港".utf8))
        let store = PinnedLyricsStore.ephemeral()
        let track = Track(id: "local", name: "Test", artist: "Artist", album: nil,
                          duration: 90, position: 0, isPlaying: true)
        store.set(imported.snapshot, for: track)
        let loaded = try XCTUnwrap(store.snapshot(for: track))
        XCTAssertEqual(loaded, imported.snapshot)
        XCTAssertEqual(loaded.lines.first?.highlightedPrefix(at: 12.5), "月光")
        XCTAssertThrowsError(try importer.load(data: Data("[00:01]<00:01><00:02>".utf8))) {
            XCTAssertEqual($0 as? LocalLRCImportError, .noUsableTimedLyrics)
        }
    }

    func testWordTimestampEditsAffectIdentityAndFollowDurationScaling() throws {
        let lrc = "[00:00]A\n[00:40]<00:40>月<00:42>光\n[02:00]B"
        let snapshot = LyricsSnapshot(availability: .synced, lines: LRCParser.parse(lrc))
        let changed = LyricsSnapshot(availability: .synced, lines: LRCParser.parse(
            lrc.replacingOccurrences(of: "00:42", with: "00:43")
        ))
        XCTAssertNotEqual(snapshot.timelineFingerprint(duration: 100), changed.timelineFingerprint(duration: 100))
        let scaled = LyricTimelineAligner.durationScale(lines: snapshot.lines, trackDuration: 100)
        let line = try XCTUnwrap(scaled.lines.first(where: \.hasWordTiming))
        XCTAssertEqual(line.wordTimings.map(\.time), [40 * scaled.scale, 42 * scaled.scale])
        XCTAssertEqual(line.highlightedPrefix(at: line.time), "月")
    }

    func testDisplayConversionPreservesWordOffsetsAndTheRawCache() throws {
        let lines = LRCParser.parse("[00:01]<00:01>\u{98ce}<00:02>\u{58f0}")
        let snapshot = LyricsSnapshot(availability: .synced, lines: lines)
        var cache = LyricsDisplayCache()
        let converted = try XCTUnwrap(cache.display(snapshot: snapshot, duration: 100, traditional: true).first)
        XCTAssertEqual(converted.text, "風聲")
        XCTAssertEqual(converted.highlightedPrefix(at: 1), "風")
        XCTAssertEqual(converted.wordTimings, lines.first?.wordTimings)
        XCTAssertEqual(cache.display(snapshot: snapshot, duration: 100, traditional: false), lines)
        let expanded = LyricsDisplayCache.convertedLine(converted) {
            $0.replacingOccurrences(of: "風", with: "海風")
        }
        XCTAssertEqual(expanded.text, "海風聲")
        XCTAssertEqual(expanded.highlightedPrefix(at: 1), "海風")
        XCTAssertEqual(expanded.nextWordTime(after: 1), 2)
    }
}
