import Foundation
import Testing

@testable import DevPilotCore

@Suite("Pack B: WCAG contrast, TextSnippetEngine, DevMicroToolsEngine, BundledToolboxCatalog")
struct PackBToolsSnipTests {
  // MARK: - WCAG 2.1 Contrast

  @Test func wcagWhiteAndBlackContrastRatioIs21To1() {
    let white = ClipboardParsedColor.white
    let black = ClipboardParsedColor.black

    #expect(abs(white.relativeLuminance - 1.0) < 1e-6)
    #expect(abs(black.relativeLuminance - 0.0) < 1e-6)
    #expect(abs(white.contrastRatio(against: black) - 21.0) < 1e-6)
    #expect(abs(black.contrastRatio(against: white) - 21.0) < 1e-6)
    #expect(abs(white.contrastRatio(against: white) - 1.0) < 1e-6)

    let rating = white.wcagRating(against: black)
    #expect(rating.passesAALarge)
    #expect(rating.passesAANormal)
    #expect(rating.passesAAALarge)
    #expect(rating.passesAAANormal)
    #expect(rating.badgeText == "AAA")

    #expect(white.recommendedTextHex == "#000000")
    #expect(black.recommendedTextHex == "#FFFFFF")
  }

  @Test func wcagRatingBoundariesMatchSpec() {
    let fail = ClipboardColorContrastRating(ratio: 2.99)
    #expect(!fail.passesAALarge)
    #expect(!fail.passesAANormal)
    #expect(!fail.passesAAALarge)
    #expect(!fail.passesAAANormal)
    #expect(fail.badgeText == "Fail")

    let aaLarge = ClipboardColorContrastRating(ratio: 3.0)
    #expect(aaLarge.passesAALarge)
    #expect(!aaLarge.passesAANormal)
    #expect(!aaLarge.passesAAALarge)
    #expect(!aaLarge.passesAAANormal)
    #expect(aaLarge.badgeText == "AA Large")

    let aaNormal = ClipboardColorContrastRating(ratio: 4.5)
    #expect(aaNormal.passesAALarge)
    #expect(aaNormal.passesAANormal)
    #expect(aaNormal.passesAAALarge)
    #expect(!aaNormal.passesAAANormal)
    #expect(aaNormal.badgeText == "AA")

    let aaa = ClipboardColorContrastRating(ratio: 7.0)
    #expect(aaa.passesAALarge)
    #expect(aaa.passesAANormal)
    #expect(aaa.passesAAALarge)
    #expect(aaa.passesAAANormal)
    #expect(aaa.badgeText == "AAA")

    // Mid-dark blue should prefer white text; light yellow should prefer black text.
    let darkBlue = ClipboardColorParser.parse("#1D4ED8")!
    #expect(darkBlue.recommendedTextHex == "#FFFFFF")
    #expect(darkBlue.contrastOnWhite.passesAANormal)

    let lightYellow = ClipboardColorParser.parse("#FEF08A")!
    #expect(lightYellow.recommendedTextHex == "#000000")
    #expect(lightYellow.contrastOnBlack.passesAAANormal)
  }

  // MARK: - TextSnippetEngine

