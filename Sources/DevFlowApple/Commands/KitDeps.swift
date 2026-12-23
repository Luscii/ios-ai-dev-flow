import DevFlow
import Foundation

// MARK: - KitDependencies

/// Every Kit dependency against the layer rules in the rules file the config's kitDependencies names
/// (.dev/kit-dependencies.txt by default): dependencies point down a layer, feature Kits never depend on each other,
/// no package cycles, test-only Kits only in test targets, third-party packages only in their wrapper Kit, no Kit
/// depends on one the rules forbid it, and each target declares exactly the Kits it imports. A line the rules file
/// can't read as one of its rules fails. The facts come from every *Kit/Package.swift (library and test
/// targets) and the Kit test targets in Project.swift.
public struct KitDependencies {
  // MARK: Lifecycle

  public init(ctx: Context, rules: String) {
    self.ctx = ctx
    self.rules = rules
  }

  // MARK: Public

  /// The errors, sorted, or none when every dependency follows the rules
  public mutating func check() -> [String] {
    readRules()
    let manifests = Self.kits(ctx).map { "\($0)/Package.swift" }
    for manifest in manifests {
      readPackage(manifest)
    }
    if ctx.fileExists("\(ctx.appRoot)/Project.swift") {
      readProject()
    }
    verify()
    return errors.sorted()
  }

  // MARK: Internal

  /// A target, by its manifest and name
  struct Target: Hashable {
    let manifest: String
    let name: String

    var description: String {
      "\(manifest): \(name)"
    }
  }

  /// A target's dependency on, or import of, a module
  struct Edge: Hashable {
    let target: Target
    let module: String
  }

  struct Pair: Hashable {
    let from: String
    let to: String
  }

  /// What `tuist dump project` gives of Project.swift's unit test targets
  enum Dump {
    /// Each one's name, the package products it depends on, and its sources' globs
    case targets([(name: String, products: [String], sources: [String])])
    /// Tuist ran and couldn't read the manifest, with why
    case failed(String)
    /// Tuist isn't installed, through mise or on the PATH
    case unavailable
  }

  static let ranks = ["foundation": 1, "shared": 2, "feature": 3, "composition": 4]

  let ctx: Context
  let rules: String
  var errors: [String] = []

  var layer: [String: String] = [:]
  var wrapper: [String: String] = [:]
  var testOnly: Set<String> = []
  var exceptions: Set<Pair> = []
  /// Kit -> Kit dependencies the rules forbid whatever the layers allow, which no exception lifts
  var forbidden: Set<Pair> = []
  var kits: Set<String> = []
  var moduleKit: [String: String] = [:]
  var packageDependencies: Set<Pair> = []
  var kind: [Target: String] = [:]
  var owner: [Target: String] = [:]
  var declared: Set<Edge> = []
  var products: Set<Edge> = []
  var imported: Set<Edge> = []

