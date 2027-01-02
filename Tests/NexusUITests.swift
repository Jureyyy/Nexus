import XCTest

final class NexusUITests: XCTestCase {
    @MainActor
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launch(_ mode: String = "search") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-mode",mode]
        app.launch()
        return app
    }

    @MainActor
    private func tap(_ app: XCUIApplication,_ id: String) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8),id)
        button.tap()
    }

    // One physical tap on clear glass, away from the symbol. Do not retry.
    @MainActor
    private func tapGlass(_ app: XCUIApplication, _ id: String) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), id)
        XCTAssertTrue(button.isEnabled, id)
        let point = button.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.5))
        point.tap()
    }

    @MainActor
    private func checkDetailBar(_ app: XCUIApplication, recording: Bool) {
        tapGlass(app, "closeDetail")
        XCTAssertTrue(app.buttons["closeDetail"].waitForNonExistence(timeout: 5))
        tap(app, recording ? "recordingCard" : "questionCard")
        tapGlass(app, "deleteDetail")
        let confirm = app.buttons["移入回收"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        screenshot(recording ? "record-detail-confirm" : "review-detail-confirm")
        // Leave the destructive confirmation untouched. The compact popover
        // doesn't always expose a Cancel button. Test sharing on a fresh sheet.
        app.terminate()
        app.launch()
        tap(app, recording ? "recordingCard" : "questionCard")
        let source = app.buttons[recording ? "shareRecording" : "shareReview"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        let sourceBottom = source.frame.maxY
        if recording { XCTAssertFalse(app.buttons["本机追问"].exists) }
        tapGlass(app, recording ? "shareRecording" : "shareReview")
        if !recording {
            let choice = app.buttons["makeCard"].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(choice.frame.minY, sourceBottom)
            XCTAssertLessThan(choice.frame.minY, sourceBottom + 120)
            tap(app, "makeCard")
            XCTAssertTrue(app.buttons["存到相册"].waitForExistence(timeout: 8))
            screenshot("card-image")
            tap(app, "PDF")
            XCTAssertTrue(app.buttons["存到相册"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.buttons["存到文件"].waitForExistence(timeout: 8))
            screenshot("card-pdf")
            tap(app, "closePreview")
            tapGlass(app, "shareReview")
            tap(app, "plainShare")
        }
        let sheetAction = app.descendants(matching: .any).matching(
            NSPredicate(format: "label IN %@", ["Copy", "复制", "Save to Files", "存储到文件", "More", "更多"])
        ).firstMatch
        let opened = sheetAction.waitForExistence(timeout: 8) || app.otherElements["ActivityListView"].exists
        screenshot(recording ? "recording-share" : "review-share")
        XCTAssertTrue(opened, app.debugDescription)
    }

    @MainActor
    private func answer(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "value == %@ OR label == %@", text, text)).firstMatch
    }

    @MainActor
    func testContinuousChat() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NEXUS_API_FIXTURE"] = "1"
        app.launchEnvironment["NEXUS_CHAT_FIXTURE"] = "1"
        app.launchArguments = ["-mode","search","-draft","First turn","-webMode","active"]
        app.launch()
        XCTAssertFalse(app.descendants(matching: .any)["webMode"].firstMatch.exists)
        tap(app, "发送")
        XCTAssertTrue(answer(app, "Orchid 806").waitForExistence(timeout: 6))
        let share = app.buttons["shareAnswer"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 6))
        let origin = share.frame
        share.tap()
        let prompt = app.buttons["makeCard"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertLessThan(abs(prompt.frame.midY - origin.midY), 135)
        screenshot("anchored-answer-share")
        app.terminate()
        app.launchArguments = ["-mode","search","-draft","Follow up"]
        app.launch()
        XCTAssertTrue(answer(app, "Orchid 806").waitForExistence(timeout: 6))
        tap(app, "发送")
        XCTAssertTrue(answer(app, "Context restored").waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["First turn"].exists)
        screenshot("continuous-chat")
        let reply = answer(app, "Orchid 806")
        reply.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).press(forDuration: 1.1)
        Thread.sleep(forTimeInterval: 0.7)
        screenshot("answer-selection")
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["Copy", "复制"])).firstMatch
        if copy.exists && copy.isHittable { copy.tap() }
        app.terminate()
        app.launchArguments = ["-mode","search"]
        app.launch()
        tap(app, "newChat")
        XCTAssertTrue(app.staticTexts["First turn"].waitForNonExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["newChat"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["First turn"].exists)
        screenshot("new-session")
        app.terminate()
        app.launchArguments = ["-mode","review"]
        app.launch()
        let cards = app.buttons.matching(identifier: "questionCard")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 2)
        cards.firstMatch.press(forDuration: 1)
        XCTAssertTrue(app.buttons["删除"].firstMatch.waitForExistence(timeout: 5))
        screenshot("review-actions")
        tap(app,"删除")
        tap(app,"移入回收")
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(cards.count, 1)
        app.terminate()
        app.launchArguments = ["-mode","recycle"]
        app.launch()
        tap(app,"restoreItem")
        tap(app,"tab-review")
        XCTAssertTrue(cards.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 2)
        tap(app, "questionCard")
        tap(app, "continueChat")
        XCTAssertTrue(app.staticTexts["First turn"].waitForExistence(timeout: 8))
        XCTAssertTrue(answer(app, "Context restored").waitForExistence(timeout: 6))
        screenshot("resumed-session")
    }

    @MainActor
    func testEmptyAndNavigation() {
        let app = launch()
        tap(app,"modelButton")
        XCTAssertTrue(app.buttons["addModel"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["addModel"].isEnabled)
        tap(app,"select-Nexus mini")
        XCTAssertEqual(app.buttons["modelButton"].label, "模型 Nexus mini")
        tap(app,"切换模式")
        XCTAssertTrue(app.buttons["showAI"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["切换模式"].exists)
        tap(app,"showAI")
        let left = app.descendants(matching: .any)["tab-review"].firstMatch
        let right = app.descendants(matching: .any)["tab-record"].firstMatch
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["存款利息"].exists)
        left.press(forDuration: 0.2, thenDragTo: right)
        XCTAssertTrue(app.buttons["recordToggle"].waitForExistence(timeout: 5),app.debugDescription)
        right.press(forDuration: 0.2, thenDragTo: left)
        XCTAssertTrue(app.staticTexts["回顾"].waitForExistence(timeout: 5))
        let center = left.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.12, thenDragTo: center.withOffset(CGVector(dx: 130, dy: -28)))
        XCTAssertTrue(app.staticTexts["回收"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["recordToggle"].waitForExistence(timeout: 5))
        left.tap()
        right.tap()
        XCTAssertTrue(app.buttons["recordToggle"].waitForExistence(timeout: 5))
        left.tap()
        XCTAssertTrue(app.staticTexts["回顾"].waitForExistence(timeout: 5))
        tap(app,"切换模式")
        tap(app,"showSearch")
        XCTAssertTrue(app.buttons["modelButton"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testGeminiResponseAndHistory() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NEXUS_API_FIXTURE"] = "1"
        app.launchEnvironment["NEXUS_TEST_DOTS"] = "1"
        app.launchArguments = ["-mode","search","-draft","Gemini test"]
        app.launch()
        tap(app,"modelButton")
        screenshot("gemini-menu")
        let model = app.buttons["modelButton"]
        XCTAssertTrue(app.buttons["select-Gemini Helium"].waitForExistence(timeout: 4))
        XCTAssertEqual(model.frame.midX, app.buttons["select-Gemini Helium"].frame.midX, accuracy: 10)
        tap(app,"select-Gemini Helium")
        tap(app,"发送")
        let dots = app.descendants(matching: .any)["answerDots"].firstMatch
        XCTAssertTrue(dots.waitForExistence(timeout: 4))
        let center = dots.frame.midY
        screenshot("dots-first")
        Thread.sleep(forTimeInterval: 0.45)
        screenshot("dots-next")
        XCTAssertEqual(dots.frame.midY, center, accuracy: 0.5)
        XCTAssertTrue(answer(app, "Gemini fixture reply").waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["停止"].exists)
        XCTAssertFalse(answer(app, "let count = 42").exists)
        screenshot("streaming-answer")
        XCTAssertTrue(answer(app, "let count = 42").waitForExistence(timeout: 6))
        let multiline = answer(app, "接近正方形，展开后可以并排显示两个应用窗口，方便同时浏览和记录。")
        let next = answer(app, "状态栏样式")
        XCTAssertTrue(multiline.waitForExistence(timeout: 4))
        XCTAssertTrue(next.exists)
        XCTAssertGreaterThan(multiline.frame.height, next.frame.height)
        XCTAssertGreaterThan(next.frame.minY, multiline.frame.maxY)
        screenshot("markdown-answer")
        tap(app, "profile")
        XCTAssertTrue(app.staticTexts["34"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["87"].exists)
        XCTAssertTrue(app.staticTexts["1"].exists)
        screenshot("profile-usage")
        let close = app.buttons["closeProfile"]
        let y = close.frame.midY
        app.staticTexts["87"].swipeUp()
        XCTAssertEqual(close.frame.midY, y, accuracy: 2)
        screenshot("profile-scroll")
        tapGlass(app, "closeProfile")
        app.terminate()
        app.launchArguments = ["-mode","review"]
        app.launch()
        tap(app,"questionCard")
        XCTAssertTrue(answer(app, "Gemini fixture reply").waitForExistence(timeout: 5))
        screenshot("markdown-review")
        checkDetailBar(app, recording: false)
    }

    @MainActor
    func testHistory() {
        let app = launch()
        let draft = app.descendants(matching: .any)["draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        for process in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let onboarding = process.buttons["Continue"].firstMatch
            if onboarding.waitForExistence(timeout: 2) { onboarding.tap() }
        }
        draft.typeText("Nexus history")
        tap(app,"发送")
        XCTAssertTrue(app.staticTexts["Nexus history"].waitForExistence(timeout: 5))
        app.terminate()
        let review = launch("review")
        tap(review,"questionCard")
        XCTAssertTrue(review.staticTexts["Nexus history"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPhotoPreview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NEXUS_PHOTO_FIXTURE"] = "1"
        app.launchEnvironment["NEXUS_API_FIXTURE"] = "1"
        app.launchArguments = ["-mode","search","-draft","Photo preview test"]
        app.launch()
        tap(app,"预览待发送照片")
        tap(app,"关闭预览")
        tap(app,"发送")
        tap(app,"放大查看照片")
        let photo = app.images["照片预览"]
        XCTAssertTrue(photo.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["移入回收"].exists)
        screenshot("photo-preview")
        photo.doubleTap()
        let zoomed = NSPredicate(format: "value == %@", "300%")
        let enlarged = XCTNSPredicateExpectation(predicate: zoomed, object: photo)
        XCTAssertEqual(XCTWaiter.wait(for: [enlarged], timeout: 5), .completed)
        screenshot("photo-zoom")
        tap(app,"关闭预览")
        XCTAssertTrue(app.buttons["放大查看照片"].waitForExistence(timeout: 4))
        XCTAssertTrue(answer(app, "let count = 42").waitForExistence(timeout: 6))
        tap(app,"切换模式")
        tap(app,"showAI")
        tap(app,"questionCard")
        let body = app.scrollViews["reviewBody"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        print("Review scroll bottom=\(body.frame.maxY) screen=\(app.frame.maxY)")
        let title = body.staticTexts["Photo preview test"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let cover = app.descendants(matching: .any)["reviewCover"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 4))
        screenshot("cover-start")
        // Accessibility reports the full aspect-fill image, including cropped pixels.
        // The visible square shares its center and spans the scroll viewport width.
        let top = body.frame.minY
        let side = body.frame.width
        let titleY = title.frame.minY
        let visibleTop = cover.frame.midY - side / 2
        body.swipeUp()
        screenshot("cover-bottom")
        let moved = !title.exists || title.frame.minY < titleY - 20
        body.swipeDown()
        screenshot("cover-return")
        XCTAssertEqual(visibleTop, top, accuracy: 2)
        XCTAssertTrue(moved)
        XCTAssertEqual(cover.frame.midY - side / 2, top, accuracy: 2)
        XCTAssertEqual(title.frame.minY, titleY, accuracy: 2)
    }

    @MainActor
    func testPhotoPicker() {
        let app = launch()
        tap(app,"addPhoto")
        let picker = app.buttons.matching(NSPredicate(format: "label IN %@",["Cancel","Close","取消","关闭"])).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8) || app.collectionViews.firstMatch.exists, app.debugDescription)
    }

    @MainActor
    func testRecording() {
        let app = launch("record")
        func seconds(_ name: String) -> Int {
            let field = app.staticTexts[name]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            let values = field.label.split(separator: ":").compactMap { Int($0) }
            XCTAssertEqual(values.count, 2)
            return values.reduce(0) { $0 * 60 + $1 }
        }
        tap(app,"recordToggle")
        let save = app.buttons["saveRecording"]
        XCTAssertTrue(save.waitForExistence(timeout: 8),app.debugDescription)
        tap(app,"recordToggle")
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 4))
        let first = seconds("elapsed")
        XCTAssertGreaterThan(first,0)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 6))
        XCTAssertEqual(seconds("elapsed"),first)
        tap(app,"tab-review")
        XCTAssertTrue(app.staticTexts["回顾"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["已暂停"].exists)
        XCTAssertTrue(save.exists)
        screenshot("paused-review")
        tap(app,"tab-record")
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["recordingCard"].exists)
        screenshot("paused-record")
        tap(app,"tab-review")
        tap(app,"sessionToggle")
        XCTAssertTrue(app.staticTexts["正在录音"].waitForExistence(timeout: 4))
        tap(app,"tab-record")
        XCTAssertTrue(app.staticTexts["正在录音"].waitForExistence(timeout: 4))
        tap(app,"recordToggle")
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 4))
        let combined = seconds("elapsed")
        XCTAssertGreaterThan(combined,first)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["已暂停"].waitForExistence(timeout: 6))
        XCTAssertEqual(seconds("elapsed"),combined)
        screenshot("restored-record")
        save.tap()
        tap(app,"cardPlayback")
        XCTAssertEqual(app.buttons["cardPlayback"].label, "暂停播放")
        screenshot("card-playing")
        tap(app,"cardPlayback")
        XCTAssertEqual(app.buttons["cardPlayback"].label, "播放录音")
        screenshot("card-paused")
        tap(app,"recordingCard")
        XCTAssertTrue(app.staticTexts["转录文字"].waitForExistence(timeout: 5))
        let finalSeconds = seconds("savedDuration")
        print("Recording recovery: first=\(first), resumed=\(combined), saved=\(finalSeconds)")
        XCTAssertGreaterThan(finalSeconds,first)
        XCTAssertLessThanOrEqual(abs(finalSeconds - combined),1)
        let wave = app.descendants(matching: .any)["audioWaveform"].firstMatch
        XCTAssertTrue(wave.waitForExistence(timeout: 6))
        let scroll = app.scrollViews["recordingBody"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        print("Recording scroll bottom=\(scroll.frame.maxY) screen=\(app.frame.maxY)")
        screenshot("wave-detail")
        let left = wave.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
        let middle = wave.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        left.press(forDuration: 0.12, thenDragTo: middle)
        XCTAssertNotEqual(wave.value as? String, "00:00")
        left.tap()
        tap(app,"detailPlayback")
        XCTAssertEqual(app.buttons["detailPlayback"].label, "暂停播放")
        screenshot("wave-play")
        tap(app,"detailPlayback")
        XCTAssertEqual(app.buttons["detailPlayback"].label, "播放录音")
        wave.pinch(withScale: 2.4, velocity: 2)
        middle.press(forDuration: 0.18, thenDragTo: left)
        screenshot("wave-zoom")
        tap(app,"renameClip")
        let field = app.textFields["clipName"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(" Test")
        let savedName = field.value as? String
        XCTAssertTrue(savedName?.contains("Test") == true)
        tap(app,"saveName")
        XCTAssertTrue(app.staticTexts[savedName ?? ""].waitForExistence(timeout: 5))
        app.terminate()
        let reopened = launch("record")
        tap(reopened,"recordingCard")
        XCTAssertTrue(reopened.staticTexts[savedName ?? ""].waitForExistence(timeout: 5))
        XCTAssertTrue(reopened.buttons["summaryMenu"].waitForExistence(timeout: 5))
        tapGlass(reopened, "reprocess")
        XCTAssertTrue(reopened.staticTexts["processingFeedback"].waitForExistence(timeout: 4))
        screenshot("reprocess-feedback")
        checkDetailBar(reopened, recording: true)
        reopened.terminate()

        let list = launch("record")
        let card = list.buttons["recordingCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.press(forDuration: 1)
        XCTAssertTrue(list.buttons["删除"].firstMatch.waitForExistence(timeout: 5))
        screenshot("recording-actions")
        tap(list,"删除")
        XCTAssertTrue(list.buttons["移入回收"].firstMatch.waitForExistence(timeout: 5))
        screenshot("recording-confirm")
        tap(list,"移入回收")
        XCTAssertTrue(list.staticTexts["留下想法"].waitForExistence(timeout: 5))
        list.terminate()
        list.launch()
        XCTAssertTrue(list.staticTexts["留下想法"].waitForExistence(timeout: 5))
        XCTAssertFalse(card.exists)
        tap(list, "tab-recycle")
        XCTAssertTrue(list.staticTexts[savedName ?? ""].waitForExistence(timeout: 5))
        tap(list, "restoreItem")
        tap(list, "tab-record")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tap(list, "recordingCard")
        let duration = list.staticTexts["savedDuration"]
        XCTAssertTrue(duration.waitForExistence(timeout: 5))
        XCTAssertEqual(duration.label.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }, finalSeconds)
    }

    @MainActor
    func testLocalProfileAndWelcome() {
        let app = launch()
        tap(app, "newChat")
        XCTAssertTrue(app.staticTexts["welcomePrompt"].waitForExistence(timeout: 5))
        tap(app, "profile")
        tap(app, "editProfile")
        let field = app.textFields["profileName"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Nova\n")
        tap(app, "saveProfile")
        tapGlass(app, "closeProfile")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Nova"].waitForExistence(timeout: 5))
        tap(app, "profile")
        tap(app, "editProfile")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("2\n")
        tap(app, "saveProfile")
        tapGlass(app, "closeProfile")
        XCTAssertTrue(app.staticTexts["Nova2"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTopFade() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-mode","search","-draft","Nexus Review - SwiftUI Liquid Glass"]
        app.launch()
        for _ in 0..<14 {
            if !app.buttons["发送"].exists {
                let draft = app.descendants(matching: .any)["draft"].firstMatch
                draft.tap()
                draft.typeText("Nexus Review - SwiftUI Liquid Glass")
            }
            app.buttons["发送"].tap()
        }
        tap(app,"切换模式")
        tap(app,"showAI")
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 4))
        scroll.swipeUp()
        screenshot("review-fade")
    }

    @MainActor
    func testWaterfall() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for question in ["Short", "Coffee", "A longer question about typography, spacing and the layout of a mobile interface"] {
            app.launchArguments = ["-mode","search","-draft",question]
            app.launch()
            tap(app,"发送")
            let latest = app.staticTexts[question]
            XCTAssertTrue(latest.waitForExistence(timeout: 6))
            if question == "Short" { screenshot("long-chat-tail") }
            XCTAssertTrue(latest.isHittable)
            app.terminate()
        }
        let review = launch("review")
        let cards = review.buttons.matching(identifier:"questionCard")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        screenshot("waterfall-review")
        var frames: [CGRect] = []
        for card in cards.allElementsBoundByIndex {
            let rect = card.frame
            if !rect.isEmpty { frames.append(rect) }
        }
        frames.sort { (a: CGRect, b: CGRect) -> Bool in
            if a.minY == b.minY { return a.minX < b.minX }
            return a.minY < b.minY
        }
        guard frames.count >= 3 else { return XCTFail("Expected three history cards") }
        let left = frames[0]
        let right = frames[1]
        let next = frames[2]
        print("Waterfall frames: \(left), \(right), \(next)")
        XCTAssertEqual(left.minY, right.minY, accuracy: 2)
        XCTAssertGreaterThan(left.height, right.height)
        XCTAssertEqual(next.minX, right.minX, accuracy: 2)
        XCTAssertEqual(next.minY - right.maxY, 16, accuracy: 2)
    }
}
