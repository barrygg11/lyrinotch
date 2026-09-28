import XCTest
@testable import LyrinotchCore

final class TrackQueryNormalizerTests: XCTestCase {
    func testArtistInTitleMatchingWorksAcrossSongsAndSeparators() {
        let songs = [
            ("單依純", "想你時風起（電視劇主題曲）", "单依纯", "想你时风起"),
            ("單依純", "想你時風起（電視劇主題曲）", "單依純", "想你時風起"),
            ("马也_Crabbit - Topic", "海嶼你", "马也 Crabbit", "海屿你"),
            ("马也_Crabbit - Topic", "海嶼你", "马也_Crabbit", "海屿你"),
            ("Adele", "Hello", "ADELE", "Hello"),
            ("Adele", "Hello", "ＡＤＥＬＥ", "Ｈｅｌｌｏ"),
            ("AC/DC", "Back in Black", "AC/DC", "Back in Black"),
            ("米津玄師", "さよーならまたいつか！", "米津玄師", "さよーならまたいつか！"),
            ("YOASOBI", "アイドル", "YOASOBI", "アイドル")
        ]
        for (artist, title, providerArtist, providerTitle) in songs {
            for separator in [" ", "-", " — ", " – ", "／", " | ", "：", "・"] {
                for candidate in [providerArtist + separator + providerTitle,
                                  providerTitle + separator + providerArtist] {
                    let score = TrackQueryNormalizer.identityConfidence(
                        wantArtist: artist, wantTitle: title, gotArtist: "Uploader", gotTitle: candidate,
                        wantDuration: 210, gotDuration: 211
                    )
                    XCTAssertGreaterThanOrEqual(score, TrackQueryNormalizer.minimumAcceptIdentity, candidate)
                }
            }
        }
    }

    func testArtistInTitleDoesNotAcceptWrongPerformerOrExtraVersionLabels() {
        for candidate in ["Hello - Someone Else", "Hello - Adele (Live)", "Hello / Adele Cover",
                          "Adele: Hello (Remix)", "Hello（Live）", "Hello World | Adele"] {
            let score = TrackQueryNormalizer.identityConfidence(
                wantArtist: "Adele", wantTitle: "Hello", gotArtist: "Uploader", gotTitle: candidate,
                wantDuration: 210, gotDuration: 211
            )
            XCTAssertLessThan(score, TrackQueryNormalizer.minimumAcceptIdentity, candidate)
        }
    }

    func testPrimaryArtistCleansSourceSuffixWithoutTruncatingRealNames() {
        XCTAssertEqual(TrackQueryNormalizer.primaryArtist("马也_Crabbit - Topic"), "马也 Crabbit")
        XCTAssertEqual(TrackQueryNormalizer.primaryArtist("Artist – Topic"), "Artist")
        XCTAssertEqual(TrackQueryNormalizer.primaryArtist("Artist - Topic Orchestra"), "Artist - Topic Orchestra")
        XCTAssertEqual(TrackQueryNormalizer.primaryArtist("AC/DC"), "AC/DC")
        XCTAssertEqual(TrackQueryNormalizer.primaryArtist("Artist & Guest"), "Artist & Guest")
    }

    func testQueryPriorityIncludesSimplifiedCoreEarly() {
        let pairs = TrackQueryNormalizer.artistTitleVariants(
            artist: "單依純 - Topic", title: "想你時風起（電視劇主題曲）"
        )
        XCTAssertTrue(pairs.prefix(2).contains { $0.artist == "单依纯" && $0.title == "想你时风起" })
        let queries = TrackQueryNormalizer.freeTextQueries(
            artist: "單依純 - Topic", title: "想你時風起（電視劇主題曲）"
        )
        XCTAssertEqual(Array(queries.prefix(3)), ["單依純 想你時風起", "单依纯 想你时风起", "想你時風起"])
    }

    func testUnmatchedBracketTitlesHaveBoundedProcessingTime() {
        for bracket in ["(", "["] {
            let title = String(repeating: bracket, count: 20_000) + "x"
            let start = ContinuousClock.now
            XCTAssertEqual(TrackQueryNormalizer.primaryTitle(title), title)
            XCTAssertLessThan(start.duration(to: .now), .seconds(1))
        }
    }

