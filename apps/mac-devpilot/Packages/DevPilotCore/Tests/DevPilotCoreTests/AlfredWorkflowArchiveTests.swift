import Foundation
import Testing
import zlib

@testable import DevPilotCore

struct AlfredWorkflowArchiveTests {
  @Test(arguments: [false, true])
  func readsStoredXMLAndDeflatedBinaryPlist(binary: Bool) throws {
    let archiveBytes = zip(
      [
        Member("assets/"),
        Member("assets/example.txt", Data("inert resource".utf8)),
        Member("info.plist", try plist(binary: binary), method: binary ? 8 : 0),
      ], reverseDirectory: true, comment: "workflow archive")
    let archive = try AlfredWorkflowArchive.read(archiveBytes)
    #expect(archive.digest.count == 64)
    #expect(archive.name == "Synthetic Workflow")
    #expect(archive.bundleID == "test.devpilot.synthetic")
    #expect(archive.version == "1.2")
    #expect(archive.createdBy == "Example Author")
    #expect(archive.website == "https://example.test/workflow")
    #expect(archive.nodes.map(\.keyword) == ["encode term", nil, "encode"])
    let input = try #require(archive.nodes.first)
    #expect(input.id == "keyword")
    #expect(input.version == 2)
    #expect(input.title == "Encode input")
    #expect(input.subtitle == "A multiword keyword")
    #expect(input.argumentType == 0)
    #expect(input.withSpace)
    #expect(input.x == -12.5)
    #expect(input.y == 42)
    #expect(archive.nodes[1].type == "alfred.workflow.action.future")
    #expect(archive.nodes[1].x == 0)
    #expect(archive.edges.map(\.destination) == ["future", "keyword", "missing"])
    #expect(archive.edges[0].modifiers == 1_048_576)
    #expect(!archive.edges[0].conditional)
    #expect(archive.edges[0].modifierSubtext == "Modifier label")
    #expect(archive.edges[0].closesAlfred == true)
    #expect(archive.edges[1].conditional)
    #expect(archive.edges[2].conditional)
    #expect(archive.variables == ["sample": "42"])
    let encoded = try JSONEncoder().encode(archive)
    #expect(try JSONDecoder().decode(AlfredWorkflowArchive.self, from: encoded) == archive)
    #expect(!String(decoding: encoded, as: UTF8.self).contains("inert script marker"))
  }

  @Test func legacyBundleIDIsConsistentAcrossRepacking() throws {
    let first = try AlfredWorkflowArchive.read(
      zip([Member("info.plist", try plist(bundleID: nil))]))
    let second = try AlfredWorkflowArchive.read(
      zip(
        [
          Member("info.plist", try plist(binary: true, bundleID: " ", version: "2"), method: 8),
          Member("other.txt", Data("inert change".utf8)),
        ]))
    #expect(first.digest != second.digest)
    #expect(first.bundleID == second.bundleID)
    #expect(first.bundleID.hasPrefix("alfred.legacy."))
  }

