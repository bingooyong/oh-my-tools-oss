import Foundation

public struct PetBubbleContent: Equatable, Sendable { public let tag: String; public let text: String; public let navigationHint: String; public let target: PetNavigationTarget; public let severity: PetBubbleSeverity; public let autoShow: Bool; public init(tag: String,text: String,navigationHint: String,target: PetNavigationTarget,severity: PetBubbleSeverity,autoShow: Bool = true) { self.tag=tag; self.text=text; self.navigationHint=navigationHint; self.target=target; self.severity=severity; self.autoShow=autoShow } }
public enum PetBubbleCatalog {
  public static let working = PetBubbleContent(tag:"working",text:"正在处理任务",navigationHint:"单击前往服务面板",target:.services,severity:.info)
  public static func serviceHealth(unhealthyCount: Int) -> PetBubbleContent { PetBubbleContent(tag:"service-health", text:"有 \(max(0, unhealthyCount)) 项服务异常", navigationHint:"单击查看服务状态", target:.services, severity:.error) }
  public static func portStatus(conflictCount: Int) -> PetBubbleContent { PetBubbleContent(tag:"port-status", text:"发现 \(max(0, conflictCount)) 个端口冲突", navigationHint:"单击查看端口状态", target:.ports, severity:.warning) }
  public static func needsApproval(count: Int) -> PetBubbleContent { PetBubbleContent(tag:"needs-approval", text:"有 \(max(0, count)) 项操作待确认（请在面板核验）", navigationHint:"单击前往确认面板", target:.services, severity:.warning) }
  public static func secretBlocked(ruleID: String, count: Int) -> PetBubbleContent { let label=ruleLabel(ruleID); return PetBubbleContent(tag:"secret-blocked", text:"已拦截 \(label)（\(max(1,count)) 次）", navigationHint:"单击查看剪贴板安全详情", target:.clipboard, severity:.error) }
  public static func sanitizeDisplayLabel(_ value: String) -> String { var result=""; result.reserveCapacity(min(60,value.count)); var scalars=value.unicodeScalars.makeIterator(); while let scalar=scalars.next() { let v=scalar.value; if v < 0x20 || (0x7f...0x9f).contains(v) || (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v) || v == 0x200E || v == 0x200F { continue }; result.unicodeScalars.append(scalar); if result.count >= 60 { break } }; return result }
  private static func ruleLabel(_ id: String) -> String { switch id { case "github-token": "GitHub Token"; case "openai-key": "OpenAI 密钥"; case "otpauth-qr": "2FA 二维码"; default: "敏感凭据" } }
}