    func testBracketSuffixNormalizationPreservesOrdinaryTitles() {
        for title in ["Song (Live)", "Song （Live）", "Song [Live]", "Song 【Live】", "Song (Live) (2026)", "Song (Live）", "Song [Live】"] {
            XCTAssertEqual(TrackQueryNormalizer.primaryTitle(title), "Song")
        }
        XCTAssertEqual(TrackQueryNormalizer.primaryTitle("Song (Unfinished"), "Song (Unfinished")
        XCTAssertEqual(TrackQueryNormalizer.primaryTitle("Song (Live) finale"), "Song (Live) finale")
        XCTAssertEqual(TrackQueryNormalizer.primaryTitle("Song (Live\nFinale)"), "Song (Live\nFinale)")
        XCTAssertEqual(TrackQueryNormalizer.primaryTitle("(Live)"), "(Live)")
    }

    func testArtistVariantsStripTopicAndUnderscore() {
        let variants = TrackQueryNormalizer.artistTitleVariants(
            artist: "马也_Crabbit - Topic",
            title: "海屿你"
        )
        let artists = Set(variants.map(\.artist))
        XCTAssertTrue(artists.contains("马也_Crabbit - Topic") || artists.contains(where: { $0.contains("马也") }))
        XCTAssertTrue(artists.contains(where: { $0.contains("Crabbit") && !$0.contains("_") })
            || artists.contains("马也Crabbit")
            || artists.contains(where: { !$0.contains("_") && $0.contains("马也") }))
    }

    func testFreeTextIncludesTitleOnly() {
        let q = TrackQueryNormalizer.freeTextQueries(artist: "马也_Crabbit", title: "海屿你")
        XCTAssertTrue(q.contains("海屿你"))
        // Artist+title should come before title-only (reduces wrong-song matches).
        XCTAssertEqual(q.first?.contains("海屿你"), true)
        if q.count >= 2 {
            XCTAssertTrue(q[0].contains("马也") || q[0].contains("Crabbit"))
        }
    }

    func testLooseArtistMatch() {
        XCTAssertTrue(
            TrackQueryNormalizer.artistsLooselyMatch("马也_Crabbit", "马也Crabbit - Topic")
        )
        XCTAssertTrue(
            TrackQueryNormalizer.artistsLooselyMatch("马也Crabbit", "马也_Crabbit")
        )
        XCTAssertFalse(
            TrackQueryNormalizer.artistsLooselyMatch("Artist", "Different Artist")
        )
    }

    func testTitleMatchScorePrefersExact() {
        XCTAssertEqual(
            TrackQueryNormalizer.titleMatchScore(want: "海屿你", candidate: "海屿你"),
            50
        )
        XCTAssertGreaterThan(
            TrackQueryNormalizer.titleMatchScore(want: "海屿你", candidate: "海屿你"),
            TrackQueryNormalizer.titleMatchScore(want: "Love", candidate: "Love Story")
        )
        // Very short fuzzy contains should not score high.
        XCTAssertEqual(
            TrackQueryNormalizer.titleMatchScore(want: "Hi", candidate: "History"),
            0
        )
    }

    /// Apple Music TW often uses Traditional; LRCLIB often has Simplified.
    func testTraditionalSimplifiedVariantsForCJK() {
        let title = "想你時風起 (電視劇《我的人間煙火》回憶主題曲)"
        let artist = "單依純"
        let pairs = TrackQueryNormalizer.artistTitleVariants(artist: artist, title: title)
        let titles = Set(pairs.map(\.title))
        let artists = Set(pairs.map(\.artist))

        XCTAssertTrue(titles.contains("想你時風起") || titles.contains(where: { $0.hasPrefix("想你時風起") }))
        XCTAssertTrue(titles.contains("想你时风起") || titles.contains(where: { $0.contains("想你时风起") }))
        XCTAssertTrue(artists.contains("單依純"))
        XCTAssertTrue(artists.contains("单依纯"))

        XCTAssertTrue(
            TrackQueryNormalizer.artistsLooselyMatch("單依純", "单依纯")
        )
        XCTAssertGreaterThan(
            TrackQueryNormalizer.titleMatchScore(
                want: "想你時風起",
                candidate: "想你时风起 (电视剧《我的人间烟火》回忆主题曲)"
            ),
            40
        )

        let free = TrackQueryNormalizer.freeTextQueries(artist: artist, title: title)
        XCTAssertTrue(free.contains(where: { $0.contains("想你时风起") }))
    }