  @Test func snippetValidationAcceptsStartersAndRejectsInvalidOrSecretCatalogs() {
    let starters = TextSnippetEngine.starterSnippets()
    #expect(starters.count == 3)
    let catalog = TextSnippetCatalog(snippets: starters)
    #expect(TextSnippetEngine.validate(catalog))
    #expect(TextSnippetCatalog().snippets.isEmpty)

    // Wrong version
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(version: 2, snippets: [])))

    // Duplicate IDs
    let dupID = UUID()
    let s1 = TextSnippet(id: dupID, name: "A", keyword: "a", body: "hello")
    let s2 = TextSnippet(id: dupID, name: "B", keyword: "b", body: "world")
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [s1, s2])))

    // Too many snippets
    let tooMany = (0..<101).map {
      TextSnippet(name: "S\($0)", keyword: "k\($0)", body: "body")
    }
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: tooMany)))

    // Invalid keyword (uppercase, space)
    let badKeyword = TextSnippet(name: "Bad", keyword: "Upper", body: "ok")
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [badKeyword])))

    // Control char in name / tag
    let badName = TextSnippet(name: "Bad\nName", keyword: "ok", body: "ok")
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [badName])))
    let badTag = TextSnippet(name: "Ok", keyword: "ok", body: "ok", tags: ["a\tb"])
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [badTag])))

    // Too many tags
    let manyTags = TextSnippet(
      name: "Tags", keyword: "tg", body: "ok",
      tags: (0..<9).map { "t\($0)" }
    )
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [manyTags])))

    // NUL in body & oversized body
    let nulBody = TextSnippet(name: "Nul", keyword: "nul", body: "a\0b")
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [nulBody])))
    let hugeBody = TextSnippet(
      name: "Huge", keyword: "huge", body: String(repeating: "x", count: 8_193)
    )
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [hugeBody])))

    // Secret rejection in name, body, and tag using synthetic token assembled at runtime.
    let syntheticToken = "ghp_" + String(repeating: "A", count: 36)
    let secretName = TextSnippet(name: syntheticToken, keyword: "sn", body: "ok")
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [secretName])))
    let secretBody = TextSnippet(name: "SB", keyword: "sb", body: "token \(syntheticToken)")
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [secretBody])))
    // Full secret inside 24-char tag budget (synthetic Slack-shaped token).
    let shortSlackToken = "xoxb-" + String(repeating: "1", count: 14)
    #expect(ClipboardSecretScanner.shared.firstMatch(in: shortSlackToken) != nil)
    let secretTag = TextSnippet(name: "Tag", keyword: "tg", body: "ok", tags: [shortSlackToken])
    #expect(!TextSnippetEngine.validate(TextSnippetCatalog(snippets: [secretTag])))

    // Oversized catalog (> 64 KiB JSON) rejected even with <= 100 snippets.
    let bigCatalog = TextSnippetCatalog(
      snippets: (0..<10).map {
        TextSnippet(name: "Big\($0)", keyword: "b\($0)", body: String(repeating: "a", count: 7_000))
      }
    )
    #expect(!TextSnippetEngine.validate(bigCatalog))
  }

  @Test func snippetExpandIsSinglePassNonRecursiveAndEnforcesBounds() throws {
    let utc = TimeZone(secondsFromGMT: 0)!
    let fixedDate = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14 22:13:20 UTC

    let snippet = TextSnippet(
      name: "All",
      keyword: "all",
      body: "d={date} t={time} dt={datetime} iso={iso8601} ts={ts} id={uuid} cb={clipboard} u={foo} nested={{uuid}}"
    )
    let expanded = try TextSnippetEngine.expand(
      snippet,
      clipboardText: "{uuid} literal",
      now: fixedDate,
      timeZone: utc,
      uuidProvider: { "11111111-2222-4333-8444-555555555555" }
    )
    #expect(
      expanded
        == "d=2023-11-14 t=22:13:20 dt=2023-11-14 22:13:20 iso=2023-11-14T22:13:20Z ts=1700000000 id=11111111-2222-4333-8444-555555555555 cb={uuid} literal u={foo} nested={11111111-2222-4333-8444-555555555555}"
    )

    // Empty output when clipboard is nil
    let onlyClipboard = TextSnippet(name: "CB", keyword: "cb", body: "{clipboard}")
    #expect(throws: TextSnippetEngine.ExpandFailure.emptyOutput) {
      try TextSnippetEngine.expand(onlyClipboard, clipboardText: nil, now: fixedDate, timeZone: utc)
    }

    // Output > 64 KiB
    let repeatCB = TextSnippet(
      name: "Big",
      keyword: "big",
      body: String(repeating: "{clipboard}", count: 10)
    )
    #expect(throws: TextSnippetEngine.ExpandFailure.outputTooLarge) {
      try TextSnippetEngine.expand(
        repeatCB,
        clipboardText: String(repeating: "a", count: 7_000),
        now: fixedDate,
        timeZone: utc
      )
    }

    // NUL in clipboard
    #expect(throws: TextSnippetEngine.ExpandFailure.nulCharacter) {
      try TextSnippetEngine.expand(onlyClipboard, clipboardText: "ok\0bad", now: fixedDate, timeZone: utc)
    }

    // Secret in clipboard rejected on final scan with clean Chinese error description (no rule IDs)
    let syntheticKey = "sk-proj-" + String(repeating: "z", count: 28)
    do {
      _ = try TextSnippetEngine.expand(
        onlyClipboard, clipboardText: syntheticKey, now: fixedDate, timeZone: utc
      )
      Issue.record("expected credentialDetected error")
    } catch let error as TextSnippetEngine.ExpandFailure {
      #expect(error == .credentialDetected)
      let desc = error.errorDescription ?? ""
      #expect(!desc.isEmpty)
      #expect(!desc.contains("openai-key"))
      #expect(!desc.contains("sk-"))
    }
  }

  @Test func snippetFilterRanksKeywordMatchesFirst() {
    let items = [
      TextSnippet(name: "Body match", keyword: "zz", body: "contains cc inside"),
      TextSnippet(name: "Commit header", keyword: "cc", body: "feat:"),
      TextSnippet(name: "Tag match", keyword: "other", body: "plain", tags: ["cc-helper"]),
    ]
    let filtered = TextSnippetEngine.filter(items, query: "cc")
    #expect(filtered.map(\.keyword) == ["cc", "other", "zz"])
  }

  // MARK: - DevMicroToolsEngine

  @Test func cronCandidatesComputeNextThreeRuns() {
    let utc = TimeZone(secondsFromGMT: 0)!
    // 2024-01-05 08:50:00 UTC (Friday)
    let now = Date(timeIntervalSince1970: 1_704_444_600)

    let weekdayRuns = DevMicroToolsEngine.cronCandidates("0 9 * * 1-5", now: now, timeZone: utc)
    #expect(weekdayRuns.count == 4)
    #expect(weekdayRuns[0].title.contains("工作日"))
    #expect(weekdayRuns[1].copyValue == "2024-01-05 09:00")
    #expect(weekdayRuns[2].copyValue == "2024-01-08 09:00")
    #expect(weekdayRuns[3].copyValue == "2024-01-09 09:00")

    // Weekday 7 treated as Sunday
    let sundayRuns = DevMicroToolsEngine.cronCandidates("30 10 * * 7", now: now, timeZone: utc)
    #expect(sundayRuns[1].copyValue == "2024-01-07 10:30")

    // Step syntax
    let stepRuns = DevMicroToolsEngine.cronCandidates("*/15 * * * *", now: now, timeZone: utc)
    #expect(stepRuns[0].title.contains("每 15 分钟"))
    #expect(stepRuns[1].copyValue == "2024-01-05 09:00")
    #expect(stepRuns[2].copyValue == "2024-01-05 09:15")
    #expect(stepRuns[3].copyValue == "2024-01-05 09:30")

    // Range with step
    let rangeStep = DevMicroToolsEngine.cronCandidates("0-30/15 9 * * *", now: now, timeZone: utc)
    #expect(rangeStep[1].copyValue == "2024-01-05 09:00")
    #expect(rangeStep[2].copyValue == "2024-01-05 09:15")
    #expect(rangeStep[3].copyValue == "2024-01-05 09:30")

    // Invalid cron
    let bad = DevMicroToolsEngine.cronCandidates("99 * * * *", now: now, timeZone: utc)
    #expect(bad.first?.badge == "错误")
  }

  @Test func chmodCandidatesConvertBidirectionally() {
    let from755 = DevMicroToolsEngine.chmodCandidates("755")
    #expect(from755.first { $0.id == "chmod.octal" }?.copyValue == "755")
    #expect(from755.first { $0.id == "chmod.symbolic" }?.copyValue == "rwxr-xr-x")
    #expect(from755.first { $0.id == "chmod.command" }?.copyValue == "chmod 755 <path>")

    let from0644 = DevMicroToolsEngine.chmodCandidates("0644")
    #expect(from0644.first { $0.id == "chmod.octal" }?.copyValue == "644")
    #expect(from0644.first { $0.id == "chmod.symbolic" }?.copyValue == "rw-r--r--")

    let from4755 = DevMicroToolsEngine.chmodCandidates("4755")
    #expect(from4755.first { $0.id == "chmod.octal" }?.copyValue == "4755")
    #expect(from4755.first { $0.id == "chmod.symbolic" }?.copyValue == "rwsr-xr-x")
    #expect(from4755.first { $0.id == "chmod.breakdown" }?.title.contains("SUID") == true)

    let fromSymbolic = DevMicroToolsEngine.chmodCandidates("-rwxr-xr-x")
    #expect(fromSymbolic.first { $0.id == "chmod.octal" }?.copyValue == "755")
    #expect(fromSymbolic.first { $0.id == "chmod.symbolic" }?.copyValue == "rwxr-xr-x")

    let invalid = DevMicroToolsEngine.chmodCandidates("999")
    #expect(invalid.first?.badge == "错误")
  }

  @Test func unitCandidatesCoverOfflineCategoriesAndRejectCurrency() {
    let gib = DevMicroToolsEngine.unitCandidates("1 GiB to MiB")
    #expect(gib.first?.title == "1024 MiB")

    let css = DevMicroToolsEngine.unitCandidates("32 px to rem")
    #expect(css.first?.title == "2 rem")

    let temp = DevMicroToolsEngine.unitCandidates("100 C to F")
    #expect(temp.first?.title == "212 F")

    let time = DevMicroToolsEngine.unitCandidates("2 h to m")
    #expect(time.first?.title == "120 m")

    let length = DevMicroToolsEngine.unitCandidates("1 km to m")
    #expect(length.first?.title == "1000 m")

    let fx = DevMicroToolsEngine.unitCandidates("100 USD to CNY")
    #expect(fx.first?.id == "unit.currency.unsupported")
  }

  @Test func timezoneCandidatesConvertAcrossZones() {
    // Winter date so America/Los_Angeles is PST (UTC-8), Asia/Shanghai is UTC+8 (16h ahead)
    let winter = Date(timeIntervalSince1970: 1_705_305_600) // 2024-01-15 08:00:00 UTC

    let nowList = DevMicroToolsEngine.timezoneCandidates("now", now: winter)
    #expect(nowList.count >= 6)
    #expect(nowList.contains { $0.id == "tz.UTC" })
    #expect(nowList.contains { $0.id == "tz.Asia/Shanghai" })

    let converted = DevMicroToolsEngine.timezoneCandidates("09:00 Beijing to SF", now: winter)
    #expect(converted.first?.id == "tz.America/Los_Angeles")
    #expect(converted.first?.title.contains("17:00") == true)
    #expect(converted.first?.title.contains("前日") == true)

    let tokyo = DevMicroToolsEngine.timezoneCandidates("Tokyo", now: winter)
    #expect(tokyo.first?.id == "tz.Asia/Tokyo")
    #expect(tokyo.first?.title.contains("17:00") == true)
  }

  // MARK: - BundledToolboxCatalog

  @Test func bundledToolboxCatalogValidatesSlugsAndSearches() {
    #expect(BundledToolboxCatalog.entries.count >= 25)
    #expect(BundledToolboxCatalog.entries.allSatisfy { BundledToolboxCatalog.isValidSlug($0.slug) })

    // Invalid slugs rejected
    #expect(!BundledToolboxCatalog.isValidSlug(""))
    #expect(!BundledToolboxCatalog.isValidSlug("../etc/passwd"))
    #expect(!BundledToolboxCatalog.isValidSlug("a/b"))
    #expect(!BundledToolboxCatalog.isValidSlug("Regex-Tester"))
    #expect(!BundledToolboxCatalog.isValidSlug("-leading"))
    #expect(!BundledToolboxCatalog.isValidSlug("trailing-"))
    #expect(!BundledToolboxCatalog.isValidSlug("bad..slug"))
    #expect(!BundledToolboxCatalog.isValidSlug(String(repeating: "a", count: 65)))

    let regexHits = BundledToolboxCatalog.search("regex")
    #expect(regexHits.first?.slug == "regex-tester")
    #expect(regexHits.contains { $0.slug == "regex-memo" })

    let diffHits = BundledToolboxCatalog.search("diff")
    #expect(diffHits.contains { $0.slug == "json-diff" })
    #expect(diffHits.contains { $0.slug == "text-diff" })

    #expect(BundledToolboxCatalog.search("").count == BundledToolboxCatalog.entries.count)
  }

  // MARK: - BuiltInToolsEngine Routing & Unchanged Empty Catalog

  @Test func builtInToolsEngineRoutesNewCommandsAndPreservesEmptyCatalog() {
    let utc = TimeZone(secondsFromGMT: 0)!
    let now = Date(timeIntervalSince1970: 1_704_444_600)

    guard case .candidates(let cronItems) = BuiltInToolsEngine.evaluate("cron */15 * * * *", now: now),
      case .candidates(let slashCronItems) = BuiltInToolsEngine.evaluate("/cron 0 9 * * 1-5", now: now)
    else {
      Issue.record("expected cron candidates")
      return
    }
    #expect(cronItems.first?.id == "cron.summary")
    #expect(slashCronItems.first?.id == "cron.summary")
    _ = utc

    guard case .candidates(let chmodItems) = BuiltInToolsEngine.evaluate("chmod 755"),
      case .candidates(let slashChmodItems) = BuiltInToolsEngine.evaluate("/chmod 0644")
    else {
      Issue.record("expected chmod candidates")
      return
    }
    #expect(chmodItems.first { $0.id == "chmod.symbolic" }?.copyValue == "rwxr-xr-x")
    #expect(slashChmodItems.first { $0.id == "chmod.symbolic" }?.copyValue == "rw-r--r--")

    guard case .candidates(let unitItems) = BuiltInToolsEngine.evaluate("unit 1 GiB to MiB"),
      case .candidates(let slashUnitItems) = BuiltInToolsEngine.evaluate("/unit 16 px to rem")
    else {
      Issue.record("expected unit candidates")
      return
    }
    #expect(unitItems.first?.title == "1024 MiB")
    #expect(slashUnitItems.first?.title == "1 rem")

    guard case .candidates(let tzItems) = BuiltInToolsEngine.evaluate("tz UTC", now: now),
      case .candidates(let slashTzItems) = BuiltInToolsEngine.evaluate("/tz now", now: now)
    else {
      Issue.record("expected tz candidates")
      return
    }
    #expect(tzItems.first?.id == "tz.UTC")
    #expect(slashTzItems.contains { $0.id == "tz.Asia/Shanghai" })

    guard case .candidates(let regexHints) = BuiltInToolsEngine.evaluate("regex ^foo"),
      case .candidates(let slashRegexHints) = BuiltInToolsEngine.evaluate("/regex ^foo")
    else {
      Issue.record("expected regex hint candidates")
      return
    }
    #expect(regexHints.first?.insertCommandText == "/tool regex-tester")
    #expect(slashRegexHints.first?.insertCommandText == "/tool regex-tester")

    guard case .candidates(let diffHints) = BuiltInToolsEngine.evaluate("diff a b"),
      case .candidates(let slashDiffHints) = BuiltInToolsEngine.evaluate("/diff a b")
    else {
      Issue.record("expected diff hint candidates")
      return
    }
    #expect(diffHints.contains { $0.insertCommandText == "/tool json-diff" })
    #expect(diffHints.contains { $0.insertCommandText == "/tool text-diff" })
    #expect(slashDiffHints.contains { $0.insertCommandText == "/tool json-diff" })

    // Verify emptyStateCatalog() remains untouched (original 14 entries).
    let catalogIDs = BuiltInToolsEngine.emptyStateCatalog().map(\.id)
    #expect(catalogIDs == [
      "cat.find", "cat.tr", "cat.pwd", "cat.b64", "cat.url", "cat.calc", "cat.json",
      "cat.ts", "cat.uuid", "cat.hash", "cat.jwt", "cat.wf", "cat.bot", "cat.pet",
    ])
  }
}
