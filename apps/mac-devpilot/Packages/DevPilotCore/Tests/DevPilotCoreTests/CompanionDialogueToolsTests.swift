import Foundation
import Testing

@testable import DevPilotCore

struct CompanionDialogueToolsTests {
  @Test func localInstructionsRemainWholeInTheGuardedPrompt() throws {
    let name = "甲乙丙丁戊己庚辛壬癸子丑"
    let question = "现在出发还能赶上吗"
    let facts = "杭州明天有小雨，气温8到12度。最高降水概率80%。"
    for step in [CompanionDialogueStep.respond, .explain(observation: facts)] {
      let prompt = try step.localInstruction(name: name)
      #expect(prompt.utf8.count <= 420)
      let data = try CompanionPromptPacker.pack(
        persona: "本机测试", user: question, memories: [], history: ["上轮", "车站"],
        model: "fixture", moodSnapshot: prompt)
      let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      let messages = try #require(body["messages"] as? [[String: String]])
      #expect(messages[0]["content"]?.contains(prompt) == true)
      #expect(messages.dropFirst().compactMap { $0["content"] } == ["上轮", "车站", question])
      #expect(prompt.contains("[[weather|") || prompt.contains(facts))
    }
    #expect(throws: GatewayChatError.requestTooLarge) {
      try CompanionDialogueStep.explain(observation: String(repeating: "云", count: 160))
        .localInstruction(name: name)
    }
  }

  @Test func boundedTools() throws {
    #expect(CompanionDialogueTool.parse("  [[weather|北京|1]]\n") == .weather(city: "北京", day: 1))
    #expect(CompanionDialogueTool.parse("[[weather|南京|后天]]") == .weather(city: "南京", day: 2))
    #expect(CompanionDialogueTool.parse("[[weather|杭州|明天]]") == .weather(city: "杭州", day: 1))
    #expect(CompanionDialogueTool.parse("[[weather|?|0]]") == .weather(city: nil, day: 0))
    #expect(CompanionDialogueTool.parse("[[clock|Asia/Tokyo]]") == .clock(zone: "Asia/Tokyo"))
    #expect(CompanionDialogueTool.parse("今天有空吗？") == nil)
    #expect(
      CompanionDialogueTool.clockObservation(
        zone: "Asia/Tokyo", now: Date(timeIntervalSince1970: 0))?.contains("09时00分") == true)
    for proposal in [
      "[[weather|上海|3]]", "[[weather|未知|0]]", "[[weather|北京|-1]]",
      "预计下雨，[[weather|北京|明天]]", "[[weather|北京|1]]另有说明", "[[open|file]]", "[[clock|bad]]",
      "[[clock|local]][[clock|local]]",
    ] {
      #expect(CompanionDialogueTool.parse(proposal) == .invalid)
    }
    var weather = WeatherDialogue()
    guard case .say(let notice) = weather.propose(city: "杭州", day: 1) else {
      Issue.record("model cannot authorize the request")
      return
    }
    #expect(notice.contains("杭州") && notice.contains("Open-Meteo"))
    guard case .fetch(let query) = weather.next("可以", name: "小智") else {
      Issue.record("approval not honored")
      return
    }
    #expect(query.day == 1 && query.cityName == "杭州")
  }

  @Test func toolPromptAndEvidencePassExistingGate() throws {
    for step in [CompanionDialogueStep.respond, .explain(observation: "杭州明天有小雨，气温8到12度。")] {
      let data = try CompanionCloudContext.pack(
        question: "明天去杭州骑车，雨衣占地方，值得带吗",
        persona: "你叫小智", memories: [], history: [], model: "fixture", step: step)
      #expect(CompanionCloudContext.validBody(data, model: "fixture"))
      #expect(String(decoding: data, as: UTF8.self).contains("小智"))
    }
    #expect(throws: GatewayChatError.blockedSensitiveOrigin) {
      try CompanionDialogueStep.explain(observation: "test@example.invalid").instruction()
    }
  }

  private actor Transcript {
    var value = ""
    func add(_ text: String) { value += text }
  }

  @Test func splitToolMarkerNeverLeaks() async {
    let transcript = Transcript()
    let tool = CompanionDialogueStream { await transcript.add($0) }
    for value in [" ", "[", "[wea", "ther|上海|1]]"] { await tool.receive(value) }
    #expect(await transcript.value.isEmpty)
    let embedded = CompanionDialogueStream { await transcript.add($0) }
    for value in ["正在查", "[", "[weather", "|南京|后天]]", "结束"] { await embedded.receive(value) }
    #expect(await transcript.value == "正在查")
    let normal = Transcript()
    let speech = CompanionDialogueStream { await normal.add($0) }
    for value in ["[", "建议]", "带雨衣"] { await speech.receive(value) }
    #expect(await normal.value == "[建议]带雨衣")
  }
}
