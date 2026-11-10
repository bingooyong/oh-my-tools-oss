# Yams 6.2.2 Research

**Retrieved:** 2026-11-09 UTC  
**Scope:** DP-02 configuration parsing only. This is dependency evidence, not implementation approval.

## Decision

Use Yams **6.2.2**, locked to the signed release commit
`a27b21e0c81c5bf42049b897a62aaf387e80f279`:

```swift
.package(
    url: "https://github.com/jpsim/Yams.git",
    revision: "a27b21e0c81c5bf42049b897a62aaf387e80f279"
)
```

After the dependency is integrated, run `swift package resolve` and commit the
resulting `Package.resolved`. Record both the semantic release (`6.2.2`) and
the revision in the package comment or dependency evidence.

The release was published 2026-05-26, its release notes list no breaking
changes, and its tagged commit has a valid GitHub signature. The source package
uses Swift tools 5.7, has no external dependencies, and upstream documents an
Xcode 14 / Swift 5.7 minimum. That is compatible with this project's macOS 14
target and the audited Swift 6.4.2 / Xcode 27.2 host.

## License And Supply-Chain Evidence

- Upstream README: [MIT license statement](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/README.md#L221-L224) for both Yams and bundled libYAML.
- Upstream package: [Package.swift](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Package.swift#L1-L31) declares tools version 5.7, the `Yams` product, bundled `CYaml`, and no external package dependencies.
- Official release: [6.2.2](https://github.com/jpsim/Yams/releases/tag/6.2.2), published 2026-05-26; release tarball digest is `sha256:c18b63003173ff886eb781e0cbb2cba612fb5c68485b0cd4e66ad06b686091e8`.
- Pinned signed source revision: [a27b21e](https://github.com/jpsim/Yams/commit/a27b21e0c81c5bf42049b897a62aaf387e80f279).

### Bundled libyaml Notice

Keep [libyaml-LICENSE.txt](../../../../apps/mac-devpilot/docs/licenses/libyaml-LICENSE.txt)
alongside Yams's license notice. It preserves the upstream MIT notice and both
required copyright lines, from the official
[libyaml 0.2.5 `License`](https://raw.githubusercontent.com/yaml/libyaml/2c891fc7a770e8ba2fec34fc6b545c672beb37e6/License).

Do not label the bundled implementation simply "libyaml 0.2.5". The pinned
Yams tree's `Sources/CYaml` omits libyaml's `configure.ac` and a license file,
and its `yaml.h` declares version-query functions but carries no version value
([header](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/include/yaml.h#L45-L72)). More importantly, Yams explicitly
imported three post-0.2.5 libyaml changes in 2024: upstream commits
[`51843fe`](https://github.com/yaml/libyaml/commit/51843fe48257c6b7b6e70cdec1db634f64a40818),
[`588eabf`](https://github.com/yaml/libyaml/commit/588eabff23ba2292f537872bbea5b64bce1e1a21), and
[`840b65c`](https://github.com/yaml/libyaml/commit/840b65c40675e2d06bf40405ad3f12dec7f35923), as recorded by
[Yams commit `c7a3398`](https://github.com/jpsim/Yams/commit/c7a3398466895c46c875966fc9da6ad11619bce6).
The first adds a default maximum nesting level of 1000. The 2026 Yams update
only moves standard C headers outside `extern "C"`
([commit `ac4f4d4`](https://github.com/jpsim/Yams/commit/ac4f4d41e74f06990798c7c6115fc767ab425bfc)).

Record it as: **"libyaml source snapshot bundled by Yams 6.2.2 at
`a27b21e0c81c5bf42049b897a62aaf387e80f279`; MIT; provenance includes the
listed 2024 upstream commits."** This is accurate without inventing a semantic
libyaml version that the bundled sources do not declare.

## Required Strict-Parsing Design

Use typed `Codable` configuration structs and validate the YAML representation
before decoding. Do not use `Yams.load` or `[String: Any]` at the application
boundary.

1. Read a regular file as bounded `Data`; reject before parsing when the
   application-defined byte cap is exceeded. Yams exposes no public byte or
   node-count limit: its parser accepts an input `String` or `Data` and
   recursively builds arrays/pairs ([Parser input](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L160-L224), [sequence/mapping construction](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L358-L394)). The locked bundled CYaml additionally has a fixed default maximum nesting level of 1000; see the pre-Node note below. Define the product's stricter byte/node/entry limits explicitly and test the boundary values.
2. Require UTF-8 with `Parser.Encoding.utf8`; invalid bytes fail conversion to
   `String` ([Parser data conversion](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L202-L224)).
3. Create and retain `Parser(yaml:resolver:encoding:)`, then call `singleRoot()`.
   It enforces a single-document stream ([single-root check](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L240-L258)). Keep the parser alive for validation and subsequent node decoding.
4. Traverse public `Node` / `Node.Mapping` / `Node.Sequence` collections and
   enforce application limits: root shape, maximum depth, total nodes,
   sequence/mapping entries, permitted scalar kinds, and the expected schema
   shape. Mapping is iterable as ordered key-value pairs
   ([Mapping collection API](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Node.Mapping.swift#L96-L139)); sequences are iterable too
   ([Sequence collection API](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Node.Sequence.swift#L100-L171)).
5. Reject every node with a non-`nil` `anchor`, and defensively reject the
   `.alias` case if constructed manually. The parser resolves an alias to its
   anchored node rather than returning `.alias`
   ([alias loading](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L335-L345)). Nodes retain anchors weakly, while `Parser` owns them
   ([decoder's upstream lifetime rationale](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Decoder.swift#L146-L157)). Therefore `Yams.compose(yaml:)` alone is insufficient for this check: it returns after dropping its parser. Rejecting all anchored nodes safely rejects both anchor declarations and alias use without relying on an alias-only representation.
6. Require mapping keys to be scalar YAML strings, then reject keys whose
   resolved tag is `.merge`. The default resolver recognizes unquoted `<<` as a
   merge key ([resolver rules](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Resolver.swift#L95-L155)). Do this before decoding: `YAMLDecoder` creates a resolver with `.merge` and flattens maps in keyed decoding
   ([decoder parser path](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Decoder.swift#L141-L157), [flattening](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Node.Mapping.swift#L145-L177)).
7. Decode the validated `Node` with `YAMLDecoder().decode(Config.self, from: node)` while the parser remains alive. `YAMLDecoder` officially supports decoding from `Node`, `String`, and `Data`
   ([API](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Decoder.swift#L44-L97)).
8. Implement explicit unknown-key rejection in each externally loaded config
   type (or a shared typed strict-decoding helper). A keyed container exposes
   available keys and only resolves requested keys
   ([keyed container](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Decoder.swift#L265-L310)); synthesized `Decodable` does not itself reject extra fields. This check belongs after node structural validation and before accepting the typed result.

## Duplicate-Key Result

No custom duplicate-key detector is required for Yams 6.2.2. `Parser` records
mapping keys as ordered pairs, calls `checkDuplicates`, groups equal `Node`
keys, and throws `YamlError.duplicatedKeysInMapping`
([implementation](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L375-L407)). The upstream test suite covers duplicate `a` and multiple `a` / `b` keys
([test evidence](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Tests/YamsTests/YamlErrorTests.swift#L149-L189)).

`Node.Mapping` is not a Swift `Dictionary`: it stores a private ordered pair
array and its lookup returns the last matching pair
([storage and lookup](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Node.Mapping.swift#L9-L48), [lookup semantics](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Node.Mapping.swift#L203-L226)). The parser check is therefore important; bypassing it by constructing `Node.Mapping` programmatically would not have the same rejection guarantee.

## Pre-Node Depth And Alias Protection

**Yams 6.2.2 does not provide a public token or event-stream API.** Its public
surface exposes composition to `Node`; the event loop and its `Event` wrapper
are private implementation details ([public composition API](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L58-L114), [private parser/event implementation](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L289-L345), [private `Event`](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L416-L482)). A post-`Node` depth check is useful for schema policy, but it is too late to claim a hard protection against a deeply nested input's allocation/parse cost.

At this exact Yams revision, bundled CYaml does provide a fixed pre-Node
baseline: `yaml_set_max_nest_level` documents a default of 1000
([header](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/include/yaml.h#L1459-L1472)). Its implementation assigns a file-global
`MAX_NESTING_LEVEL` ([source](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/src/parser.c#L63-L70), [setter](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/src/parser.c#L171-L175)), and all block/flow collection starts check it before
emitting an event ([enforcement](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/src/parser.c#L679-L721)). It is process-global, not per-parser. Treat the default as an upstream safety floor; do not dynamically change it under concurrent parsing. A product-specific lower maximum still belongs in the event preflight.

The bundled C module has the required primitives, but it is not a public,
stable consumer product. Yams exposes only product `Yams`; `CYaml` is an
internal target dependency
([package manifest](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Package.swift#L4-L30)). Yams itself imports it as `internal import CYaml` on Swift 6 (and as
`@_implementationOnly` on earlier Swift)
([source](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/Yams/Parser.swift#L12-L18)).

DP-02 may intentionally couple to the bundled module at this exact locked
revision using `internal import CYaml`, **only if its Core target compiles and
the event-guard tests run under both `swift test` and the Xcode build**. This
is an internal integration detail, not a public Yams compatibility promise:
record the revision, do not use `.build/checkouts` paths, and require the same
compile/test gate whenever Yams or Xcode is upgraded. This research establishes
the source layout and API shape; it does not independently prove the consumer
target's module visibility.

If a future dependency decision explicitly exposes or directly vendors a
supported `CYaml` product, use a **separate first pass** over the bounded input
with the C event API, then parse it again through Yams. The upstream header
defines parser initialization/input lifetime and `yaml_parser_parse`
([parser API](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/include/yaml.h#L1310-L1348), [event loop contract](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/include/yaml.h#L1411-L1432)). The preflight algorithm is:

1. Initialize `yaml_parser_t`; retain the UTF-8 bytes until
   `yaml_parser_delete`.
2. Repeatedly call `yaml_parser_parse` into a fresh `yaml_event_t`, and always
   call `yaml_event_delete` for each successfully produced event.
3. Reject `YAML_ALIAS_EVENT`. On `YAML_SCALAR_EVENT`,
   `YAML_SEQUENCE_START_EVENT`, and `YAML_MAPPING_START_EVENT`, reject any
   non-null anchor pointer. The event enum and the anchor fields are defined in
   the upstream header ([event types/data](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/include/yaml.h#L354-L478)).
4. Increment depth before accepting sequence/mapping start events and reject at
   the configured maximum; decrement on their corresponding end events. Count
   total events/nodes and document starts, and reject more than one document.
5. Only after a successful preflight, create a new Yams `Parser` over the same
   bounded bytes for structural/schema validation and typed decoding. Do not
   share a parser or mix scanning and parsing; libYAML explicitly forbids
   mixing its scanning, parsing, and loading entry points
   ([header restriction](https://raw.githubusercontent.com/jpsim/Yams/a27b21e0c81c5bf42049b897a62aaf387e80f279/Sources/CYaml/include/yaml.h#L1387-L1423)).

An event pass permits both block and flow collection syntax because both become
the same sequence/mapping start and end events. Thus a valid configuration such
as `expectedPorts: [3080]` remains supported; no lexical ban on `[` / `]`, `{`
/ `}`, `&`, or `*` is safe because those characters can occur inside quoted
scalars.

**Current DP-02 recommendation:** retain the bundled default depth floor and
implement the event preflight only behind the compile/test gate above. It adds
the product-specific lower depth/node/document limits and alias/anchor
rejection. If that gate fails, retain bounded-byte plus post-Node validation
and the bundled fixed 1000-level floor, but do not claim the product's stricter
pre-Node depth or alias guarantee; then a dependency/interface decision is
required.

## Required Regression Tests In DP-02

- Valid minimal v1 YAML decodes deterministically.
- Empty/multiple-document input, invalid UTF-8, malformed YAML, duplicate key,
  non-string key, quoted-vs-unquoted `<<`, anchor, alias, merge, over-size,
  over-depth, and over-entry input each fail closed with a typed diagnostic.
- Unknown root and nested keys fail even when all required known keys exist.
- Unknown `schemaVersion` / `kind`, duplicate service ID, unsafe token/path,
  and loopback policy violations fail before any launch operation.
- Test that decoding is performed while `Parser` is retained; a test using only
  `compose` must not be treated as anchor/alias coverage.

## Caveats

- The upstream README's SwiftPM snippet currently says `from: "6.2.1"`; it is
  an installation example, not an exact 6.2.2 lock. DP-02 requires the pinned
  revision above.
- `YAMLDecoder`'s default decoding path deliberately supports anchors/aliases
  and merge behavior. It must not be used directly on unvalidated user
  configuration.
- Yams's native `Node.alias` public enum case exists, but normal parser input
  aliases are resolved to the anchored node. The strict policy should therefore
  reject anchored nodes rather than assume parsed YAML will expose `.alias`.
