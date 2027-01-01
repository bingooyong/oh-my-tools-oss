import Foundation

public enum ClipboardCodeLanguage: String, CaseIterable, Codable, Sendable {
  case swift
  case json
  case shell
  case sql
  case python
  case javascript
  case typescript
  case go
  case rust
  case yaml
  case html
  case xml
  case markdown
  case plainText

  public var title: String {
    switch self {
    case .swift: "Swift"
    case .json: "JSON"
    case .shell: "Shell"
    case .sql: "SQL"
    case .python: "Python"
    case .javascript: "JavaScript"
    case .typescript: "TypeScript"
    case .go: "Go"
    case .rust: "Rust"
    case .yaml: "YAML"
    case .html: "HTML"
    case .xml: "XML"
    case .markdown: "Markdown"
    case .plainText: "Plain Text"
    }
  }
}

public enum ClipboardCodeTokenKind: Equatable, Sendable {
  case plain
  case keyword
  case string
  case number
  case comment
  case typeName
  case property
  case operatorOrPunctuation
}

public struct ClipboardCodeToken: Equatable, Sendable {
  public let kind: ClipboardCodeTokenKind
  public let text: String

  public init(kind: ClipboardCodeTokenKind, text: String) {
    self.kind = kind
    self.text = text
  }
}

public struct ClipboardCodeHighlightResult: Equatable, Sendable {
  public let language: ClipboardCodeLanguage
  public let tokens: [ClipboardCodeToken]

  public init(language: ClipboardCodeLanguage, tokens: [ClipboardCodeToken]) {
    self.language = language
    self.tokens = tokens
  }
}

public enum ClipboardCodeHighlighter {
  public static let maxHighlightBytes = 64 * 1024

  public static func detectLanguage(
    forText text: String,
    fallbackCategory: ClipboardContentCategory? = nil
  ) -> ClipboardCodeLanguage {
    guard !text.isEmpty, text.utf8.count <= maxHighlightBytes else {
      return .plainText
    }
    if fallbackCategory == .color || fallbackCategory == .link || fallbackCategory == .image {
      return .plainText
    }

    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return .plainText }

    // JSON first so valid JSON objects/arrays never fall through to YAML or JavaScript.
    if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
      || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
      (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) != nil
    {
      return .json
    }

    // Shebang lines give explicit language intent.
    if trimmed.hasPrefix("#!/") {
      return detectShebangLanguage(trimmed)
    }

    // Markup (XML / HTML).
    if let markupLanguage = detectMarkupLanguage(trimmed) {
      return markupLanguage
    }

    // YAML before Markdown so `# comment` + `key: value` + `- item` stays YAML.
    if isYAML(trimmed) {
      return .yaml
    }

    // Markdown fenced blocks or headings/lists before generic code/shell checks.
    if isMarkdown(trimmed) {
      return .markdown
    }

    let formatTag = ClipboardOrganizerEngine.detectFormatTag(
      forText: trimmed, fallbackCategory: fallbackCategory)
    if formatTag == .url || formatTag == .stackTrace || formatTag == .image {
      return .plainText
    }

    if isSQL(trimmed) {
      return .sql
    }

    if isRust(trimmed) {
      return .rust
    }

    if isGo(trimmed) {
      return .go
    }

    if isSwift(trimmed) {
      return .swift
    }

    if isPython(trimmed) {
      return .python
    }

    if isTypeScript(trimmed) {
      return .typescript
    }

    if isJavaScript(trimmed) {
      return .javascript
    }

    if formatTag == .shellCommand {
      return .shell
    }