  /// The Kits: the top-level folders named like a Kit that have a Package.swift, sorted
  static func kits(_ ctx: Context) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: ctx.root)) ?? [])
      .filter { $0.hasSuffix("Kit") && ctx.fileExists("\(ctx.root)/\($0)/Package.swift") }
      .sorted()
  }

  /// Every `dependencies: [ … ]` list of the text, each to its own closing bracket, nested ones included
  static func dependencyLists(in text: String) -> [Range<String.Index>] {
    var lists: [Range<String.Index>] = []
    var from = text.startIndex
    while let label = text.range(of: "dependencies:", range: from..<text.endIndex) {
      from = label.upperBound
      if let list = bracketed(after: "dependencies:", in: String(text[label.lowerBound...])) {
        let start = text[label.upperBound...].firstIndex(of: "[") ?? label.upperBound
        lists.append(start..<text.index(start, offsetBy: list.count))
      }
    }
    return lists
  }

  /// The bracketed list after a label, such as "dependencies:", read to its own closing bracket, nested ones included
  static func bracketed(after label: String, in text: String) -> String? {
    guard let labelRange = text.range(of: label),
      let open = text[labelRange.upperBound...].firstIndex(where: { $0.isWhitespace == false }), text[open] == "["
    else {
      return nil
    }

    var depth = 0
    for index in text[open...].indices {
      if text[index] == "[" {
        depth += 1
      } else if text[index] == "]" {
        depth -= 1
        if depth == 0 {
          return String(text[open...index])
        }
      }
    }
    return nil
  }

  mutating func fail(_ message: String) {
    errors.append("error: \(message)")
  }

  mutating func readRules() {
    // Blank lines kept, so an error's line number is the file's
    let text = (try? String(contentsOfFile: "\(ctx.root)/\(rules)", encoding: .utf8)) ?? ""
    for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
      let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
      guard let first = fields.first, first.hasPrefix("#") == false else {
        continue
      }

      switch (first, fields.count) {
      case ("layer", 3...):
        if Self.ranks[fields[2]] == nil {
          fail("\(rules): \(fields[1]) has unknown layer \"\(fields[2])\"")
        }
        layer[fields[1]] = fields[2]

      case ("wrapper", 3...):
        wrapper[fields[1]] = fields[2]

      case ("test-only", 2...):
        testOnly.insert(fields[1])

      case ("exception", 3...):
        exceptions.insert(Pair(from: fields[1], to: fields[2]))

      case ("forbid", 3...):
        forbidden.insert(Pair(from: fields[1], to: fields[2]))

      default:
        // A rule misspelled or missing a word would guard nothing without a word
        fail(
          "\(rules):\(number + 1): \"\(line)\" isn't a rule: each line is a layer, wrapper, test-only, exception or forbid rule with its words, or a # comment"
        )
      }
    }
  }

  /// The kit, module, target, dep, product and pkgdep facts of one Package.swift
  mutating func readPackage(_ manifest: String) {
    let kit = String(manifest.dropLast("/Package.swift".count))
    kits.insert(kit)
    let text = ((try? String(contentsOfFile: "\(ctx.root)/\(manifest)", encoding: .utf8)) ?? "")
      .replacing("\n", with: " ")
    for match in matches(#"\.package\( *path: *"\.\./([A-Za-z0-9_]+)""#, in: text) {
      packageDependencies.insert(Pair(from: kit, to: match[1]))
    }
    // A target's own declaration, not a .target(name:) among another's dependencies: one in no dependencies list,
    // wherever the manifest declares it
    let lists = Self.dependencyLists(in: text)
    let starts = matches(#"\.(target|testTarget)\("#, in: text, ranges: true).filter { start in
      lists.contains { $0.contains(start.range.lowerBound) } == false
    }
    for (index, start) in starts.enumerated() {
      let kind = start.text.contains("testTarget") ? "test" : "lib"
      let end = index + 1 < starts.count ? starts[index + 1].range.lowerBound : text.endIndex
      let block = String(text[start.range.upperBound..<end])
      guard let name = matches(#"name: *"([A-Za-z0-9_]+)""#, in: block).first?[1] else {
        continue
      }

      let target = Target(manifest: manifest, name: name)
      self.kind[target] = kind
      owner[target] = kit
      if kind == "lib" {
        moduleKit[name] = kit
      }
      guard var dependencies = Self.bracketed(after: "dependencies:", in: block) else {
        continue
      }

      for product in matches(#"\.product\( *name: *"([A-Za-z0-9_]+)"[^)]*\)"#, in: dependencies) {
        products.insert(Edge(target: target, module: product[1]))
        dependencies = dependencies.replacing(product[0], with: "")
      }
      for dependency in matches(#""([A-Za-z0-9_]+)""#, in: dependencies) {
        declared.insert(Edge(target: target, module: dependency[1]))
      }
    }
    for (target, kind) in kind where target.manifest == manifest {
      let folder = kind == "lib" ? "\(kit)/Sources/\(target.name)" : "\(kit)/Tests/\(target.name)"
      readImports(of: target, under: [folder])
    }
  }

  /// The target, dep and import facts of the Kit test targets in Project.swift, the ones the test scheme runs: as
  /// Tuist reads the manifest, with every name a helper builds resolved, or from its text without Tuist, where a test
  /// target whose name isn't a literal fails the check, since its rules can't be checked
  mutating func readProject() {
    switch dumpedTestTargets() {
    case .targets(let targets):
      for target in targets {
        addTestTarget(target.name, products: target.products, sources: target.sources)
      }
      return

    case .failed(let reason):
      errors.append(
        "Project.swift: tuist dump project couldn't read it, so its test targets can't be checked: \(reason)"
      )
      return

    case .unavailable:
      break
    }
    // Without Tuist only Project.swift's text is read, so a test target a helper declares can't be: that fails
    let helpers = "\(ctx.appRoot)/Tuist/ProjectDescriptionHelpers"
    let declaring = (FileManager.default.enumerator(atPath: helpers)?.allObjects as? [String] ?? []).filter { file in
      file.hasSuffix(".swift") && (ctx.lines(of: "\(helpers)/\(file)") ?? []).contains { $0.contains(".unitTests") }
    }
    for helper in declaring.sorted() {
      errors.append(
        "Tuist/ProjectDescriptionHelpers/\(helper) declares unit test targets, which only Tuist reads: install Tuist (mise install)"
      )
    }
    let text = ((try? String(contentsOfFile: "\(ctx.appRoot)/Project.swift", encoding: .utf8)) ?? "")
      .replacing("\n", with: " ")
    for block in text.components(separatedBy: ".target(").dropFirst().map({ ".target(" + $0 })
    where block.contains("product: .unitTests") {
      guard let name = matches(#"^\.target\( *name: *"([A-Za-z0-9_]+)""#, in: block).first?[1] else {
        let expression = matches(#"^\.target\( *name: *([^,]+),"#, in: block).first?[1] ?? "an expression"
        errors.append(
          "Project.swift: a unit test target named by \(expression), which only Tuist reads: install Tuist (mise install), or name the target with a literal"
        )
        continue
      }

      let sources = matches(#"sources: *\[([^\]]*)\]"#, in: block).first?[1] ?? ""
      addTestTarget(
        name, products: matches(#"\.package\( *product: *"([A-Za-z0-9_]+)""#, in: block).map { $0[1] },
        sources: matches(#""([^"]+)""#, in: sources).map { $0[1] },
      )
    }
  }

  /// One Kit test target of Project.swift's facts: the products it depends on, and the imports under its sources
  mutating func addTestTarget(_ name: String, products: [String], sources: [String]) {
    let kitOwner = name.hasSuffix("Tests") ? String(name.dropLast(5)) : name
    guard ctx.fileExists("\(ctx.root)/\(kitOwner)/Package.swift") else {
      return
    }

    let target = Target(manifest: "Project.swift", name: name)
    kind[target] = "test"
    owner[target] = kitOwner
    for product in products {
      declared.insert(Edge(target: target, module: product))
    }
    // Project.swift gives its sources from its own folder
    readImports(
      of: target, under: sources.map { ctx.project.inAppFolder($0.hasSuffix("/**") ? String($0.dropLast(3)) : $0) },
    )
  }

  /// Project.swift's unit test targets as `tuist dump project` evaluates the manifest, every name a helper builds
  /// resolved: through mise when it pins Tuist, or from the PATH
  func dumpedTestTargets() -> Dump {
    let command = ["tuist", "dump", "project"]
    let viaMise = ctx.which("mise") != nil && ctx.capture(["mise", "which", "tuist"], in: ctx.appRoot).succeeded
    guard viaMise || ctx.which("tuist") != nil else {
      return .unavailable
    }

    let dump = ctx.capture(viaMise ? ["mise", "exec", "--"] + command : command, in: ctx.appRoot)
    guard dump.succeeded,
      let project = try? JSONSerialization.jsonObject(with: Data(dump.stdout.utf8)) as? [String: Any],
      let targets = project["targets"] as? [[String: Any]]
    else {
      let reason = [dump.stderr, dump.stdout]
        .lazy
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { $0.isEmpty == false }?
        .split(separator: "\n")
        .first
        .map(String.init)
      return .failed(reason ?? "it exited with \(dump.status) and printed nothing")
    }

    return .targets(
      targets.filter { $0["product"] as? String == "unit_tests" }.compactMap { target in
        guard let name = target["name"] as? String else {
          return nil
        }

        let dependencies = target["dependencies"] as? [[String: Any]] ?? []
        let products = dependencies.compactMap { ($0["package"] as? [String: Any])?["product"] as? String }
        let globs = (target["sources"] as? [String: Any])?["globs"] as? [[String: Any]] ?? []
        let sources = globs.compactMap { ($0["glob"] as? [String: Any])?["pathString"] as? String }
        return (name, products, sources)
      }
    )
  }

  /// One import fact per module the Swift files under the folders import
  mutating func readImports(of target: Target, under folders: [String]) {
    let pattern =
      #"^\s*(@[A-Za-z_]+(?:\([^)]*\))?\s+)*((public|package|internal|fileprivate|private)\s+)?import\s+((struct|class|enum|protocol|typealias|func|var|let)\s+)?([A-Za-z0-9_]+)"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return
    }

    for folder in folders {
      // A source is a folder, or one file, as Project.swift lists both
      let base = "\(ctx.root)/\(folder)"
      var files: [String] = []
      if ctx.fileExists(base) {
        files = [base]
      } else if let enumerator = FileManager.default.enumerator(atPath: base) {
        while let path = enumerator.nextObject() as? String {
          if path.hasSuffix(".swift") {
            files.append("\(base)/\(path)")
          }
        }
      }
      for file in files {
        for line in ctx.lines(of: file) ?? [] {
          if let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
            let range = Range(match.range(at: 6), in: line)
          {
            imported.insert(Edge(target: target, module: String(line[range])))
          }
        }
      }
    }
  }

  mutating func verify() {
    for kit in kits where layer[kit] == nil {
      fail("\(kit) has no layer in \(rules)")
    }
    for kit in layer.keys where kits.contains(kit) == false {
      fail("\(rules) lists \(kit), which has no Package.swift")
    }
    for pair in forbidden {
      for kit in [pair.from, pair.to] where kits.contains(kit) == false {
        fail("\(rules) forbids \(pair.from) -> \(pair.to), but \(kit) has no Package.swift")
      }
    }

    // A .product(...) that names a Kit module is a Kit dependency, like a plain "Kit" string.
    for product in products where moduleKit[product.module] != nil {
      declared.insert(product)
      products.remove(product)
    }

    // Packages each package reaches through Package.swift, to find cycles.
    var reach = packageDependencies
    for middle in kits {
      for from in kits where reach.contains(Pair(from: from, to: middle)) {
        for to in kits where reach.contains(Pair(from: middle, to: to)) {
          reach.insert(Pair(from: from, to: to))
        }
      }
    }

    var usedPackages = Set<Pair>()
    var needed = Set<Pair>()
    for edge in declared {
      let target = edge.target
      let module = edge.module
      let location = target.description
      guard let to = moduleKit[module] else {
        fail("\(location) depends on \(module), which no *Kit/Package.swift defines")
        continue
      }

      if imported.contains(edge) == false {
        fail("\(location) declares \(module), but none of its files import it")
      }
      let from = owner[target] ?? ""
      if target.manifest != "Project.swift" {
        usedPackages.insert(Pair(from: from, to: to))
      }
      // A standing decision, whatever the layers allow: an exception is for a breach a ticket will fix
      if forbidden.contains(Pair(from: from, to: to)) {
        fail("\(location) depends on \(to): \(rules) forbids \(from) from depending on \(to)")
        continue
      }
      guard from != to, let fromLayer = layer[from], let toLayer = layer[to] else {
        continue
      }

      var reason = ""
      if testOnly.contains(to), kind[target] == "lib" {
        reason = "\(to) is test-only, so only test targets may depend on it"
      } else if Self.ranks[toLayer, default: 0] > Self.ranks[fromLayer, default: 0] {
        reason = "a \(fromLayer) Kit may not depend on a \(toLayer) Kit"
      } else if fromLayer == "feature", toLayer == "feature" {
        reason = "feature Kits never depend on each other"
      } else if kind[target] == "test", reach.contains(Pair(from: to, to: from)) {
        // SwiftPM rejects cycles between library targets, so a cycle that gets past it runs through a test target.
        reason = "\(to) depends back on \(from), a package cycle"
      }
      if reason.isEmpty {
        continue
      }
      let exception = Pair(from: target.name, to: to)
      if exceptions.contains(exception) {
        needed.insert(exception)
        continue
      }
      fail("\(location) depends on \(to): \(reason)")
    }
    for edge in imported {
      let location = edge.target.description
      // A vendor module is visible through its wrapper Kit, so check imports, not just declared products.
      if let wrapperKit = wrapper[edge.module], wrapperKit != owner[edge.target] {
        fail("\(location) imports \(edge.module), but only \(wrapperKit) may")
      }
      if moduleKit[edge.module] != nil, declared.contains(edge) == false, edge.module != edge.target.name {
        fail("\(location) imports \(edge.module) without declaring it")
      }
    }
    for dependency in packageDependencies where usedPackages.contains(dependency) == false {
      fail("\(dependency.from)/Package.swift lists ../\(dependency.to), but no target depends on it")
    }
    for product in products {
      let from = owner[product.target] ?? ""
      guard let wrapperKit = wrapper[product.module] else {
        fail("\(product.target.description) depends on \(product.module), which has no wrapper Kit in \(rules)")
        continue
      }

      if wrapperKit != from {
        fail("\(product.target.description) depends on \(product.module), but only \(wrapperKit) may")
      }
    }
    for exception in exceptions where needed.contains(exception) == false {
      fail("\(rules): the exception for \(exception.from) -> \(exception.to) is no longer needed; delete it")
    }
  }

  /// Every match of a pattern, as the whole match and its groups
  func matches(_ pattern: String, in text: String) -> [[String]] {
    matches(pattern, in: text, ranges: true).map(\.groups)
  }

  func matches(_ pattern: String, in text: String, ranges _: Bool) -> [(
    text: String, range: Range<String.Index>, groups: [String],
  )] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return []
    }

    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
      guard let range = Range(match.range, in: text) else {
        return nil
      }

      let groups = (0..<match.numberOfRanges).map { index -> String in
        guard let groupRange = Range(match.range(at: index), in: text) else {
          return ""
        }

        return String(text[groupRange])
      }
      return (String(text[range]), range, groups)
    }
  }
}

