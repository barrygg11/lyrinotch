# 安全修正驗證紀錄

日期：2026-09-14。範圍：本機工作目錄中已確認的三項問題；保留原有未提交變更。

結果：`fixed`。三項原始問題的觸發路徑已修正，相關回歸測試與專案要求的檢查通過。

## 修正與安全邊界

1. **套用搜尋歌詞繞過麥克風校準設定**：`applyLyricsSearchHit` 改用自動校準語意，遵守 `autoCalibrateLyricOffset`，不再授予關閉設定時重試的權限。明確的手動重新校準入口維持可用。測試觀察進入校準前的注入回呼，未開啟麥克風。
2. **歌名括號尾綴造成過量運算**：以線性字串掃描取代會回溯的未錨定正規表示式。保留半／全形括號、混合括號、多個尾綴、換行邊界及空結果回退行為。
3. **播放器欄位注入及巨大時間值導致崩潰**：Music／Spotify 在序列化前拒絕含分隔字元的文字欄位；解析器僅接受 8 或 9 個欄位，並使用既有的有限值與 24 小時上限。Spotify 先從毫秒換算為秒。兩個 UI 時間顯示入口共用安全格式化函式，在轉為整數前驗證，防止直接建立或修改 Track 繞過解析器。

這些修改分別落在原有授權判斷、歌名正規化及播放器輸入／顯示邊界，沿用現有驗證規則與錯誤語意，無須更換播放器通訊格式。

## 修改的程式與測試

- `Sources/Lyrinotch/App/AppModel.swift`
- `Sources/Lyrinotch/App/TapSyncView.swift`
- `Sources/LyrinotchCore/Services/Lyrics/TrackQueryNormalizer.swift`
- `Sources/LyrinotchCore/Services/Music/MusicAppleScript.swift`
- `Sources/LyrinotchCore/Services/Music/MusicNowPlayingParser.swift`
- `Sources/LyrinotchCore/Services/Spotify/SpotifyScriptExecutor.swift`
- `Sources/LyrinotchCore/Services/Spotify/SpotifyNowPlayingParser.swift`
- `Sources/LyrinotchCore/UI/NotchOverlayView.swift`
- `Sources/LyrinotchCore/Utilities/PlaybackTimeFormatter.swift`（新增）
- `Tests/LyrinotchTests/AppModelRegressionTests.swift`
- `Tests/LyrinotchTests/TrackQueryNormalizerTests.swift`
- `Tests/LyrinotchTests/PlayerPayloadSafetyTests.swift`（新增）
- `Tests/LyrinotchTests/PlaybackTimeFormatterTests.swift`（新增）

## 驗證

### 修正前重現

校準偏好、播放器異常值及未閉合括號的回歸測試在修正前失敗，正常歌名及普通時間值對照通過。兩種 20,000 個未閉合括號的歌名各耗時約 4.57 秒。新增格式化介面的測試在介面實作前無法編譯；巨大有限數值轉整數的原始問題另已在隔離重現中確認。

### 語法與編譯

- `git diff --check`：通過。
- 使用 `/usr/bin/osacompile -o <temporary-output> -` 編譯兩個完整 now-playing 腳本：通過。
- 使用 `/usr/bin/osascript -` 對實際欄位防護區段注入合成資料：各播放器的 ID、歌名、藝人、專輯含分隔字元時均拒絕，普通資料接受。
- SwiftPM 與完整 AppleScript 編譯在受限沙盒內曾受阻；取得執行授權後重跑成功，並非程式失敗。

### 安全觸發與相容性

```sh
swift test --filter 'TrackQueryNormalizerTests|PlayerPayloadSafetyTests|PlaybackTimeFormatterTests|AppModelRegressionTests.testApplyingSearchedLyricsHonorsCalibrationPreference|MusicNowPlayingParserTests|SpotifyNowPlayingParserTests|NowPlayingServiceTests|PlaybackClockTests'
```

54 項通過，0 失敗。原問題不再重現：設定關閉時套用歌詞不進入校準；超量欄位拒絕，巨大／非有限／負時間成為未知值，顯示端安全回退；兩種長歌名合計約 0.02 秒。對照涵蓋設定開啟及明確手動校準、正常歌名、8／9 欄位、正常時間、秒／毫秒單位及 24 小時邊界。

### 專案檢查

```sh
bash scripts/check-readme-sync.sh
bash scripts/test-release-notes-checker.sh
bash scripts/check-release-notes.sh
swift build -Xswiftc -strict-concurrency=complete -Xswiftc -warn-concurrency -Xswiftc -warnings-as-errors
swift build -c release
swift test --enable-code-coverage -Xswiftc -strict-concurrency=complete -Xswiftc -warn-concurrency -Xswiftc -warnings-as-errors
COVERAGE_JSON=.build/arm64-apple-macosx/debug/codecov/Lyrinotch.json bash scripts/check-coverage.sh 25
```

補入獨立審查案例後，最終完整測試：350 項，349 通過、1 略過、0 失敗。略過的是需明確設定環境變數的 Overlay 效能探針，與此次安全邊界無關。最終 Production 行覆蓋率 39.15%（7752／19800），超過要求的 25%。README、release notes、嚴格並行建置及 Release 建置均通過。

## 獨立審查與相容性限制

完成一次獨立唯讀修補審查，未發現仍可繞過校準設定的路徑或普通歌名尾綴回歸。審查指出：舊版 8 欄位格式未使用跳脫或版本標記，任意第三方 serializer 若把一個分隔字元放入 metadata，可能產生看似有效的 9 欄位資料。單靠解析器無法無歧義還原；內建 Music／Spotify serializer 已在串接前拒絕此資料。

保留 8／9 欄位相容性，並在公開解析介面註明第三方 serializer 的分隔字元前置限制。新增回歸測試確認，即使直接傳入這種歧義資料，移位後的巨大數值仍成為未知值，不會恢復原本的 UI 整數轉換崩潰。第三方未遵守前置限制時仍可能誤讀文字欄位；此次未重新設計舊版通訊格式。

## 驗證限制

未以真實麥克風收音，也未操控實際播放器進行端到端操作；使用校準入口替代回呼、真實解析器／格式化器、AppleScript 編譯及合成欄位資料驗證。這是三項指定問題的修補驗證，並非保證整個專案不存在其他安全問題。