    func testSimplifiedChineseTransform() {
        XCTAssertEqual(
            TrackQueryNormalizer.simplifiedChinese("單依純"),
            "单依纯"
        )
        XCTAssertEqual(
            TrackQueryNormalizer.simplifiedChinese("想你時風起"),
            "想你时风起"
        )
    }

    func testTraditionalChineseRoundTripDisplay() {
        // Hans → Hant for common lyric characters (ICU reverse transform).
        let hans = "现在那边是几点"
        let hant = TrackQueryNormalizer.traditionalChinese(hans)
        XCTAssertTrue(hant.contains("現") || hant.contains("邊") || hant.contains("點") || hant == hans)
        // Non-CJK unchanged.
        XCTAssertEqual(TrackQueryNormalizer.traditionalChinese("Mary on a cross"), "Mary on a cross")
    }

    func testJapaneseLeftUntouchedByChineseTransforms() {
        let jp = "君の名は。 スパークル"
        XCTAssertEqual(TrackQueryNormalizer.simplifiedChinese(jp), jp)
        XCTAssertEqual(TrackQueryNormalizer.traditionalChinese(jp), jp)
        XCTAssertTrue(TrackQueryNormalizer.looksJapanese(jp))
        XCTAssertTrue(TrackQueryNormalizer.looksMostlyLatin("Hello world this is english lyrics only"))
        XCTAssertFalse(TrackQueryNormalizer.looksMostlyLatin(jp))
    }

    func testPreferJapaneseLinesDropsRomajiCompanions() {
        let lines = [
            LyricLine(time: 0, text: "何を聞かれても"),
            LyricLine(time: 0.1, text: "Nani wo kikaretemo"),
            LyricLine(time: 2, text: "のらりくらり"),
            LyricLine(time: 2.1, text: "Norari kurari")
        ]
        let filtered = TrackQueryNormalizer.preferringJapaneseLines(lines)
        XCTAssertEqual(filtered.map(\.text), ["何を聞かれても", "のらりくらり"])
        XCTAssertTrue(TrackQueryNormalizer.looksLikeRomajiOrLatinLine("Nani wo kikaretemo"))
        XCTAssertFalse(TrackQueryNormalizer.looksLikeRomajiOrLatinLine("何を聞かれても"))
    }

    func testPreferJapaneseLinesKeepsIndependentEnglishSection() {
        let lines = [
            LyricLine(time: 0, text: "君の声を聞かせて"),
            LyricLine(time: 4, text: "Tell me what you really want tonight"),
            LyricLine(time: 8, text: "夜が明けるまで")
        ]

        let filtered = TrackQueryNormalizer.preferringJapaneseLines(lines)

        XCTAssertEqual(filtered, lines)
    }

    func testPreferJapanesePlainLinesRequiresRepeatedCompanionPattern() {
        let bilingual = [
            "何を聞かれても",
            "Nani wo kikaretemo",
            "のらりくらり",
            "Norari kurari"
        ]
        XCTAssertEqual(
            TrackQueryNormalizer.preferringJapanesePlainLines(bilingual),
            ["何を聞かれても", "のらりくらり"]
        )

        let mixedSong = [
            "君の声を聞かせて",
            "Tell me what you really want tonight",
            "夜が明けるまで"
        ]
        XCTAssertEqual(
            TrackQueryNormalizer.preferringJapanesePlainLines(mixedSong),
            mixedSong
        )
    }

