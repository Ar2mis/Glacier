import Foundation
import AppKit
import GlacierCore

actor Calls {
    var values: [String] = []
    func record(_ value: String) -> Int { values.append(value); return values.count }
    func count() -> Int { values.count }
    func contains(_ value: String) -> Bool { values.contains(value) }
}

actor ConcurrentCalls {
    var active = 0, peak = 0, cancelled = 0
    var starts: [Date] = []
    func begin() { active += 1; peak = max(peak, active); starts.append(Date()) }
    func end(cancelled: Bool = false) { active -= 1; if cancelled { self.cancelled += 1 } }
    func state() -> (Int, Int, Int, [Date]) { (active, peak, cancelled, starts) }
}

@MainActor final class FinalizingSpeechFixture: StreamingTranscriber {
    var finishCalls = 0
    var continuation: AsyncThrowingStream<TranscriptEvent, Error>.Continuation?
    func start(status: @escaping @MainActor (String) -> Void) async throws -> AsyncThrowingStream<TranscriptEvent, Error> {
        let (stream, output) = AsyncThrowingStream<TranscriptEvent, Error>.makeStream()
        continuation = output
        output.yield(.init(id: 0, text: "The first lecture paragraph.", isFinal: true))
        output.yield(.init(id: 1, text: "The second lecture paragraph.", isFinal: true))
        output.yield(.init(id: 2, text: "The last draft", isFinal: false))
        return stream
    }
    func finish() async throws {
        finishCalls += 1
        try await Task.sleep(for: .milliseconds(80))
        continuation?.yield(.init(id: 2, text: "The last finalized sentence.", isFinal: true))
        continuation?.finish()
    }
    func stop() { continuation?.finish() }
}

@MainActor final class WisprObserverFixture: WisprObserving {
    struct Callbacks {
        let status: (String) -> Void
        let snapshot: (WisprSnapshot) -> Void
        let ended: (WisprSnapshot) -> Void
        let failure: (String) -> Void
    }
    var callbacks: [Callbacks] = []
    var stops = 0
    func start(status: @escaping (String) -> Void, snapshotChanged: @escaping (WisprSnapshot) -> Void,
               ended: @escaping (WisprSnapshot) -> Void, failure: @escaping (String) -> Void) {
        callbacks.append(.init(status: status, snapshot: snapshotChanged, ended: ended, failure: failure))
    }
    func stop() { stops += 1 }
}