// MARK: - KitDepsCommand

/// kit-deps.sh. Tests: Scripts/tests/test-kit-deps.sh
public enum KitDepsCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    try Usage.takeNone(arguments, usage)
    let rules = ctx.project.kitRules
    // Kits are a convention a project may not follow: without them and their rules there's nothing to check
    if ctx.fileExists("\(ctx.root)/\(rules)") == false {
      let kits = KitDependencies.kits(ctx)
      guard let first = kits.first else {
        Log.info("No *Kit/Package.swift and no \(rules), so the Kit dependency check is skipped")
        return
      }

      throw Failure(
        "\(rules) is missing, so \(kits.count) Kit(s) have no layer rules, \(first) among them. Write it with a layer line for each Kit, or point kitDependencies in .dev/config.json at the file that has them"
      )
    }
    Log.step("Checking Kit dependencies...")
    var dependencies = KitDependencies(ctx: ctx, rules: rules)
    let errors = dependencies.check()
    if errors.isEmpty == false {
      for error in errors {
        Log.write(error)
      }
      Log.error("Kit dependencies break the rules in \(rules)")
      throw Exit(1)
    }
    Log.success("Kit dependencies follow the layer rules")
  }

  // MARK: Internal

  static let usage = """
    Usage: kit-deps.sh

    Check every Kit dependency against the layer rules in the file the config's kitDependencies
    names, which ./Scripts/config.sh kitDependencies prints (.dev/kit-dependencies.txt when the
    config names none): dependencies point down a layer, feature Kits never depend on each
    other, no package cycles, test-only Kits only in test targets, third-party packages only in
    their wrapper Kit, no Kit depends on one a forbid line forbids it, and each target declares
    exactly the Kits it imports.

    Each line of the file is a rule, with its words, or a comment that starts with #. A line
    that's neither fails. Words after a rule's own are ignored, so an exception can name its
    ticket.
      layer <Kit> <layer>          The Kit's layer, from the lowest: foundation, shared, feature
                                   or composition
      wrapper <Module> <Kit>       The only Kit that may depend on the third-party module
      test-only <Kit>              A Kit only test targets may depend on
      exception <Target> <Kit>     A dependency the rules refuse, allowed until it's fixed
      forbid <Kit> <Kit>           The first Kit never depends on the second, whatever its layer

    Options:
      -h, --help    Show this help message
    """
}