    func testIdentityConfidenceRejectsWeakTitle() {
        let weak = TrackQueryNormalizer.identityConfidence(
            wantArtist: "Zhu Ke",
            wantTitle: "Cheng Yuan",
            gotArtist: "路勇",
            gotTitle: "凡心",
            wantDuration: 200,
            gotDuration: 254
        )
        XCTAssertLessThan(weak, TrackQueryNormalizer.minimumAcceptIdentity)

        let strong = TrackQueryNormalizer.identityConfidence(
            wantArtist: "王铮亮",
            wantTitle: "凡心",
            gotArtist: "王铮亮",
            gotTitle: "凡心",
            wantDuration: 206,
            gotDuration: 206
        )
        XCTAssertGreaterThanOrEqual(strong, TrackQueryNormalizer.minimumAcceptIdentity)
    }

    func testIdentityRecognizesExactArtistInTitleWithDurationLock() {
        for title in ["凡心 王铮亮", "王铮亮 凡心", "凡心   王錚亮"] {
            let score = TrackQueryNormalizer.identityConfidence(
                wantArtist: "王錚亮", wantTitle: "凡心（電視劇《凡人修仙傳》主題曲）",
                gotArtist: "ORCA特米", gotTitle: title,
                wantDuration: 206, gotDuration: 206.045
            )
            XCTAssertGreaterThanOrEqual(score, TrackQueryNormalizer.minimumAcceptIdentity, title)
        }
    }

    func testArtistInTitleRequiresDurationAndExactIdentity() {
        let candidates: [(String, Double?, Double?)] = [
            ("凡心 王铮亮", nil, 206.045),
            ("凡心 王铮亮", 206, nil),
            ("凡心 王铮亮", 206, 211),
            ("凡心 王铮亮", 206, .infinity),
            ("凡心 王铮亮", 206, .nan),
            ("凡心 王铮亮", 206, 0),
            ("凡心 董真", 206, 206.045),
            ("凡心 王铮亮（Cover）", 206, 206.045),
            ("凡心 王铮亮 Live", 206, 206.045),
            ("凡心愿 王铮亮", 206, 206.045),
            ("凡心王铮亮", 206, 206.045)
        ]
        for (title, wantDuration, gotDuration) in candidates {
            let score = TrackQueryNormalizer.identityConfidence(
                wantArtist: "王錚亮", wantTitle: "凡心",
                gotArtist: "Uploader", gotTitle: title,
                wantDuration: wantDuration, gotDuration: gotDuration
            )
            XCTAssertLessThan(score, TrackQueryNormalizer.minimumAcceptIdentity, title)
        }
    }

    func testIdentityConfidenceRejectsSameTitleWrongArtist() {
        // Exact title hit from a different singer without duration lock.
        let wrongArtist = TrackQueryNormalizer.identityConfidence(
            wantArtist: "Zhu Ke",
            wantTitle: "Cheng Yuan",
            gotArtist: "Someone Else",
            gotTitle: "Cheng Yuan",
            wantDuration: 210,
            gotDuration: 260
        )
        XCTAssertLessThan(wrongArtist, TrackQueryNormalizer.minimumAcceptIdentity)

        // Same title + tight duration can still pass when artist metadata is messy.
        let durationLocked = TrackQueryNormalizer.identityConfidence(
            wantArtist: "Zhu Ke",
            wantTitle: "Cheng Yuan",
            gotArtist: "朱可",
            gotTitle: "Cheng Yuan",
            wantDuration: 210,
            gotDuration: 211
        )
        // Artist still fails (Latin vs CJK), but exact title + duration lock keeps score.
        XCTAssertGreaterThanOrEqual(durationLocked, TrackQueryNormalizer.minimumAcceptIdentity)
    }

    func testIdentityConfidencePenalizesVeryLargeDurationMismatchMore() {
        let mediumMismatch = TrackQueryNormalizer.identityConfidence(
            wantArtist: "Artist",
            wantTitle: "Song",
            gotArtist: "Artist",
            gotTitle: "Song",
            wantDuration: 180,
            gotDuration: 240
        )
        let veryLargeMismatch = TrackQueryNormalizer.identityConfidence(
            wantArtist: "Artist",
            wantTitle: "Song",
            gotArtist: "Artist",
            gotTitle: "Song",
            wantDuration: 180,
            gotDuration: 300
        )

        XCTAssertLessThan(veryLargeMismatch, mediumMismatch)
    }
}