@main enum SessionVerify {
    @MainActor static func main() async throws {
        let holdKey = "captionHoldSeconds"
        let savedSizing = [holdKey, "opacity", "shadowWidth"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer {
            for (key, value) in savedSizing {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        let savedMode = UserDefaults.standard.object(forKey: "translationMode")
        UserDefaults.standard.removeObject(forKey: "translationMode")
        precondition(CaptionModel(simulation: true).translationMode == "gpt", "Fresh settings must default to GPT")
        UserDefaults.standard.set("gpt", forKey: "translationMode") // This suite injects cloud operations.
        defer { if let savedMode { UserDefaults.standard.set(savedMode, forKey: "translationMode") } else { UserDefaults.standard.removeObject(forKey: "translationMode") } }
        var passed = [String]()
        func check(_ condition: Bool, _ name: String) {
            // Optimized preconditions may omit their message; preserve it in CI logs.
            if !condition { FileHandle.standardError.write(Data("FAIL: \(name)\n".utf8)) }
            precondition(condition, name)
            passed.append(name)
            FileHandle.standardOutput.write(Data("PASS: \(name)\n".utf8))
        }
        func snapshot(_ text: String, active: Bool? = true, id: Int = 1) -> WisprSnapshot {
            .init(meeting: "Simulated Biology Lecture", segments: text.isEmpty ? [] : [.init(id: id, text: text)], recording: active)
        }
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func waitUntil(_ name: String, condition: () async -> Bool) async {
            let deadline = ContinuousClock.now + .seconds(6)
            while !(await condition()) {
                if ContinuousClock.now >= deadline { check(false, "Timed out: \(name)"); return }
                await wait(0.02)
            }
        }
        let model = CaptionModel(simulation: true) { source, _, _, update in
            await update("模拟译文：" + source)
            return "模拟译文：" + source
        }
        model.status = "API test error stays visible"
        // regression: unknown stays invisible, preview stays open, and ongoing caption cannot be closed by repeated nil
        model.receive(snapshot("", active: nil))
        check(!model.running && !model.visible, "unknown (nil) input does not open overlay when stopped")
        model.receive(snapshot("Water diffuses instantly.", active: true))
        check(model.running && model.visible && model.english == "Water diffuses instantly.", "explicit active observation opens overlay and session")
        // multiple nil updates cannot close active overlay or captions
        model.receive(snapshot("Later text, still unknown.", active: nil))
        check(model.running && model.visible && model.english == "Later text, still unknown.", "unknown observation cannot close active session")
        model.receive(snapshot("Even later text with nil state.", active: nil))
        check(model.running && model.visible && model.english == "Even later text with nil state.", "consecutive unknowns have no effect on visibility or state")
        model.receive(snapshot("", active: nil))
        check(model.running && model.visible, "still running after blank unknown")
        // stop with explicit false closes
        model.receive(snapshot("", active: false))
        check(!model.running && !model.visible, "explicit stopped observation hides overlay")
        // preview (demo) is unaffected by repeated nil
        model.demo()
        check(model.visible && !model.running, "demo preview is visible")
        model.receive(snapshot("", active: nil))
        check(model.visible && !model.running, "unknown observation does not hide intentional preview")
        let previewEnglish = model.english
        model.receive(snapshot("Unconfirmed observer text must not replace a preview.", active: nil))
        check(model.visible && !model.running && model.english == previewEnglish,
              "unknown observer text cannot overwrite an intentional preview")
        model.receive(snapshot("", active: false))
        check(model.visible && !model.running, "idle stopped observation preserves preview")
        model.stop()
        check(!model.visible && !model.running, "user Stop closes preview")
        await waitUntil("preview Stop completes") { !model.busy }
        model.receive(snapshot("", active: nil))
        check(!model.visible && !model.running, "unknown after stop remains stopped")
        // status and overlays are unaffected by repeated nil
        model.status = "API test error stays visible"
        model.receive(snapshot("", active: false))
        model.receive(snapshot("", active: nil))
        check(model.status == "API test error stays visible", "idle observations preserve diagnostic status")
        model.demo()
        model.receive(snapshot("", active: false))
        check(model.visible, "idle observation preserves intentional preview")
        model.receive(snapshot("Water moves across the membrane."))
        await waitUntil("first completed translation") {
            model.historyEntries.first?.translatedSource == "Water moves across the membrane."
        }
        check(model.running && model.visible && model.chinese == "模拟译文：Water moves across the membrane.", "real caption model displays translated simulated transcript")
        check(model.historyEntries.first?.translatedSource == "Water moves across the membrane.", "history contains verified source and completed translation")
        model.receive(snapshot("", active: false))
        check(!model.running && !model.visible && !model.wisprRecording, "external Wispr stop immediately hides captions")
        model.receive(snapshot("The next class starts."))
        check(model.historyEntries.count == 1 && model.english == "The next class starts.", "restart resets previous lecture and waiting text")
        await wait(0.5)
        model.receive(snapshot("", active: false))
        let observer = WisprObserverFixture()
        let gapModel = CaptionModel(simulation: true, wisprObserver: observer, operation: { source, _, _, update in
            await update("GAP译文：" + source); return "GAP译文：" + source
        })
        gapModel.inputMode = "wispr"; gapModel.autoArchive = false
        gapModel.watchWispr(); gapModel.watchWispr()
        check(observer.callbacks.count == 1 && !gapModel.running, "watching is idempotent and never starts recording")
        let oldObserver = observer.callbacks[0]
        oldObserver.snapshot(snapshot("Before the transcript gap."))
        check(gapModel.running && gapModel.visible, "observer fixture delivers real recording callbacks")
        // Simulate repeated nil recordings: active session remains open
        oldObserver.snapshot(snapshot("A new transcript arrives, unknown state.", active: nil))
        check(gapModel.running && gapModel.visible && gapModel.english == "A new transcript arrives, unknown state.", "observer repeated unknowns preserve active session")
        oldObserver.failure("测试 transcript-gap failure")
        check(!gapModel.running && !gapModel.visible && !gapModel.wisprRecording && observer.stops == 1,
              "terminal transcript-gap observer failure resets observer state and overlay")
        oldObserver.snapshot(snapshot("Late callback after failure."))
        oldObserver.status("stale observer status")
        check(!gapModel.running && !gapModel.visible && gapModel.connectionStatus == "测试 transcript-gap failure",
              "callbacks after observer failure do not re-open captions or overwrite the error")
        gapModel.watchWispr()
        check(observer.callbacks.count == 2 && !gapModel.running && !gapModel.visible,
              "explicit reconnect observes without starting a new recording")
        observer.callbacks[1].snapshot(snapshot("Observer reconnect transcript segment."))
        check(gapModel.running && gapModel.visible && gapModel.english == "Observer reconnect transcript segment.",
              "explicit reconnect after gap failure restores captions upon new recording")
        oldObserver.failure("stale failure after reconnect")
        oldObserver.snapshot(snapshot("", active: false))
        check(gapModel.running && gapModel.visible && observer.stops == 1,
              "previous observer generation cannot stop a reconnected session")
        observer.callbacks[1].snapshot(snapshot("", active: false))

        let slowCalls = Calls()
        let delayed = CaptionModel(simulation: true) { source, _, _, update in
            _ = await slowCalls.record(source)
            if source.contains("OLD") {
                // Deliberately ignore cancellation to emulate a queued callback
                // from a SDK that completed immediately before stop/restart.
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1) { continuation.resume() }
                }
            }
            await update("译文：" + source)
            if source.contains("OLD") { _ = await slowCalls.record("OLD callback delivered") }
            return "译文：" + source
        }
        delayed.receive(snapshot("OLD lecture."))
        await waitUntil("old request started before cancellation") { await slowCalls.count() > 0 }
        delayed.receive(snapshot("", active: false))
        delayed.receive(snapshot("NEW lecture."))
        await waitUntil("late callback delivered after restart") { await slowCalls.contains("OLD callback delivered") }
        check(delayed.english == "NEW lecture." && !delayed.chinese.contains("OLD"), "late callback from old recording cannot overwrite new session")
        delayed.receive(snapshot("", active: false))
        await wait(0.2)
        check(!delayed.visible, "late completion cannot reopen stopped overlay")

        let quotaCalls = Calls()
        let quota = CaptionModel(simulation: true) { source, _, _, _ in
            _ = await quotaCalls.record(source)
            throw TranslationFailure(kind: .quota, message: "API 额度已耗尽")
        }
        quota.receive(snapshot("First sentence."))
        await waitUntil("quota failure displayed") { quota.chinese.contains("额度") }
        for number in 2...15 { quota.receive(snapshot("Sentence \(number).", id: number)); await wait(0.03) }
        await wait(0.6)
        let quotaCount = await quotaCalls.count()
        check(quotaCount == 1, "exhausted quota suspends requests instead of retry storm")
        check(quota.english == "Sentence 15." && quota.chinese.contains("额度"), "English continues with persistent actionable API error")
        quota.receive(snapshot("", active: false))

        let retryCalls = Calls()
        let recovery = CaptionModel(simulation: true) { source, _, _, update in
            let attempt = await retryCalls.record(source)
            if attempt == 1 { throw TranslationFailure(kind: .rateLimit, message: "服务限流", retryAfter: 2) }
            await update("重试成功")
            return "重试成功"
        }
        recovery.receive(snapshot("Retry this final sentence."))
        await waitUntil("retry completed after backoff") { recovery.chinese == "重试成功" }
        let retryCount = await retryCalls.count()
        check(retryCount == 2 && recovery.chinese == "重试成功", "transient failure retries last sentence even without new speech")
        recovery.receive(snapshot("", active: false))

        let burstCalls = Calls()
        let burst = CaptionModel(simulation: true) { source, _, _, update in
            _ = await burstCalls.record(source)
            try await Task.sleep(for: .milliseconds(70))
            await update("模拟中文：" + source)
            try await Task.sleep(for: .milliseconds(70))
            return "模拟中文：" + source
        }
        let words = "The cell membrane selectively allows water molecules to pass while restricting larger particles and this movement continues until the concentration reaches equilibrium".split(separator: " ")
        var sawPartial = false
        for count in 1...words.count {
            burst.receive(snapshot(words.prefix(count).joined(separator: " ")))
            await wait(0.08)
            if burst.chinese.hasPrefix("模拟中文：") { sawPartial = true }
        }
        let finalSource = words.joined(separator: " ") + "."
        burst.receive(snapshot(finalSource))
        await waitUntil("final revision translated") {
            burst.english == finalSource && burst.historyEntries.first?.translatedSource == finalSource
        }
        check(sawPartial, "continuous ASR revisions produce Chinese before sentence end")
        check(burst.english == words.joined(separator: " ") + ".", "final ASR revision eventually replaces partial pair")
        check(burst.historyEntries.first?.translatedSource == burst.english, "revised history never attaches translation to wrong source")
        burst.receive(snapshot("", active: false))

        for index in 0..<30 {
            model.receive(snapshot("Restart \(index).")); model.receive(snapshot("", active: false))
        }
        await wait(0.6)
        check(!model.visible && !model.running && !model.quickBusy, "thirty rapid start-stop cycles leave no active captions")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("GlacierStopTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let lectures = LectureSessionStore(directory: temporary.appendingPathComponent("lectures"))
        let archive = LectureArchive(pendingDirectory: temporary.appendingPathComponent("pending"), outputDirectory: temporary.appendingPathComponent("exports"), lectures: lectures) { _, input in
            let object = try JSONSerialization.jsonObject(with: Data(input.utf8)) as! [String: Any]
            if let parts = object["parts"] as? [[String: Any]] {
                return try JSONSerialization.data(withJSONObject: ["translations": parts.map { ["id": $0["id"]!, "chinese": "完整中文测试译文。"] }, "notes": ["本节课说明了研究过程。"]])
            }
            return Data(#"{"title":"课堂归档测试","chineseSummary":["全部已保存文字用于课堂复习。"],"englishOutline":[{"title":"Lecture content","points":["Retain the final utterance."]}],"mindMap":[{"title":"课堂内容","points":["完整原文","末句完成"]}]}"#.utf8)
        }
        let fixture = FinalizingSpeechFixture()
        var starts = 0
        let independent = CaptionModel(simulation: true, archive: archive, coreFactory: { _, _, _ in starts += 1; return fixture }, operation: { source, _, _, _ in "译文：" + source })
        independent.inputMode = SpeechProvider.parakeet.rawValue; independent.translationMode = "gpt"
        independent.autoArchive = true; independent.courseName = "Stop regression"
        independent.start()
        await waitUntil("independent capture started") { independent.running && independent.english == "The last draft" }
        independent.stop(); independent.stop(); independent.start()
        check(independent.drainingCore && !independent.visible && starts == 1, "Stop hides captions and prevents restart until final audio is saved")
        await waitUntil("independent lecture exported without Wispr") { !independent.busy && archive.lastURL != nil }
        check(fixture.finishCalls == 1, "Parakeet route finalizes exactly once after repeated Stop")
        let sessions = try FileManager.default.contentsOfDirectory(at: temporary.appendingPathComponent("lectures"), includingPropertiesForKeys: nil)
        let id = UUID(uuidString: sessions.first!.lastPathComponent)!
        let savedEnglish = try await lectures.english(id)
        check(savedEnglish == "The first lecture paragraph.\n\nThe second lecture paragraph.\n\nThe last finalized sentence.", "Word archive receives all paragraphs and the finalized tail, never the stale partial")
        let stored = try await lectures.session(id)
        check(stored.exportedURL == archive.lastURL && stored.warning == nil, "successful independent export is durably marked for idempotent recovery")
        let noKey = CaptionModel(simulation: true, localTranslation: { "本机：" + $0 }, credential: {
            throw TranslationFailure(kind: .credentials, message: "No API key")
        })
        noKey.translationMode = "gpt"
        noKey.receive(snapshot("No key still has bilingual subtitles."))
        await waitUntil("missing key uses Apple adapter") { noKey.historyEntries.first?.translatedSource == "No key still has bilingual subtitles." }
        check(noKey.chinese == "本机：No key still has bilingual subtitles.", "missing key automatically uses local translation without manual preparation")
        noKey.receive(snapshot("", active: false))

        let offlineCalls = Calls()
        let offline = CaptionModel(simulation: true, localTranslation: { "离线：" + $0 }, operation: { source, _, _, _ in
            _ = await offlineCalls.record(source)
            throw URLError(.notConnectedToInternet)
        })
        offline.translationMode = "gpt"
        offline.receive(snapshot("Network loss keeps the same sentence."))
        await waitUntil("offline fallback completes") { offline.historyEntries.first?.translatedSource == "Network loss keeps the same sentence." }
        let requests = await offlineCalls.count()
        check(requests == 1 && offline.chinese == "离线：Network loss keeps the same sentence.", "first network failure immediately retries the same caption locally")
        offline.receive(snapshot("", active: false))

        let unavailable = CaptionModel(simulation: true, credential: {
            throw TranslationFailure(kind: .credentials, message: "No API key")
        })
        unavailable.translationMode = "gpt"; unavailable.fallbackStatus = "Apple language pack missing: download in Settings"
        unavailable.receive(snapshot("English remains visible."))
        await waitUntil("missing language pack is visible") { unavailable.chinese.contains("download in Settings") }
        check(unavailable.running && unavailable.english == "English remains visible.", "missing offline assets show an actionable caption instead of silently losing translation")
        unavailable.receive(snapshot("", active: false))

        // Exercise the production clamp and keep each saved value until the model reads it.
        let clampHold = CaptionSizing.readingDuration.clamped
        check(clampHold(nil) == 5, "clamp nil captionHoldSeconds to default")
        check(clampHold(.nan) == 5, "clamp nan captionHoldSeconds to default")
        check(clampHold(0) == 2, "clamp below lower bound to 2")
        check(clampHold(17) == 12, "clamp above upper bound to 12")
        check(clampHold(2) == 2 && clampHold(12) == 12 && clampHold(9) == 9, "valid values retained")
        func persistedHold(_ value: Double?) -> Double {
            if let value { UserDefaults.standard.set(value, forKey: holdKey) }
            else { UserDefaults.standard.removeObject(forKey: holdKey) }
            return CaptionModel(simulation: true).captionHoldSeconds
        }
        check(persistedHold(-999) == 2, "stored negative clamps to 2")
        check(persistedHold(99) == 12, "stored >12 clamps to 12")
        check(persistedHold(7) == 7, "valid stored holds are used")
        check(persistedHold(nil) == 5, "missing stored hold uses the default")
        // Now test mutating field clamps
        let paced = CaptionModel(simulation: true) { source, _, _, _ in "稳定译文：" + source }
        paced.captionHoldSeconds = 0
        check(abs(paced.captionHoldSeconds - 2) < 0.001, "setting below lower bound clamps to 2")
        paced.captionHoldSeconds = Double.nan
        check(abs(paced.captionHoldSeconds - 5) < 0.001, "setting nan clamps to 5")
        paced.captionHoldSeconds = 13
        check(abs(paced.captionHoldSeconds - 12) < 0.001, "setting above upper bound clamps to 12")
        paced.captionHoldSeconds = 3
        check(abs(paced.captionHoldSeconds - 3) < 0.001, "setting in-range holds")
        check(CaptionModel(simulation: true).captionHoldSeconds == 3, "updated reading duration survives a fresh model")
        paced.captionHoldSeconds = 2; paced.readingPriority = true
        paced.receive(snapshot("Please keep this pair readable.", id: 1))
        await waitUntil("first paced pair") { paced.chinese == "稳定译文：Please keep this pair readable." }
        paced.receive(snapshot("The next sentence is already recognized.", id: 2))
        await waitUntil("second pair stored independently") { paced.historyEntries.last?.translatedSource == "The next sentence is already recognized." }
        check(paced.english == "Please keep this pair readable.", "new ASR and fast translations cannot erase a readable bilingual pair")
        await waitUntil("reading deadline advances to ready pair") { paced.english == "The next sentence is already recognized." }
        paced.receive(snapshot("Untranslated words keep arriving", id: 3))
        check(paced.chinese == "稳定译文：The next sentence is already recognized.", "pending English does not replace completed Chinese with a placeholder")
        paced.receive(snapshot("", active: false))
        await wait(0.2)
        check(!paced.visible, "Stop cancels pending presentation updates immediately")

        let live = CaptionModel(simulation: true) { source, _, _, update in
            await update("实时中文：" + source)
            try await Task.sleep(for: .milliseconds(200))
            return "实时中文：" + source
        }
        live.readingPriority = false; live.captionHoldSeconds = 12
        live.receive(snapshot("First live pair.", id: 1))
        await waitUntil("first live pair stored") { live.historyEntries.first?.translatedSource == "First live pair." }
        live.receive(snapshot("The speaker continues immediately.", id: 2))
        check(live.english == "The speaker continues immediately." && live.translationCatchingUp, "live English advances immediately while previous Chinese is explicitly marked as catching up")
        await waitUntil("live partial bypasses twelve second dwell") { live.chinese == "实时中文：The speaker continues immediately." }
        check(live.historyEntries.last?.translatedSource.isEmpty == true, "live Chinese appears during streaming before the response completes")
        live.receive(snapshot("", active: false))

        let latestCalls = Calls()
        let latest = CaptionModel(simulation: true) { source, _, _, _ in
            let number = await latestCalls.record(source)
            try await Task.sleep(for: .milliseconds(number == 1 ? 2400 : 50))
            if number == 1 { _ = await latestCalls.record("first finished") }
            return "译文：" + source
        }
        latest.readingPriority = false
        latest.receive(snapshot("First request in flight.", id: 1))
        await waitUntil("first live request held") { await latestCalls.count() == 1 }
        for id in 2...4 { latest.receive(snapshot("New sentence \(id).", id: id)) }
        await waitUntil("newest sentence translated after busy request") { latest.historyEntries.last?.translatedSource == "New sentence 4." }
        let latestCount = await latestCalls.count()
        check(latestCount == 2 && latest.historyEntries.count == 4 && latest.english == "New sentence 4.", "live translation catches up in one request while preserving skipped English history")
        check(!(await latestCalls.contains("first finished")), "new Chinese arrives while the older slow request is still in flight")
        await waitUntil("older overlapping request finishes") { await latestCalls.contains("first finished") }
        check(latest.chinese == "译文：New sentence 4." && latest.historyEntries.first?.translatedSource == "First request in flight.", "late older Chinese is saved in history without rewinding the screen")
        latest.receive(snapshot("", active: false))

        let concurrency = ConcurrentCalls()
        let bounded = CaptionModel(simulation: true) { source, _, _, update in
            await concurrency.begin()
            do { try await Task.sleep(for: .seconds(4)) }
            catch { await concurrency.end(cancelled: true); await update("过期回调"); throw error }
            await concurrency.end(); return source
        }
        bounded.readingPriority = false
        for id in 1...6 {
            bounded.receive(snapshot("Bounded cloud request \(id).", id: id))
            await wait(0.3)
        }
        let beforeStop = await concurrency.state()
        check(beforeStop.0 == 2 && beforeStop.1 == 2 && beforeStop.3.count == 2, "live cloud translation never exceeds two in-flight requests")
        check(beforeStop.3[1].timeIntervalSince(beforeStop.3[0]) >= 0.75, "overlap is rate-limited instead of launching on every ASR edit")
        bounded.receive(snapshot("", active: false))
        await waitUntil("both cloud requests canceled by Stop") { await concurrency.state().2 == 2 }
        check(!bounded.visible && bounded.chinese != "过期回调", "Stop cancels both requests and rejects their late callbacks")

        let fallbackCalls = Calls(), fallbackOverlap = ConcurrentCalls()
        let overlappedFallback = CaptionModel(simulation: true, localTranslation: { "本机：" + $0 }, operation: { source, _, _, _ in
            let number = await fallbackCalls.record(source)
            await fallbackOverlap.begin()
            do { try await Task.sleep(for: .milliseconds(number == 1 ? 1300 : 4000)) }
            catch { await fallbackOverlap.end(cancelled: true); throw error }
            await fallbackOverlap.end(); throw URLError(.notConnectedToInternet)
        })
        overlappedFallback.readingPriority = false; overlappedFallback.translationMode = "gpt"
        overlappedFallback.receive(snapshot("Older cloud request fails.", id: 1))
        await waitUntil("first cloud request started") { await fallbackCalls.count() == 1 }
        overlappedFallback.receive(snapshot("Newest source must survive fallback.", id: 2))
        await waitUntil("fallback translates the canceled newest source") {
            overlappedFallback.chinese == "本机：Newest source must survive fallback."
        }
        check(await fallbackOverlap.state().2 == 1, "network fallback cancels a hung sibling and requeues its source for Apple")
        overlappedFallback.receive(snapshot("", active: false))

        let startingFixture = StartingSpeechFixture()
        let starting = CaptionModel(simulation: true, archive: archive, coreFactory: { _, _, _ in startingFixture }, operation: { source, _, _, _ in source })
        starting.inputMode = "whisperkit"; starting.autoArchive = false
        var startedNotices = 0
        starting.recordingStarted = { startedNotices += 1 }
        let ice = IceButtonView(frame: .init(x: 0, y: 0, width: 56, height: 56)); ice.model = starting
        check(ice.acceptsFirstMouse(for: nil), "inactive ice accepts the first click")
        _ = ice.accessibilityPerformPress()
        check(starting.preparingCapture && starting.quickActionTitle == "取消准备" && startedNotices == 0, "ice acknowledges preparation without falsely announcing recording")
        starting.quickToggle(showSettingsOnFailure: false)
        await waitUntil("preparation canceled") { !starting.busy }
        await wait(0.3)
        check(!starting.running && startedNotices == 0, "canceling preparation cannot start microphone later")
        _ = ice.accessibilityPerformPress()
        await waitUntil("ice automatically starts after preparation") { starting.running }
        check(!starting.preparingCapture && startedNotices == 1, "one ice click starts capture automatically and announces success once")
        startingFixture.output?.yield(.init(id: 0, text: "New words appear without waiting for translation", isFinal: false))
        await waitUntil("first unconfirmed ASR draft visible") { starting.english == "New words appear without waiting for translation" }
        check(starting.historyEntries.isEmpty, "raw English appears before the stability gate permits any translation request")
        startingFixture.output?.yield(.init(id: 0, text: "New words appear without waiting for translation.", isFinal: true))
        starting.quickToggle(showSettingsOnFailure: false)
        await waitUntil("ice stop drains") { !starting.busy }
        check(!starting.visible && startingFixture.finishCalls == 1, "ice Stop hides subtitles and finalizes capture")
        startingFixture.fail = true
        var startupError = ""
        starting.captureNotice = { startupError = $0 }
        starting.quickToggle(showSettingsOnFailure: false)
        await waitUntil("startup failure visible at ice") { !startupError.isEmpty }
        check(startupError.contains("无法开始") && !starting.running && !starting.preparingCapture, "startup failures are surfaced without opening Settings or falsely recording")

        // Exercise the production menu factory and real AppKit action dispatch.
        final class ShortcutAppDelegate: NSObject {
            var didShowSettings = false
            var didShowHistory = false
            @objc func showSettings() { didShowSettings = true }
            @objc func showHistory() { didShowHistory = true }
            @objc func unusedAction() {}
        }
        _ = NSApplication.shared
        let delegate = ShortcutAppDelegate()
        let menu = GlacierMenu.make(target: delegate, settings: #selector(ShortcutAppDelegate.showSettings),
            listening: #selector(ShortcutAppDelegate.unusedAction), visibility: #selector(ShortcutAppDelegate.unusedAction),
            history: #selector(ShortcutAppDelegate.showHistory), quit: #selector(ShortcutAppDelegate.unusedAction))
        let settingsItem = menu.items[0], historyItem = menu.items[3]
        check(settingsItem.keyEquivalent == "," && settingsItem.keyEquivalentModifierMask == [.command],
              "production Settings shortcut is Cmd+comma")
        check(historyItem.keyEquivalent == "h" && historyItem.keyEquivalentModifierMask == [.command, .shift],
              "production History shortcut is Cmd+Shift+H")
        menu.performActionForItem(at: 0)
        menu.performActionForItem(at: 3)
        check(delegate.didShowSettings, "Cmd+, menu item invokes showSettings selector")
        check(delegate.didShowHistory, "Cmd+Shift+H menu item invokes showHistory selector")

        let localSlowCalls = Calls()
        let slowCloud = CaptionModel(simulation: true, localTranslation: { source in
            _ = await localSlowCalls.record(source); return "Unexpected Apple result"
        }, operation: { source, _, _, update in
            try await Task.sleep(for: .seconds(3.3))
            await update("GPT 首字")
            return "GPT: " + source
        })
        slowCloud.translationMode = "gpt"
        slowCloud.receive(snapshot("A slow GPT response must remain GPT."))
        await wait(2.8)
        check(await localSlowCalls.count() == 0 && !slowCloud.activeTranslationEngine.contains("Apple"), "2.5 seconds without Chinese never changes the selected cloud engine")
        await waitUntil("slow GPT completes") { slowCloud.chinese == "GPT: A slow GPT response must remain GPT." }
        check(await localSlowCalls.count() == 0, "slow successful GPT response is displayed without local fallback")
        slowCloud.receive(snapshot("", active: false))

        check(CaptionSizing.fontSize.clamped(.nan) == 24 && CaptionSizing.bottom.clamped(.infinity) == 36 &&
              CaptionSizing.width.clamped(-Double.infinity) == 0.82,
              "non-finite caption preferences restore the defaults")
        check(CaptionSizing.fontSize.clamped(1000) == 38 && CaptionSizing.bottom.clamped(-20) == 8 &&
              CaptionSizing.width.clamped(10) == 0.96, "persisted preferences are clamped to the slider limits")
        check(CaptionSizing.fontSize.clamped(nil) == 24 && CaptionSizing.width.clamped(0.71) == 0.71,
              "missing preferences use defaults and valid choices are preserved")
        // Shadow width and opacity regression
        let shadowDefault = 1.5
        let clampShadow = CaptionSizing.shadowWidth.clamped
        check(clampShadow(nil) == shadowDefault, "nil shadowWidth restores default")
        check(clampShadow(-999) == shadowDefault, "negative shadowWidth clamps to default")
        check(clampShadow(Double.nan) == shadowDefault, "nan shadowWidth clamps to default")
        check(clampShadow(0) == 0, "exact zero shadowWidth disables shadow")
        check(clampShadow(8) == 8 && clampShadow(3) == 3, "in-range shadowWidth is preserved")
        check(clampShadow(9.4) == shadowDefault, "above-range shadowWidth clamps to default")

        let clampOpacity = CaptionSizing.opacity.clamped
        check(clampOpacity(nil) == 0.82, "opacity nil input: default")
        check(clampOpacity(.nan) == 0.82, "opacity nan input: default")
        check(clampOpacity(.infinity) == 0.82, "opacity infinity: default")
        check(clampOpacity(0.14) == 0.15 && clampOpacity(0.16) == 0.16, "opacity lower clamp")
        check(clampOpacity(0.97) == 0.95, "opacity upper clamp")
        check(clampOpacity(0.82) == 0.82 && clampOpacity(0.92) == 0.92, "opacity normal range preserved")
        UserDefaults.standard.removeObject(forKey: "opacity")
        let sizing = CaptionModel(simulation: true)
        check(sizing.opacity == 0.82, "missing opacity preserves the initial default")
        sizing.opacity = 2
        sizing.shadowWidth = .nan
        check(sizing.opacity == 0.95 && sizing.shadowWidth == shadowDefault, "opacity and shadow sanitize values on assignment")
        sizing.shadowWidth = 0
        let reloadedSizing = CaptionModel(simulation: true)
        check(reloadedSizing.opacity == 0.95 && reloadedSizing.shadowWidth == 0,
              "clamped opacity and disabled shadow survive a fresh model")

        let secondaryScreen = CGRect(x: -640, y: 100, width: 320, height: 240)
        let insetFrame = CaptionPanelLayout.frame(in: secondaryScreen, fraction: 99, bottom: 999, desiredHeight: 180)
        check(secondaryScreen.contains(insetFrame) && insetFrame.midX == secondaryScreen.midX &&
              insetFrame.maxY == secondaryScreen.maxY && insetFrame.width == 296,
              "large saved offsets keep the panel inside a small secondary screen")
        let primaryScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let ordinaryFrame = CaptionPanelLayout.frame(in: primaryScreen, fraction: 0.75, bottom: 36, desiredHeight: 140)
        check(ordinaryFrame == CGRect(x: 180, y: 36, width: 1080, height: 140),
              "regular caption sizing and position retain the chosen width and offset")

        let report: [String: Any] = ["tested_at": ISO8601DateFormatter().string(from: Date()), "microphone_used": false,
            "real_wispr_recording_started": false, "translator": "deterministic simulated service", "checks": passed, "count": passed.count]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: ".build/session-report.json"))
        print("Session simulations passed: \(passed.count); no microphone, Wispr control, Keychain or real API calls.")
    }
}

@MainActor final class StartingSpeechFixture: StreamingTranscriber {
    var fail = false, finishCalls = 0
    var output: AsyncThrowingStream<TranscriptEvent, Error>.Continuation?
    func start(status: @escaping @MainActor (String) -> Void) async throws -> AsyncThrowingStream<TranscriptEvent, Error> {
        status("Preparing fixture")
        try await Task.sleep(for: .milliseconds(250))
        if fail { throw GlacierCoreError.message("Microphone unavailable in fixture") }
        let (stream, output) = AsyncThrowingStream<TranscriptEvent, Error>.makeStream()
        self.output = output
        return stream
    }
    func finish() async throws { finishCalls += 1; output?.finish() }
    func stop() { output?.finish() }
}