  @Test(arguments: [false, true])
  func readsConfirmedInlineScriptLanguagesWithoutChangingSource(binary: Bool) throws {
    let languages: [(Int, WorkflowScript.Language)] = [
      (0, .bash), (5, .zsh), (9, .python3), (11, .zsh),
    ]
    let source = "  # synthetic source: é\n\n"
    let objects = languages.map { id, _ in
      [
        "uid": "script-\(id)", "type": "alfred.workflow.action.script",
        "config": [
          "type": id, "scriptargtype": 1, "concurrently": id == 5, "scriptfile": "",
          "script": source,
        ],
      ] as [String: Any]
    }
    let archive = try scriptArchive(objects: objects, binary: binary)
    for (node, language) in Swift.zip(archive.nodes, languages) {
      #expect(node.scriptLanguageID == language.0)
      #expect(node.scriptArgumentID == 1)
      #expect(node.scriptIsConcurrent == (language.0 == 5))
      #expect(node.scriptFile == "")
      #expect(node.rawScript == source)
      #expect(
        node.inlineScript == WorkflowScript(language: language.1, input: .argv, source: source))
    }
    let encoded = try JSONEncoder().encode(archive)
    #expect(try JSONDecoder().decode(AlfredWorkflowArchive.self, from: encoded) == archive)
  }

  @Test func keepsUnsupportedRunScriptSourceForReview() throws {
    let marker = "# synthetic source\n"
    let configs: [[String: Any]] = [
      ["type": 99, "scriptargtype": 1, "script": marker],
      ["type": 3, "scriptargtype": 1, "script": marker],  // Legacy Python.
      ["type": 8, "scriptargtype": 1, "script": marker],  // External Script.
      ["type": 0, "scriptargtype": 1, "scriptfile": "missing.sh", "script": marker],
      ["type": 0, "scriptargtype": 0, "script": marker],
      ["type": 0, "scriptargtype": 17, "script": marker],
      ["type": 0, "scriptargtype": 1, "script": "# {query}\u{0301}\n"],
      ["type": 0, "scriptargtype": 1, "script": " \n"],
      ["type": 0, "scriptargtype": 1, "script": "# \0\n"],
      [
        "type": 0, "scriptargtype": 1,
        "script": String(repeating: "#", count: WorkflowLimits.maxScriptBytes + 1),
      ],
      ["type": 0, "script": marker],
      ["scriptargtype": 1, "script": marker],
      ["type": 0, "scriptargtype": 1],
    ]
    let objects = configs.enumerated().map { index, config in
      ["uid": "script-\(index)", "type": "alfred.workflow.action.script", "config": config]
    }
    let archive = try scriptArchive(objects: objects, binary: true)
    for (node, config) in Swift.zip(archive.nodes, configs) {
      #expect(node.inlineScript == nil)
      #expect(node.rawScript == (config["script"] as? String))
      #expect(node.scriptLanguageID == (config["type"] as? Int))
      #expect(node.scriptArgumentID == (config["scriptargtype"] as? Int))
      #expect(node.scriptFile == (config["scriptfile"] as? String))
      #expect(node.scriptIsConcurrent == nil)
    }
  }

  @Test func invalidSourceOnlyBlocksItsOwnEntryAfterSaving() async throws {
    let sources = [
      "printf '%s' \"$1\"", "# invalid\0source",
      String(repeating: "#", count: WorkflowLimits.maxScriptBytes + 1),
    ]
    var objects: [[String: Any]] = []
    var connections: [String: [[String: String]]] = [:]
    for (index, source) in sources.enumerated() {
      let keyword = "entry\(index)"
      let action = "script\(index)"
      objects.append([
        "uid": keyword, "type": "alfred.workflow.input.keyword",
        "config": ["keyword": keyword, "argumenttype": 0],
      ])
      objects.append([
        "uid": action, "type": "alfred.workflow.action.script",
        "config": ["type": 0, "scriptargtype": 1, "script": source],
      ])
      connections[keyword] = [["destinationuid": action]]
    }
    let archive = try scriptArchive(objects: objects, binary: true, connections: connections)
    let document = try WorkflowDocument.importAlfred(archive)
    let saved = try WorkflowDocumentStore.exportNative(document)
    let reopened = try WorkflowDocumentStore.importNative(saved)
    let blocked = reopened.nodes.filter { $0.kind == .unsupported }
    #expect(Set(blocked.map(\.id)) == ["script1", "script2"])
    #expect(blocked.allSatisfy { $0.editableScript == nil })
    let entries = reopened.compiledEntries()
    #expect(entries.count == 3)
    #expect(entries.filter(\.isRunnable).map(\.trigger.keyword) == ["entry0"])
    let manifest = try #require(entries.first(where: \.isRunnable)?.manifest)
    let runtime = WorkflowRuntime()
    try await runtime.approve(
      manifest, reviewedDigest: manifest.stableDigest,
      approvedNodeIDs: Set(manifest.nodes.map(\.id)), permissions: manifest.permissions)
    let input = "  测试 '$HOME'\n"
    #expect(try await runtime.run(manifest, input: input).output == input)
  }

  @Test func ignoresScriptMetadataOnEveryOtherObjectType() throws {
    let objects: [[String: Any]] = [
      "alfred.workflow.input.scriptfilter", "alfred.workflow.action.terminalcommand",
      "alfred.workflow.action.future",
    ].map { type in
      [
        "uid": type, "type": type,
        "config": [
          "type": 0, "scriptargtype": 1, "concurrently": true, "scriptfile": "",
          "script": "# ignored",
        ],
      ]
    }
    let archive = try scriptArchive(objects: objects, binary: false)
    for node in archive.nodes {
      #expect(node.inlineScript == nil)
      #expect(node.rawScript == nil)
      #expect(node.scriptLanguageID == nil)
      #expect(node.scriptArgumentID == nil)
      #expect(node.scriptFile == nil)
      #expect(node.scriptIsConcurrent == nil)
    }
  }

  @Test(arguments: [Descriptor.unsigned, .signed])
  func supportsBothDataDescriptorForms(descriptor: Descriptor) throws {
    let bytes = zip([Member("info.plist", try plist(), method: 8, descriptor: descriptor)])
    #expect(try AlfredWorkflowArchive.read(bytes).name == "Synthetic Workflow")
  }

  @Test(arguments: [
    "/absolute", "/\u{301}absolute", "../parent", "icons/../\u{301}x", "icons//x",
    "C:/file", "dir\\file", "a\0b", "pad./x",
  ])
  func rejectsUnsafeMemberPaths(path: String) throws {
    let bytes = zip([Member("info.plist", try plist()), Member(path)])
    #expect(throws: AlfredWorkflowArchiveError.unsafePath) { try AlfredWorkflowArchive.read(bytes) }
  }

  @Test func rejectsDuplicateFilesAndFileDirectoryCollisions() throws {
    let info = Member("info.plist", try plist())
    for paths in [
      ["info.plist"], ["INFO.PLIST"], ["info.plist/"], ["info.plist/nested"],
      ["nested/file", "NESTED"], ["nested/\u{301}file", "NESTED"], ["canapé", "canape\u{301}"],
    ] {
      let bytes = zip([info] + paths.map { Member($0) })
      #expect(throws: AlfredWorkflowArchiveError.duplicatePath) {
        try AlfredWorkflowArchive.read(bytes)
      }
    }
  }

  @Test func rejectsLinksUnsupportedMethodsAndEncryption() throws {
    let info = Member("info.plist", try plist())
    for member in [
      Member("link", Data("info.plist".utf8), attributes: 0xa1ff_0000),
      Member("constant-name-link", centralExtra: Data([0x6e, 0x75, 0, 0])),
      Member("legacy-link", localExtra: Data([0x0d, 0, 0, 0])),
      Member("reparse", attributes: 0x0400),
      Member("unknown-method", method: 93),
      Member("encrypted", flags: 1),
    ] {
      #expect(throws: AlfredWorkflowArchiveError.unsupportedZIP) {
        try AlfredWorkflowArchive.read(zip([info, member]))
      }
    }
  }

  @Test func rejectsInconsistentZIPRecords() throws {
    let info = try plist()
    let valid = zip([Member("info.plist", info)])
    let centralOffset = 30 + "info.plist".utf8.count + info.count
    var badOffset = valid
    badOffset.replaceSubrange(
      (centralOffset + 42)..<(centralOffset + 46), with: [0xff, 0xff, 0xff, 0xff])
    var badDescriptor = zip([Member("info.plist", info, descriptor: .signed)])
    badDescriptor[centralOffset + 4] ^= 1
    let brokenArchives: [Data] = [
      Data(valid.dropLast()), badOffset, badDescriptor,
      zip([Member("info.plist", info, localPath: "else.plist")]),
      zip([Member("info.plist", info, localExtra: Data([0x55, 0x54, 2, 0, 1]))]),
    ]
    for bytes in brokenArchives {
      #expect(throws: AlfredWorkflowArchiveError.invalidZIP) {
        try AlfredWorkflowArchive.read(bytes)
      }
    }
  }

  @Test func verifiesExactDeflateLengthAndCRC() throws {
    let info = try plist()
    for member in [
      Member("info.plist", info, checksum: 123),
      Member("info.plist", info, method: 8, expandedSize: info.count - 1),
      Member("info.plist", info, method: 8, expandedSize: info.count + 1),
      Member("info.plist", info, method: 8, compressed: Data([0xff, 0xff])),
      Member("info.plist", info, method: 8, compressed: rawDeflate(info) + Data([0])),
    ] {
      #expect(throws: AlfredWorkflowArchiveError.corruptInfoPlist) {
        try AlfredWorkflowArchive.read(zip([member]))
      }
    }
  }

  @Test func enforcesArchiveMemberAndPlistLimits() throws {
    #expect(throws: AlfredWorkflowArchiveError.archiveTooLarge) {
      try AlfredWorkflowArchive.read(Data(count: AlfredWorkflowArchive.maximumArchiveBytes + 1))
    }
    let info = try plist()
    let member = Member("info.plist", info, method: 8, expandedSize: 2 * 1024 * 1024 + 1)
    #expect(throws: AlfredWorkflowArchiveError.archiveLimitsExceeded) {
      try AlfredWorkflowArchive.read(zip([member]))
    }
    let members = (0...2_048).map { Member("entry-\($0)") }
    #expect(throws: AlfredWorkflowArchiveError.archiveLimitsExceeded) {
      try AlfredWorkflowArchive.read(zip(members))
    }
    let tooLargeTogether = (1...3).map {
      Member("large-\($0)", method: 8, expandedSize: 64 * 1024 * 1024, compressed: Data([1]))
    }
    #expect(throws: AlfredWorkflowArchiveError.archiveLimitsExceeded) {
      try AlfredWorkflowArchive.read(zip([Member("info.plist", info)] + tooLargeTogether))
    }
  }

  @Test func requiresRootPlistAndWellFormedMetadata() throws {
    let info = try plist()
    for name in ["workflow/info.plist", "Info.plist", "info.plist/"] {
      let bytes = zip([Member(name, name.hasSuffix("/") ? Data() : info)])
      #expect(throws: AlfredWorkflowArchiveError.missingInfoPlist) {
        try AlfredWorkflowArchive.read(bytes)
      }
    }
    let malformed = Data("<plist><dict><key>name</key></dict></plist>".utf8)
    let duplicate = try plist(duplicateObjectID: true)
    for data in [Data(), malformed, duplicate, Data("{ name = x; objects = (); }".utf8)] {
      #expect(throws: AlfredWorkflowArchiveError.invalidWorkflowMetadata) {
        try AlfredWorkflowArchive.read(zip([Member("info.plist", data)]))
      }
    }
  }

  @Test func acceptsUTF16XMLAndRejectsDTDOverridesAndDeepTrees() throws {
    let xml = try #require(String(data: try plist(), encoding: .utf8))
      .replacingOccurrences(of: "encoding=\"UTF-8\"", with: "encoding=\"UTF-16\"")
    let utf16 = try #require(xml.data(using: .utf16))
    #expect(
      try AlfredWorkflowArchive.read(zip([Member("info.plist", utf16)])).name
        == "Synthetic Workflow")
    let nonstandardDTD = """
      <!DOCTYPE plist SYSTEM "https://example.test/other.dtd">
      <plist><dict><key>name</key><string>Example</string><key>objects</key><array/></dict></plist>
      """
    #expect(throws: AlfredWorkflowArchiveError.invalidWorkflowMetadata) {
      try AlfredWorkflowArchive.read(zip([Member("info.plist", Data(nonstandardDTD.utf8))]))
    }
    let nested =
      "<plist>" + String(repeating: "<array>", count: 70)
      + String(repeating: "</array>", count: 70) + "</plist>"
    #expect(throws: AlfredWorkflowArchiveError.archiveLimitsExceeded) {
      try AlfredWorkflowArchive.read(zip([Member("info.plist", Data(nested.utf8))]))
    }
  }

  @Test func rejectsRecursiveBinaryPlist() {
    let recursive = binaryPlist(objects: [[0xa1, 0]])
    #expect(throws: AlfredWorkflowArchiveError.invalidWorkflowMetadata) {
      try AlfredWorkflowArchive.read(zip([Member("info.plist", recursive)]))
    }
  }

  @Test(arguments: [
    [UInt8(0x13), 0],  // Truncated 8-byte integer.
    [0x23, 0],  // Truncated double.
    [0x33, 0],  // Truncated date.
    [0x82, 0],  // Truncated UID.
    [0x43, 0],  // Data extends into the next object.
    [0x53, 0x41],  // ASCII string extends into the next object.
    [0x62, 0, 0x41],  // Two UTF-16 code units need four bytes.
    [0x5f, 0x11, 0x01],  // Truncated extended-length integer.
    [0x4f, 0x08],  // Extended length must be an integer.
    [0x4f, 0x13] + Array(repeating: 0xff, count: 8),  // Count exceeds the available span.
    [0x90],  // Unassigned object marker.
  ])
  func rejectsBinaryScalarsThatDoNotFitTheirObjectSpan(scalar: [UInt8]) throws {
    let binary = binaryPlist(objects: [
      [0xd3, 1, 2, 3, 4, 5, 6],
      [0x54] + Array("name".utf8),
      [0x57] + Array("objects".utf8),
      [0x55] + Array("extra".utf8),
      [0x54] + Array("Demo".utf8),
      [0xa0],
      scalar,
      [0x59] + Array("following".utf8),
    ])
    #expect(throws: AlfredWorkflowArchiveError.invalidWorkflowMetadata) {
      try AlfredWorkflowArchive.read(zip([Member("info.plist", binary)]))
    }
  }

  @Test func acceptsWellFormedBinaryScalarsWithExtendedLengths() throws {
    let metadata: [String: Any] = [
      "name": String(repeating: "長", count: 20), "objects": [String](),
      "extra": [
        true, Date(timeIntervalSinceReferenceDate: 42), 1.25, NSNumber(value: UInt64.max),
        Data(repeating: 0xa5, count: 512), String(repeating: "a", count: 512),
      ],
    ]
    let binary = try PropertyListSerialization.data(
      fromPropertyList: metadata, format: .binary, options: 0)
    let archive = try AlfredWorkflowArchive.read(zip([Member("info.plist", binary, method: 8)]))
    #expect(archive.name == String(repeating: "長", count: 20))
  }

  private func binaryPlist(objects: [[UInt8]]) -> Data {
    var data = Data("bplist00".utf8)
    var offsets: [UInt8] = []
    for object in objects {
      offsets.append(UInt8(data.count))
      data.append(contentsOf: object)
    }
    let tableOffset = data.count
    data.append(contentsOf: offsets)
    // The trailer uses one-byte object offsets and references, with object zero as the root.
    data.append(contentsOf: [0, 0, 0, 0, 0, 0, 1, 1])
    data.le(UInt64(objects.count).byteSwapped)
    data.le(UInt64(0))
    data.le(UInt64(tableOffset).byteSwapped)
    return data
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["DEVPILOT_ALFRED_FIXTURE_DIR"] != nil))
  func readsThreePublishedWorkflows() throws {
    let directory = try #require(ProcessInfo.processInfo.environment["DEVPILOT_ALFRED_FIXTURE_DIR"])
    let fixtures = [
      (
        slug: "base64", name: "Base64", nodes: 10, edges: 8,
        digest: "7e320bffdba58acd8bb2166fbb0330827b4ce15d4e78ab76f27a69ab65f72fa3",
        keywords: ["decode", "decode term", "encode", "encode term"], argument: 0
      ),
      (
        slug: "uuid", name: "UUID Generator", nodes: 2, edges: 1,
        digest: "84d9ca4a9d8f015a129e6f500581f39cf36be892d7e2a6ba04338c96ac4352d4",
        keywords: ["uuid"], argument: 1
      ),
      (
        slug: "password", name: "Password Generator", nodes: 3, edges: 2,
        digest: "2a09f74ed21b1334c1a5ba987b38bf32c07383ad83b0b37a12880c4358a0a359",
        keywords: ["pw"], argument: 1
      ),
    ]
    for fixture in fixtures {
      let file = URL(fileURLWithPath: directory, isDirectory: true)
        .appendingPathComponent("macdevpilot-alfred-\(fixture.slug)-8a63.alfredworkflow")
      let archive = try AlfredWorkflowArchive.read(Data(contentsOf: file))
      #expect(archive.digest == fixture.digest)
      #expect(archive.name == fixture.name)
      #expect(archive.nodes.count == fixture.nodes)
      #expect(archive.edges.count == fixture.edges)
      let inputs = archive.nodes.filter { $0.keyword != nil }
      #expect(inputs.compactMap(\.keyword).sorted() == fixture.keywords)
      #expect(inputs.allSatisfy { $0.argumentType == fixture.argument && $0.withSpace })
      let ids = Set(archive.nodes.map(\.id))
      #expect(
        archive.edges.allSatisfy {
          ids.contains($0.source) && ids.contains($0.destination) && !$0.conditional
        })
      #expect(archive.nodes.contains { $0.x != 0 && $0.y != 0 })
      if fixture.slug == "base64" {
        #expect(archive.bundleID.hasPrefix("alfred.legacy."))
        #expect(
          archive.nodes.filter { $0.type == "alfred.workflow.action.terminalcommand" }.count == 2)
        let scripts = archive.nodes.filter { $0.type == "alfred.workflow.action.script" }
        #expect(scripts.count == 2)
        for script in scripts {
          #expect(script.scriptLanguageID == 0)
          #expect(script.scriptArgumentID == 0)
          #expect(script.scriptIsConcurrent == false)
          #expect(script.scriptFile == "")
          #expect(script.rawScript?.contains("{query}") == true)
          #expect(script.inlineScript == nil)
        }
        for input in inputs {
          let edge = try #require(archive.edges.first { $0.source == input.id })
          let action = try #require(archive.nodes.first { $0.id == edge.destination })
          let terminal = try #require(input.keyword).hasSuffix(" term")
          #expect(
            action.type
              == (terminal
                ? "alfred.workflow.action.terminalcommand" : "alfred.workflow.action.script"))
        }
      } else {
        let input = try #require(inputs.first)
        #expect(input.type == "alfred.workflow.input.scriptfilter")
        let outputs = archive.edges.filter { $0.source == input.id }.compactMap { edge in
          archive.nodes.first { $0.id == edge.destination }?.type
        }
        #expect(outputs.contains("alfred.workflow.output.clipboard"))
        if fixture.slug == "password" {
          #expect(archive.bundleID == "com.epilande.password-generator")
          #expect(
            Set(archive.variables.keys) == ["defaultLength", "digits", "letters", "punctuation"])
          let clipboard = try #require(
            archive.nodes.first { $0.type == "alfred.workflow.output.clipboard" })
          let notification = try #require(
            archive.nodes.first { $0.type == "alfred.workflow.output.notification" })
          #expect(
            archive.edges.contains {
              $0.source == clipboard.id && $0.destination == notification.id
            })
        } else {
          #expect(archive.bundleID == "com.cholick.uuid")
        }
      }
    }
  }

  private func plist(
    binary: Bool = false, bundleID: String? = "test.devpilot.synthetic", version: String = "1.2",
    duplicateObjectID: Bool = false
  ) throws -> Data {
    var metadata: [String: Any] = [
      "name": "Synthetic Workflow", "version": version, "createdby": "Example Author",
      "webaddress": "https://example.test/workflow",
      "objects": [
        [
          "uid": "keyword", "type": "alfred.workflow.input.keyword", "version": 2,
          "config": [
            "keyword": "encode term", "text": "Encode input", "subtext": "A multiword keyword",
            "argumenttype": 0, "withspace": true,
          ],
        ],
        [
          "uid": "future", "type": "alfred.workflow.action.future",
          "config": ["script": "inert script marker"],
        ],
        [
          "uid": duplicateObjectID ? "keyword" : "other",
          "type": "alfred.workflow.input.scriptfilter",
          "config": ["keyword": "encode", "title": "Another input", "argumenttype": 1],
        ],
      ],
      "uidata": ["keyword": ["xpos": -12.5, "ypos": 42]],
      "connections": [
        "keyword": [
          [
            "destinationuid": "future", "modifiers": 1_048_576, "modifiersubtext": "Modifier label",
            "vitoclose": true,
          ],
          ["destinationuid": "keyword", "outlet": "unknown"],
          ["destinationuid": "missing", "conditional": true],
        ]
      ],
      "variables": ["sample": "42"],
    ]
    metadata["bundleid"] = bundleID
    return try PropertyListSerialization.data(
      fromPropertyList: metadata, format: binary ? .binary : .xml, options: 0)
  }

  private func scriptArchive(
    objects: [[String: Any]], binary: Bool, connections: [String: [[String: String]]] = [:]
  ) throws -> AlfredWorkflowArchive {
    let data = try PropertyListSerialization.data(
      fromPropertyList: [
        "name": "Synthetic Scripts", "objects": objects, "connections": connections,
      ],
      format: binary ? .binary : .xml, options: 0)
    return try AlfredWorkflowArchive.read(zip([Member("info.plist", data)]))
  }

  enum Descriptor {
    case absent
    case signed
    case unsigned
  }

  private struct Member {
    let name: Data
    let localName: Data
    let payload: Data
    let method: UInt16
    let attributes: UInt32
    let flags: UInt16
    let localExtra: Data
    let centralExtra: Data
    let checksum: UInt32
    let expandedSize: UInt32
    let descriptor: Descriptor

    init(
      _ path: String, _ data: Data = Data(), method: UInt16 = 0, descriptor: Descriptor = .absent,
      attributes: UInt32 = 0, flags: UInt16 = 0, localPath: String? = nil,
      localExtra: Data = Data(), centralExtra: Data = Data(), checksum: UInt32? = nil,
      expandedSize: Int? = nil, compressed: Data? = nil
    ) {
      self.name = Data(path.utf8)
      self.localName = Data((localPath ?? path).utf8)
      self.payload = compressed ?? (method == 8 ? rawDeflate(data) : data)
      self.method = method
      self.attributes = attributes
      self.flags = flags | (descriptor == .absent ? 0 : 8) | 0x0800
      self.localExtra = localExtra
      self.centralExtra = centralExtra
      self.checksum =
        checksum
        ?? data.withUnsafeBytes {
          UInt32(crc32(0, $0.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt($0.count)))
        }
      self.expandedSize = UInt32(expandedSize ?? data.count)
      self.descriptor = descriptor
    }
  }

  private func zip(_ members: [Member], reverseDirectory: Bool = false, comment: String = "")
    -> Data
  {
    var locals = Data()
    var records: [Data] = []
    for member in members {
      let offset = locals.count
      var sizes = Data()
      sizes.le(member.checksum)
      sizes.le(UInt32(member.payload.count))
      sizes.le(member.expandedSize)

      locals.le(UInt32(0x0403_4b50))
      locals.le(UInt16(20))
      locals.le(member.flags)
      locals.le(member.method)
      locals.append(Data(count: 4))
      locals.append(member.descriptor == .absent ? sizes : Data(count: 12))
      locals.le(UInt16(member.localName.count))
      locals.le(UInt16(member.localExtra.count))
      locals.append(member.localName)
      locals.append(member.localExtra)
      locals.append(member.payload)
      if member.descriptor == .signed { locals.le(UInt32(0x0807_4b50)) }
      if member.descriptor != .absent { locals.append(sizes) }

      var central = Data()
      central.le(UInt32(0x0201_4b50))
      central.le(UInt16(0x0314))
      central.le(UInt16(20))
      central.le(member.flags)
      central.le(member.method)
      central.append(Data(count: 4))
      central.append(sizes)
      central.le(UInt16(member.name.count))
      central.le(UInt16(member.centralExtra.count))
      central.append(Data(count: 6))
      central.le(member.attributes)
      central.le(UInt32(offset))
      central.append(member.name)
      central.append(member.centralExtra)
      records.append(central)
    }
    if reverseDirectory { records.reverse() }
    let centralOffset = locals.count
    for record in records { locals.append(record) }
    let centralSize = locals.count - centralOffset
    locals.le(UInt32(0x0605_4b50))
    locals.append(Data(count: 4))
    locals.le(UInt16(members.count))
    locals.le(UInt16(members.count))
    locals.le(UInt32(centralSize))
    locals.le(UInt32(centralOffset))
    locals.le(UInt16(comment.utf8.count))
    locals.append(contentsOf: comment.utf8)
    return locals
  }
}

private func rawDeflate(_ data: Data) -> Data {
  var stream = z_stream()
  precondition(
    deflateInit2_(
      &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
      Int32(MemoryLayout<z_stream>.size)) == Z_OK)
  defer { deflateEnd(&stream) }
  var output = Data(count: Int(deflateBound(&stream, uLong(data.count))))
  let result = data.withUnsafeBytes { input in
    output.withUnsafeMutableBytes { destination in
      stream.next_in = UnsafeMutablePointer(
        mutating: input.baseAddress?.assumingMemoryBound(to: Bytef.self))
      stream.avail_in = uInt(input.count)
      stream.next_out = destination.baseAddress?.assumingMemoryBound(to: Bytef.self)
      stream.avail_out = uInt(destination.count)
      return deflate(&stream, Z_FINISH)
    }
  }
  precondition(result == Z_STREAM_END)
  return Data(output.prefix(Int(stream.total_out)))
}

extension Data {
  fileprivate mutating func le<T: FixedWidthInteger>(_ value: T) {
    var littleEndian = value.littleEndian
    Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
  }
}