    return .plainText
  }

  public static func highlight(
    _ text: String,
    language: ClipboardCodeLanguage? = nil
  ) -> ClipboardCodeHighlightResult {
    guard !text.isEmpty else {
      return ClipboardCodeHighlightResult(language: language ?? .plainText, tokens: [])
    }
    if text.utf8.count > maxHighlightBytes {
      return ClipboardCodeHighlightResult(
        language: .plainText,
        tokens: [ClipboardCodeToken(kind: .plain, text: text)]
      )
    }

    let resolved = language ?? detectLanguage(forText: text)
    if resolved == .plainText {
      return ClipboardCodeHighlightResult(
        language: .plainText,
        tokens: [ClipboardCodeToken(kind: .plain, text: text)]
      )
    }

    let bytes = Array(text.utf8)
    var builder = TokenBuilder()

    switch resolved {
    case .json:
      scanJSON(bytes, into: &builder)
    case .shell:
      scanShell(bytes, into: &builder)
    case .sql:
      scanSQL(bytes, into: &builder)
    case .yaml:
      scanYAML(bytes, into: &builder)
    case .html, .xml:
      scanMarkup(bytes, into: &builder)
    case .markdown:
      scanMarkdown(bytes, into: &builder)
    case .swift:
      scanGenericCode(bytes, config: .swift, into: &builder)
    case .python:
      scanGenericCode(bytes, config: .python, into: &builder)
    case .javascript:
      scanGenericCode(bytes, config: .javascript, into: &builder)
    case .typescript:
      scanGenericCode(bytes, config: .typescript, into: &builder)
    case .go:
      scanGenericCode(bytes, config: .go, into: &builder)
    case .rust:
      scanGenericCode(bytes, config: .rust, into: &builder)
    case .plainText:
      builder.emit(.plain, start: 0, end: bytes.count)
    }

    return ClipboardCodeHighlightResult(language: resolved, tokens: builder.build(from: bytes))
  }

  // MARK: - Language Detection Helpers

  private static func detectShebangLanguage(_ trimmed: String) -> ClipboardCodeLanguage {
    let firstLine = String(trimmed.prefix(while: { $0 != "\n" && $0 != "\r" })).lowercased()
    if firstLine.contains("python") { return .python }
    if firstLine.contains("node") || firstLine.contains("deno") || firstLine.contains("bun") {
      return .javascript
    }
    return .shell
  }

  private static func detectMarkupLanguage(_ trimmed: String) -> ClipboardCodeLanguage? {
    guard trimmed.hasPrefix("<") else { return nil }
    let lower = trimmed.prefix(128).lowercased()
    if lower.hasPrefix("<?xml") { return .xml }
    if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") || lower.hasPrefix("<head")
      || lower.hasPrefix("<body") || lower.hasPrefix("<div") || lower.hasPrefix("<span")
      || lower.hasPrefix("<section") || lower.hasPrefix("<main") || lower.hasPrefix("<script")
      || lower.hasPrefix("<style") || lower.hasPrefix("<article") || lower.hasPrefix("<header")
      || lower.hasPrefix("<footer") || lower.hasPrefix("<nav") || lower.hasPrefix("<table")
      || lower.hasPrefix("<form") || lower.hasPrefix("<button") || lower.hasPrefix("<p>")
      || lower.hasPrefix("<a ") || lower.hasPrefix("<h1") || lower.hasPrefix("<h2")
      || lower.hasPrefix("<ul") || lower.hasPrefix("<ol") || lower.hasPrefix("<li")
    {
      return .html
    }
    // Generic XML element pair or self-closing tag with angle brackets.
    if trimmed.contains("</") || trimmed.contains("/>") {
      if let closeIndex = trimmed.firstIndex(of: ">") {
        let openingTag = trimmed[trimmed.index(after: trimmed.startIndex)..<closeIndex]
        if let firstChar = openingTag.first, firstChar.isLetter || firstChar == "_" {
          return .xml
        }
      }
    }
    return nil
  }

  private static func isMarkdown(_ trimmed: String) -> Bool {
    if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
      return true
    }
    let lines = trimmed.split(whereSeparator: \.isNewline)
    guard lines.count >= 2 else { return false }

    var headingLines = 0
    var nonHeadingStructuralLines = 0
    for rawLine in lines.prefix(40) {
      let line = rawLine.drop(while: { $0 == " " || $0 == "\t" })
      if hasMarkdownHeading(line) {
        headingLines += 1
      } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("> ")
        || line.hasPrefix("```") || line.hasPrefix("~~~")
      {
        nonHeadingStructuralLines += 1
      } else if line.contains("](") && line.contains("[") {
        nonHeadingStructuralLines += 1
      }
    }
    return (headingLines >= 1 && nonHeadingStructuralLines >= 1) || nonHeadingStructuralLines >= 3
  }

  private static func hasMarkdownHeading(_ line: Substring) -> Bool {
    var count = 0
    var idx = line.startIndex
    while idx < line.endIndex && line[idx] == "#" && count < 6 {
      count += 1
      idx = line.index(after: idx)
    }
    return count > 0 && idx < line.endIndex && line[idx] == " "
  }

  private static func isSQL(_ trimmed: String) -> Bool {
    let body = strippingLeadingSQLComments(trimmed)
    let lower = body.prefix(160).lowercased()
    let hasSelect = (lower.hasPrefix("select ") || lower.hasPrefix("select\n")
      || lower.hasPrefix("select\t"))
      && containsSQLKeyword(body, "from")
    if hasSelect { return true }
    if lower.hasPrefix("insert into ")
      || (lower.hasPrefix("update ") && containsSQLKeyword(body, "set"))
    {
      return true
    }
    if lower.hasPrefix("delete from ") || lower.hasPrefix("create table ")
      || lower.hasPrefix("create index ") || lower.hasPrefix("alter table ")
      || lower.hasPrefix("drop table ") || lower.hasPrefix("drop index ")
    {
      return true
    }
    if lower.hasPrefix("with ") && body.localizedCaseInsensitiveContains(" as (")
      && containsSQLKeyword(body, "select")
    {
      return true
    }
    return false
  }

  private static func containsSQLKeyword(_ text: String, _ keyword: String) -> Bool {
    let lower = text.lowercased()
    var searchStart = lower.startIndex
    while let range = lower.range(of: keyword, range: searchStart..<lower.endIndex) {
      let beforeOK: Bool
      if range.lowerBound == lower.startIndex {
        beforeOK = true
      } else {
        let before = lower[lower.index(before: range.lowerBound)]
        beforeOK = before.isWhitespace || before == "(" || before == ")" || before == ";"
      }
      let afterOK: Bool
      if range.upperBound == lower.endIndex {
        afterOK = true
      } else {
        let after = lower[range.upperBound]
        afterOK = after.isWhitespace || after == "(" || after == ")" || after == ";"
      }
      if beforeOK && afterOK { return true }
      searchStart = range.upperBound
    }
    return false
  }

  private static func strippingLeadingSQLComments(_ text: String) -> String {
    var slice = Substring(text)
    while true {
      slice = slice.drop(while: { $0.isWhitespace })
      if slice.hasPrefix("--") {
        if let newline = slice.firstIndex(of: "\n") {
          slice = slice[slice.index(after: newline)...]
        } else {
          return ""
        }
      } else if slice.hasPrefix("/*") {
        let afterOpen = slice.index(slice.startIndex, offsetBy: 2)
        if let close = slice[afterOpen...].range(of: "*/") {
          slice = slice[close.upperBound...]
        } else {
          return ""
        }
      } else {
        break
      }
    }
    return String(slice)
  }

  private static func isRust(_ trimmed: String) -> Bool {
    let head = trimmed.prefix(256)
    return head.hasPrefix("fn ") || head.hasPrefix("pub fn ") || head.hasPrefix("async fn ")
      || head.hasPrefix("pub struct ") || head.hasPrefix("impl ") || head.hasPrefix("use std::")
      || head.hasPrefix("let mut ") || head.hasPrefix("#[derive(")
      || trimmed.contains("println!(") || trimmed.contains("-> Result<")
      || (trimmed.contains("fn ") && trimmed.contains(" -> ") && trimmed.contains("{"))
  }

  private static func isGo(_ trimmed: String) -> Bool {
    let head = trimmed.prefix(256)
    if head.hasPrefix("package ") && (trimmed.contains("\nfunc ") || trimmed.contains("import ")) {
      return true
    }
    if head.hasPrefix("func main()") || trimmed.contains("fmt.Print")
      || (head.hasPrefix("func ") && trimmed.contains(" := "))
      || (head.hasPrefix("type ") && trimmed.contains(" struct {"))
    {
      return true
    }
    return false
  }

  private static func isSwift(_ trimmed: String) -> Bool {
    let head = trimmed.prefix(256)
    if head.hasPrefix("import Foundation") || head.hasPrefix("import SwiftUI")
      || head.hasPrefix("import UIKit") || head.hasPrefix("import AppKit")
      || head.hasPrefix("import Combine") || head.hasPrefix("import Testing")
      || head.hasPrefix("import XCTest")
    {
      return true
    }
    if head.hasPrefix("@MainActor") || head.hasPrefix("@State") || head.hasPrefix("@Published")
      || head.hasPrefix("@available") || head.hasPrefix("protocol ")
      || head.hasPrefix("extension ") || head.hasPrefix("guard let ")
      || head.hasPrefix("guard ")
    {
      return true
    }
    let swiftDeclarations = [
      "func ", "public func ", "private func ", "internal func ", "static func ",
      "struct ", "public struct ", "private struct ", "enum ", "public enum ",
      "class ", "final class ", "actor ", "let ", "var ",
    ]
    if swiftDeclarations.contains(where: { head.hasPrefix($0) }) {
      if trimmed.contains(" -> ") || trimmed.contains("guard ") || trimmed.contains("some View")
        || trimmed.contains("async throws") || trimmed.contains(": String")
        || trimmed.contains(": Int") || trimmed.contains(": Bool")
      {
        if !trimmed.contains("interface ") && !trimmed.contains("export ")
          && !trimmed.contains(": string") && !trimmed.contains(": number")
          && !trimmed.contains(": boolean")
        {
          return true
        }
      }
      if head.hasPrefix("func ") && (head.contains("(") && head.contains("{")) {
        return true
      }
      if head.hasPrefix("struct ") || head.hasPrefix("enum ") || head.hasPrefix("actor ") {
        if head.contains("{") || head.contains(":") { return true }
      }
    }
    return false
  }

  private static func isPython(_ trimmed: String) -> Bool {
    let head = trimmed.prefix(256)
    if head.hasPrefix("def ") && head.contains("(") && head.contains(":") {
      return true
    }
    if head.hasPrefix("from ") && head.contains(" import ") {
      return true
    }
    if head.hasPrefix("if __name__ ==") || head.hasPrefix("async def ")
      || (head.hasPrefix("class ") && head.contains(":") && !head.contains("{"))
    {
      return true
    }
    if head.hasPrefix("import ") && !trimmed.contains(";") && !trimmed.contains("{")
      && !trimmed.contains(" from ")
      && (trimmed.contains("\ndef ") || trimmed.contains("\nprint(") || trimmed.contains("\nfor "))
    {
      return true
    }
    return false
  }

  private static func isTypeScript(_ trimmed: String) -> Bool {
    let head = trimmed.prefix(256)
    if head.hasPrefix("interface ") || head.hasPrefix("export interface ")
      || head.hasPrefix("type ") && head.contains(" = ") && !head.contains("struct {")
      || head.hasPrefix("export type ")
    {
      return true
    }
    let hasTSTypeAnnotation = trimmed.contains(": string") || trimmed.contains(": number")
      || trimmed.contains(": boolean") || trimmed.contains(": unknown")
      || trimmed.contains(": readonly ") || trimmed.contains("as const")
      || trimmed.contains("Promise<")
    if hasTSTypeAnnotation
      && (trimmed.contains("const ") || trimmed.contains("let ") || trimmed.contains("function ")
        || trimmed.contains("export ") || trimmed.contains("=>"))
    {
      return true
    }
    return false
  }

  private static func isJavaScript(_ trimmed: String) -> Bool {
    let head = trimmed.prefix(256)
    if head.hasPrefix("function ") || head.hasPrefix("async function ")
      || head.hasPrefix("export function ") || head.hasPrefix("export default ")
      || head.hasPrefix("export const ") || head.hasPrefix("module.exports")
      || (head.hasPrefix("import ") && head.contains(" from "))
    {
      return true
    }
    if (head.hasPrefix("const ") || head.hasPrefix("let ") || head.hasPrefix("var "))
      && (trimmed.contains("=>") || trimmed.contains("require(") || trimmed.contains("console.")
        || trimmed.contains(";") || trimmed.contains("{"))
    {
      return true
    }
    return false
  }

  private static func isYAML(_ trimmed: String) -> Bool {
    let lines = trimmed.split(whereSeparator: \.isNewline)
    if trimmed.hasPrefix("---") && lines.count >= 2 { return true }
    guard lines.count >= 2 else { return false }

    var keyValueLines = 0
    var listLines = 0
    for rawLine in lines.prefix(30) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.isEmpty || line.hasPrefix("#") || line == "---" || line == "..." {
        continue
      }
      if line.hasPrefix("- ") {
        listLines += 1
        continue
      }
      if let colonIndex = line.firstIndex(of: ":") {
        let key = line[..<colonIndex]
        let after = line[line.index(after: colonIndex)...]
        if !key.isEmpty && key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
          && (after.isEmpty || after.first == " ")
        {
          keyValueLines += 1
        } else {
          return false
        }
      } else {
        return false
      }
    }
    return keyValueLines >= 1 && (keyValueLines + listLines) >= 2
  }

  // MARK: - Token Builder (strictly linear O(N))

  private struct TokenBuilder {
    private var ranges: [(kind: ClipboardCodeTokenKind, start: Int, end: Int)] = []

    mutating func emit(_ kind: ClipboardCodeTokenKind, start: Int, end: Int) {
      guard end > start else { return }
      if let last = ranges.last, last.kind == kind, last.end == start {
        ranges[ranges.count - 1].end = end
      } else {
        ranges.append((kind, start, end))
      }
    }

    func build(from bytes: [UInt8]) -> [ClipboardCodeToken] {
      ranges.map { range in
        ClipboardCodeToken(
          kind: range.kind,
          text: String(decoding: bytes[range.start..<range.end], as: UTF8.self)
        )
      }
    }
  }

  // MARK: - Byte Helpers

  private static func isASCIIDigit(_ b: UInt8) -> Bool {
    b >= 0x30 && b <= 0x39
  }

  private static func isASCIIAlpha(_ b: UInt8) -> Bool {
    (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
  }

  private static func isASCIIUpper(_ b: UInt8) -> Bool {
    b >= 0x41 && b <= 0x5A
  }

  private static func isASCIIHex(_ b: UInt8) -> Bool {
    isASCIIDigit(b) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
  }

  private static func isIdentStart(_ b: UInt8) -> Bool {
    isASCIIAlpha(b) || b == 0x5F || b == 0x24 // '_' or '$'
  }

  private static func isIdentContinue(_ b: UInt8) -> Bool {
    isASCIIAlpha(b) || isASCIIDigit(b) || b == 0x5F || b == 0x24
  }

  private static func isWhitespace(_ b: UInt8) -> Bool {
    b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
  }

  private static func isHorizontalWhitespace(_ b: UInt8) -> Bool {
    b == 0x20 || b == 0x09
  }

  private static func word(_ bytes: [UInt8], _ start: Int, _ end: Int) -> String {
    String(decoding: bytes[start..<end], as: UTF8.self)
  }

  private static func skipQuotedString(
    _ bytes: [UInt8], from start: Int, quote: UInt8, allowBackslashEscape: Bool,
    allowDoubledQuote: Bool = false
  ) -> Int {
    var i = start + 1
    while i < bytes.count {
      let b = bytes[i]
      if allowBackslashEscape && b == 0x5C && i + 1 < bytes.count {
        i += 2
        continue
      }
      if b == quote {
        if allowDoubledQuote && i + 1 < bytes.count && bytes[i + 1] == quote {
          i += 2
          continue
        }
        return i + 1
      }
      i += 1
    }
    return bytes.count
  }

  private static func skipTripleQuotedString(
    _ bytes: [UInt8], from start: Int, quote: UInt8
  ) -> Int {
    var i = start + 3
    while i < bytes.count {
      if bytes[i] == 0x5C && i + 1 < bytes.count {
        i += 2
        continue
      }
      if bytes[i] == quote && i + 2 < bytes.count && bytes[i + 1] == quote
        && bytes[i + 2] == quote
      {
        return i + 3
      }
      i += 1
    }
    return bytes.count
  }

  private static func skipLineComment(_ bytes: [UInt8], from start: Int) -> Int {
    var i = start
    while i < bytes.count && bytes[i] != 0x0A {
      i += 1
    }
    return i
  }

  private static func skipBlockComment(
    _ bytes: [UInt8], from start: Int, nested: Bool
  ) -> Int {
    var i = start + 2
    var depth = 1
    while i < bytes.count {
      if nested && bytes[i] == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
        depth += 1
        i += 2
        continue
      }
      if bytes[i] == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {
        depth -= 1
        i += 2
        if depth == 0 { return i }
        continue
      }
      i += 1
    }
    return bytes.count
  }

  private static func skipNumber(_ bytes: [UInt8], from start: Int) -> Int {
    var i = start
    if i < bytes.count && bytes[i] == 0x30 && i + 1 < bytes.count {
      let next = bytes[i + 1]
      if next == 0x78 || next == 0x58 { // 0x
        i += 2
        while i < bytes.count && (isASCIIHex(bytes[i]) || bytes[i] == 0x5F) { i += 1 }
        return i
      }
      if next == 0x62 || next == 0x42 { // 0b
        i += 2
        while i < bytes.count && (bytes[i] == 0x30 || bytes[i] == 0x31 || bytes[i] == 0x5F) {
          i += 1
        }
        return i
      }
      if next == 0x6F || next == 0x4F { // 0o
        i += 2
        while i < bytes.count && ((bytes[i] >= 0x30 && bytes[i] <= 0x37) || bytes[i] == 0x5F) {
          i += 1
        }
        return i
      }
    }
    while i < bytes.count && (isASCIIDigit(bytes[i]) || bytes[i] == 0x5F) { i += 1 }
    if i < bytes.count && bytes[i] == 0x2E && i + 1 < bytes.count && isASCIIDigit(bytes[i + 1]) {
      i += 1
      while i < bytes.count && (isASCIIDigit(bytes[i]) || bytes[i] == 0x5F) { i += 1 }
    }
    if i < bytes.count && (bytes[i] == 0x65 || bytes[i] == 0x45) {
      let expPos = i
      i += 1
      if i < bytes.count && (bytes[i] == 0x2B || bytes[i] == 0x2D) { i += 1 }
      if i < bytes.count && isASCIIDigit(bytes[i]) {
        while i < bytes.count && (isASCIIDigit(bytes[i]) || bytes[i] == 0x5F) { i += 1 }
      } else {
        i = expPos
      }
    }
    return i
  }

  private static func isOperatorOrPunctuation(_ b: UInt8) -> Bool {
    switch b {
    case 0x21, 0x25, 0x26, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F,
      0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x5B, 0x5D, 0x5E, 0x7B, 0x7C, 0x7D, 0x7E:
      true
    default:
      false
    }
  }

  private static func nextNonHorizontalSpace(_ bytes: [UInt8], from start: Int) -> Int {
    var i = start
    while i < bytes.count && isHorizontalWhitespace(bytes[i]) {
      i += 1
    }
    return i
  }

  // MARK: - JSON Scanner

  private static func scanJSON(_ bytes: [UInt8], into builder: inout TokenBuilder) {
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if b == 0x22 { // '"'
        let end = skipQuotedString(bytes, from: i, quote: 0x22, allowBackslashEscape: true)
        let after = nextNonHorizontalSpace(bytes, from: end)
        let kind: ClipboardCodeTokenKind = (after < bytes.count && bytes[after] == 0x3A)
          ? .property : .string
        builder.emit(kind, start: i, end: end)
        i = end
      } else if isASCIIDigit(b)
        || (b == 0x2D && i + 1 < bytes.count && isASCIIDigit(bytes[i + 1]))
      {
        let start = i
        if b == 0x2D { i += 1 }
        let end = skipNumber(bytes, from: i)
        builder.emit(.number, start: start, end: end)
        i = end
      } else if isASCIIAlpha(b) {
        let start = i
        while i < bytes.count && isASCIIAlpha(bytes[i]) { i += 1 }
        let token = word(bytes, start, i)
        let kind: ClipboardCodeTokenKind =
          (token == "true" || token == "false" || token == "null") ? .keyword : .plain
        builder.emit(kind, start: start, end: i)
      } else if isOperatorOrPunctuation(b) {
        builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
        i += 1
      } else {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
      }
    }
  }

  // MARK: - Shell Scanner

  private static let shellKeywords: Set<String> = [
    "if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "until",
    "case", "esac", "function", "return", "export", "local", "readonly", "unset", "set",
    "source", "exit", "true", "false", "sudo", "git", "swift", "pnpm", "npm", "yarn",
    "bun", "docker", "kubectl", "helm", "curl", "wget", "grep", "rg", "find", "sed",
    "awk", "jq", "cd", "ls", "mkdir", "rm", "cp", "mv", "chmod", "chown", "echo", "cat",
    "python", "python3", "node", "cargo", "go", "make", "xcodebuild",
  ]

  private static func scanShell(_ bytes: [UInt8], into builder: inout TokenBuilder) {
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if b == 0x23 { // '#' comment (at start or after whitespace)
        if i == 0 || isWhitespace(bytes[i - 1]) || bytes[i - 1] == 0x3B {
          let end = skipLineComment(bytes, from: i)
          builder.emit(.comment, start: i, end: end)
          i = end
          continue
        }
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
      } else if b == 0x22 {
        let end = skipQuotedString(bytes, from: i, quote: 0x22, allowBackslashEscape: true)
        builder.emit(.string, start: i, end: end)
        i = end
      } else if b == 0x27 {
        let end = skipQuotedString(bytes, from: i, quote: 0x27, allowBackslashEscape: false)
        builder.emit(.string, start: i, end: end)
        i = end
      } else if b == 0x24 { // '$' variable
        let start = i
        i += 1
        if i < bytes.count && bytes[i] == 0x7B { // ${...}
          i += 1
          while i < bytes.count && bytes[i] != 0x7D && bytes[i] != 0x0A { i += 1 }
          if i < bytes.count && bytes[i] == 0x7D { i += 1 }
          builder.emit(.property, start: start, end: i)
        } else if i < bytes.count && (isASCIIAlpha(bytes[i]) || bytes[i] == 0x5F) {
          while i < bytes.count && (isASCIIAlpha(bytes[i]) || isASCIIDigit(bytes[i])
            || bytes[i] == 0x5F)
          {
            i += 1
          }
          builder.emit(.property, start: start, end: i)
        } else {
          builder.emit(.operatorOrPunctuation, start: start, end: i)
        }
      } else if isASCIIDigit(b) {
        let end = skipNumber(bytes, from: i)
        builder.emit(.number, start: i, end: end)
        i = end
      } else if isASCIIAlpha(b) || b == 0x5F {
        let start = i
        while i < bytes.count && (isASCIIAlpha(bytes[i]) || isASCIIDigit(bytes[i])
          || bytes[i] == 0x5F || bytes[i] == 0x2D)
        {
          i += 1
        }
        let token = word(bytes, start, i)
        builder.emit(shellKeywords.contains(token) ? .keyword : .plain, start: start, end: i)
      } else if isOperatorOrPunctuation(b) {
        builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
        i += 1
      } else {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
      }
    }
  }

  // MARK: - SQL Scanner

  private static let sqlKeywords: Set<String> = [
    "select", "from", "where", "join", "inner", "left", "right", "full", "outer", "cross",
    "on", "as", "and", "or", "not", "in", "is", "null", "like", "ilike", "between",
    "exists", "group", "by", "having", "order", "asc", "desc", "limit", "offset", "insert",
    "into", "values", "update", "set", "delete", "create", "table", "index", "view",
    "alter", "drop", "add", "column", "primary", "key", "foreign", "references", "unique",
    "default", "check", "with", "union", "all", "distinct", "case", "when", "then", "else",
    "end", "true", "false", "count", "sum", "avg", "min", "max", "coalesce", "cast",
  ]

  private static func scanSQL(_ bytes: [UInt8], into builder: inout TokenBuilder) {
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if b == 0x2D && i + 1 < bytes.count && bytes[i + 1] == 0x2D {
        let end = skipLineComment(bytes, from: i)
        builder.emit(.comment, start: i, end: end)
        i = end
      } else if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
        let end = skipBlockComment(bytes, from: i, nested: false)
        builder.emit(.comment, start: i, end: end)
        i = end
      } else if b == 0x27 {
        let end = skipQuotedString(
          bytes, from: i, quote: 0x27, allowBackslashEscape: false, allowDoubledQuote: true)
        builder.emit(.string, start: i, end: end)
        i = end
      } else if b == 0x22 {
        let end = skipQuotedString(
          bytes, from: i, quote: 0x22, allowBackslashEscape: false, allowDoubledQuote: true)
        builder.emit(.property, start: i, end: end)
        i = end
      } else if isASCIIDigit(b) {
        let end = skipNumber(bytes, from: i)
        builder.emit(.number, start: i, end: end)
        i = end
      } else if isASCIIAlpha(b) || b == 0x5F {
        let start = i
        while i < bytes.count && (isASCIIAlpha(bytes[i]) || isASCIIDigit(bytes[i])
          || bytes[i] == 0x5F)
        {
          i += 1
        }
        let lower = word(bytes, start, i).lowercased()
        let kind: ClipboardCodeTokenKind
        if sqlKeywords.contains(lower) {
          kind = .keyword
        } else if start > 0 && bytes[start - 1] == 0x2E {
          kind = .property
        } else {
          kind = .plain
        }
        builder.emit(kind, start: start, end: i)
      } else if isOperatorOrPunctuation(b) {
        builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
        i += 1
      } else {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
      }
    }
  }

  // MARK: - YAML Scanner

  private static let yamlKeywords: Set<String> = [
    "true", "false", "null", "yes", "no", "on", "off",
  ]

  private static func scanYAML(_ bytes: [UInt8], into builder: inout TokenBuilder) {
    var i = 0
    var atKeyPosition = true
    while i < bytes.count {
      let b = bytes[i]
      if b == 0x0A {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
        atKeyPosition = true
      } else if isHorizontalWhitespace(b) || b == 0x0D {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
      } else if b == 0x23 && (i == 0 || isWhitespace(bytes[i - 1])) {
        let end = skipLineComment(bytes, from: i)
        builder.emit(.comment, start: i, end: end)
        i = end
      } else if b == 0x22 {
        let end = skipQuotedString(bytes, from: i, quote: 0x22, allowBackslashEscape: true)
        builder.emit(.string, start: i, end: end)
        i = end
        atKeyPosition = false
      } else if b == 0x27 {
        let end = skipQuotedString(
          bytes, from: i, quote: 0x27, allowBackslashEscape: false, allowDoubledQuote: true)
        builder.emit(.string, start: i, end: end)
        i = end
        atKeyPosition = false
      } else if atKeyPosition && b == 0x2D && i + 1 < bytes.count && isWhitespace(bytes[i + 1]) {
        builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
        i += 1
      } else if atKeyPosition && (isASCIIAlpha(b) || b == 0x5F) {
        let start = i
        while i < bytes.count && (isASCIIAlpha(bytes[i]) || isASCIIDigit(bytes[i])
          || bytes[i] == 0x5F || bytes[i] == 0x2D || bytes[i] == 0x2E)
        {
          i += 1
        }
        let after = nextNonHorizontalSpace(bytes, from: i)
        if after < bytes.count && bytes[after] == 0x3A {
          builder.emit(.property, start: start, end: i)
          atKeyPosition = false
        } else {
          let token = word(bytes, start, i).lowercased()
          builder.emit(yamlKeywords.contains(token) ? .keyword : .plain, start: start, end: i)
          atKeyPosition = false
        }
      } else if isASCIIDigit(b)
        || (b == 0x2D && i + 1 < bytes.count && isASCIIDigit(bytes[i + 1]))
      {
        let start = i
        if b == 0x2D { i += 1 }
        let end = skipNumber(bytes, from: i)
        builder.emit(.number, start: start, end: end)
        i = end
        atKeyPosition = false
      } else if isASCIIAlpha(b) {
        let start = i
        while i < bytes.count && isASCIIAlpha(bytes[i]) { i += 1 }
        let token = word(bytes, start, i).lowercased()
        builder.emit(yamlKeywords.contains(token) ? .keyword : .plain, start: start, end: i)
        atKeyPosition = false
      } else if isOperatorOrPunctuation(b) {
        builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
        i += 1
        atKeyPosition = false
      } else {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
        atKeyPosition = false
      }
    }
  }

  // MARK: - HTML / XML Scanner

  private static func scanMarkup(_ bytes: [UInt8], into builder: inout TokenBuilder) {
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if b == 0x3C { // '<'
        if i + 3 < bytes.count && bytes[i + 1] == 0x21 && bytes[i + 2] == 0x2D
          && bytes[i + 3] == 0x2D
        {
          let start = i
          i += 4
          while i < bytes.count {
            if bytes[i] == 0x2D && i + 2 < bytes.count && bytes[i + 1] == 0x2D
              && bytes[i + 2] == 0x3E
            {
              i += 3
              break
            }
            i += 1
          }
          builder.emit(.comment, start: start, end: i)
        } else if i + 1 < bytes.count && (bytes[i + 1] == 0x3F || bytes[i + 1] == 0x21) {
          let start = i
          i += 2
          while i < bytes.count && bytes[i] != 0x3E { i += 1 }
          if i < bytes.count { i += 1 }
          builder.emit(.keyword, start: start, end: i)
        } else {
          builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
          i += 1
          if i < bytes.count && bytes[i] == 0x2F {
            builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
            i += 1
          }
          if i < bytes.count && (isASCIIAlpha(bytes[i]) || bytes[i] == 0x5F) {
            let start = i
            while i < bytes.count && (isASCIIAlpha(bytes[i]) || isASCIIDigit(bytes[i])
              || bytes[i] == 0x5F || bytes[i] == 0x2D || bytes[i] == 0x3A)
            {
              i += 1
            }
            builder.emit(.typeName, start: start, end: i)
          }
          while i < bytes.count && bytes[i] != 0x3E {
            let tb = bytes[i]
            if tb == 0x22 {
              let end = skipQuotedString(bytes, from: i, quote: 0x22, allowBackslashEscape: false)
              builder.emit(.string, start: i, end: end)
              i = end
            } else if tb == 0x27 {
              let end = skipQuotedString(bytes, from: i, quote: 0x27, allowBackslashEscape: false)
              builder.emit(.string, start: i, end: end)
              i = end
            } else if isASCIIAlpha(tb) || tb == 0x5F {
              let start = i
              while i < bytes.count && (isASCIIAlpha(bytes[i]) || isASCIIDigit(bytes[i])
                || bytes[i] == 0x5F || bytes[i] == 0x2D || bytes[i] == 0x3A)
              {
                i += 1
              }
              builder.emit(.property, start: start, end: i)
            } else if tb == 0x2F || tb == 0x3D {
              builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
              i += 1
            } else {
              builder.emit(.plain, start: i, end: i + 1)
              i += 1
            }
          }
          if i < bytes.count && bytes[i] == 0x3E {
            builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
            i += 1
          }
        }
      } else {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
      }
    }
  }

  // MARK: - Markdown Scanner

  private static func scanMarkdown(_ bytes: [UInt8], into builder: inout TokenBuilder) {
    var i = 0
    var inFence = false
    var atLineStart = true
    while i < bytes.count {
      let b = bytes[i]
      if b == 0x0A {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
        atLineStart = true
        continue
      }

      if atLineStart {
        let contentStart = nextNonHorizontalSpace(bytes, from: i)
        if contentStart > i {
          builder.emit(.plain, start: i, end: contentStart)
          i = contentStart
        }
        if i + 2 < bytes.count
          && ((bytes[i] == 0x60 && bytes[i + 1] == 0x60 && bytes[i + 2] == 0x60)
            || (bytes[i] == 0x7E && bytes[i + 1] == 0x7E && bytes[i + 2] == 0x7E))
        {
          let end = skipLineComment(bytes, from: i)
          builder.emit(.operatorOrPunctuation, start: i, end: end)
          i = end
          inFence.toggle()
          atLineStart = false
          continue
        }
        if inFence {
          let end = skipLineComment(bytes, from: i)
          builder.emit(.string, start: i, end: end)
          i = end
          atLineStart = false
          continue
        }
        if i < bytes.count && bytes[i] == 0x23 {
          let hashEnd = i
          var h = hashEnd
          while h < bytes.count && bytes[h] == 0x23 && h - hashEnd < 6 { h += 1 }
          if h < bytes.count && bytes[h] == 0x20 {
            let end = skipLineComment(bytes, from: i)
            builder.emit(.keyword, start: i, end: end)
            i = end
            atLineStart = false
            continue
          }
        }
        if i < bytes.count && (bytes[i] == 0x2D || bytes[i] == 0x2A || bytes[i] == 0x3E)
          && i + 1 < bytes.count && bytes[i + 1] == 0x20
        {
          builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
          i += 1
          atLineStart = false
          continue
        }
        atLineStart = false
      }

      if inFence {
        let end = skipLineComment(bytes, from: i)
        builder.emit(.string, start: i, end: end)
        i = end
        continue
      }

      if b == 0x60 { // inline code `...`
        let start = i
        i += 1
        while i < bytes.count && bytes[i] != 0x60 && bytes[i] != 0x0A { i += 1 }
        if i < bytes.count && bytes[i] == 0x60 { i += 1 }
        builder.emit(.string, start: start, end: i)
      } else if b == 0x5D && i + 1 < bytes.count && bytes[i + 1] == 0x28 { // ](url)
        builder.emit(.operatorOrPunctuation, start: i, end: i + 2)
        i += 2
        let urlStart = i
        while i < bytes.count && bytes[i] != 0x29 && bytes[i] != 0x0A { i += 1 }
        builder.emit(.property, start: urlStart, end: i)
        if i < bytes.count && bytes[i] == 0x29 {
          builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
          i += 1
        }
      } else if b == 0x5B || b == 0x2A || b == 0x5F {
        builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
        i += 1
      } else {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
      }
    }
  }

  // MARK: - Generic Code Scanner (Swift / Python / JS / TS / Go / Rust)

  private struct LanguageConfig: Sendable {
    let keywords: Set<String>
    let slashComments: Bool
    let hashComments: Bool
    let nestedBlockComments: Bool
    let tripleDoubleQuotes: Bool
    let singleQuoteStrings: Bool
    let backtickStrings: Bool

    static let swift = LanguageConfig(
      keywords: [
        "import", "func", "let", "var", "struct", "class", "enum", "protocol", "extension",
        "actor", "init", "deinit", "return", "if", "else", "guard", "switch", "case", "default",
        "for", "in", "while", "repeat", "break", "continue", "do", "try", "catch", "throw",
        "throws", "rethrows", "async", "await", "public", "private", "internal", "fileprivate",
        "open", "static", "final", "mutating", "nonmutating", "override", "weak", "unowned",
        "some", "any", "where", "as", "is", "nil", "true", "false", "self", "Self", "super",
        "typealias", "associatedtype", "inout", "defer", "sending", "consuming", "borrowing",
      ],
      slashComments: true,
      hashComments: false,
      nestedBlockComments: true,
      tripleDoubleQuotes: true,
      singleQuoteStrings: false,
      backtickStrings: false
    )

    static let python = LanguageConfig(
      keywords: [
        "def", "class", "return", "if", "elif", "else", "for", "in", "while", "break",
        "continue", "pass", "import", "from", "as", "try", "except", "finally", "raise",
        "with", "yield", "lambda", "async", "await", "global", "nonlocal", "assert", "del",
        "and", "or", "not", "is", "None", "True", "False", "self", "cls", "match", "case",
      ],
      slashComments: false,
      hashComments: true,
      nestedBlockComments: false,
      tripleDoubleQuotes: true,
      singleQuoteStrings: true,
      backtickStrings: false
    )

    static let javascript = LanguageConfig(
      keywords: [
        "const", "let", "var", "function", "return", "if", "else", "switch", "case", "default",
        "for", "of", "in", "while", "do", "break", "continue", "try", "catch", "finally",
        "throw", "class", "extends", "super", "this", "new", "import", "export", "from",
        "async", "await", "yield", "typeof", "instanceof", "delete", "void", "null",
        "undefined", "true", "false", "static", "get", "set",
      ],
      slashComments: true,
      hashComments: false,
      nestedBlockComments: false,
      tripleDoubleQuotes: false,
      singleQuoteStrings: true,
      backtickStrings: true
    )

    static let typescript = LanguageConfig(
      keywords: [
        "const", "let", "var", "function", "return", "if", "else", "switch", "case", "default",
        "for", "of", "in", "while", "do", "break", "continue", "try", "catch", "finally",
        "throw", "class", "extends", "implements", "interface", "type", "enum", "namespace",
        "readonly", "public", "private", "protected", "abstract", "override", "as", "is",
        "keyof", "infer", "super", "this", "new", "import", "export", "from", "async", "await",
        "yield", "typeof", "instanceof", "delete", "void", "null", "undefined", "true", "false",
        "static", "get", "set", "unknown", "never", "any",
      ],
      slashComments: true,
      hashComments: false,
      nestedBlockComments: false,
      tripleDoubleQuotes: false,
      singleQuoteStrings: true,
      backtickStrings: true
    )

    static let go = LanguageConfig(
      keywords: [
        "package", "import", "func", "var", "const", "type", "struct", "interface", "map",
        "chan", "return", "if", "else", "switch", "case", "default", "for", "range", "break",
        "continue", "fallthrough", "go", "select", "defer", "true", "false", "nil", "iota",
      ],
      slashComments: true,
      hashComments: false,
      nestedBlockComments: false,
      tripleDoubleQuotes: false,
      singleQuoteStrings: true,
      backtickStrings: true
    )

    static let rust = LanguageConfig(
      keywords: [
        "fn", "let", "mut", "const", "static", "struct", "enum", "trait", "impl", "type",
        "where", "pub", "mod", "use", "crate", "super", "self", "Self", "match", "if", "else",
        "loop", "while", "for", "in", "break", "continue", "return", "async", "await", "move",
        "ref", "unsafe", "extern", "dyn", "as", "true", "false",
      ],
      slashComments: true,
      hashComments: false,
      nestedBlockComments: true,
      tripleDoubleQuotes: false,
      singleQuoteStrings: false,
      backtickStrings: false
    )
  }

  private static func scanGenericCode(
    _ bytes: [UInt8], config: LanguageConfig, into builder: inout TokenBuilder
  ) {
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if config.slashComments && b == 0x2F && i + 1 < bytes.count {
        if bytes[i + 1] == 0x2F {
          let end = skipLineComment(bytes, from: i)
          builder.emit(.comment, start: i, end: end)
          i = end
          continue
        }
        if bytes[i + 1] == 0x2A {
          let end = skipBlockComment(bytes, from: i, nested: config.nestedBlockComments)
          builder.emit(.comment, start: i, end: end)
          i = end
          continue
        }
      }
      if config.hashComments && b == 0x23 {
        let end = skipLineComment(bytes, from: i)
        builder.emit(.comment, start: i, end: end)
        i = end
        continue
      }
      if config.tripleDoubleQuotes && b == 0x22 && i + 2 < bytes.count && bytes[i + 1] == 0x22
        && bytes[i + 2] == 0x22
      {
        let end = skipTripleQuotedString(bytes, from: i, quote: 0x22)
        builder.emit(.string, start: i, end: end)
        i = end
        continue
      }
      if b == 0x22 {
        let end = skipQuotedString(bytes, from: i, quote: 0x22, allowBackslashEscape: true)
        builder.emit(.string, start: i, end: end)
        i = end
      } else if config.singleQuoteStrings && b == 0x27 {
        let end = skipQuotedString(bytes, from: i, quote: 0x27, allowBackslashEscape: true)
        builder.emit(.string, start: i, end: end)
        i = end
      } else if config.backtickStrings && b == 0x60 {
        let end = skipQuotedString(bytes, from: i, quote: 0x60, allowBackslashEscape: true)
        builder.emit(.string, start: i, end: end)
        i = end
      } else if isASCIIDigit(b) {
        let end = skipNumber(bytes, from: i)
        builder.emit(.number, start: i, end: end)
        i = end
      } else if isIdentStart(b) {
        let start = i
        i += 1
        while i < bytes.count && isIdentContinue(bytes[i]) { i += 1 }
        let token = word(bytes, start, i)
        let kind: ClipboardCodeTokenKind
        if config.keywords.contains(token) {
          kind = .keyword
        } else if start > 0 && bytes[start - 1] == 0x2E {
          kind = .property
        } else if isASCIIUpper(b) {
          kind = .typeName
        } else {
          kind = .plain
        }
        builder.emit(kind, start: start, end: i)
      } else if isOperatorOrPunctuation(b) {
        builder.emit(.operatorOrPunctuation, start: i, end: i + 1)
        i += 1
      } else {
        builder.emit(.plain, start: i, end: i + 1)
        i += 1
      }
    }
  }
}
