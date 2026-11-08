import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("技能系統探索與載入測試 (SkillRegistry)")
struct SkillRegistryTests {

  @Test("✅ 正確解析含有 YAML Frontmatter 的 SKILL.md")
  func testParseSkillWithFrontmatter() {
    let raw = """
      ---
      name: swift-testing
      description: Best practices for writing Swift Testing unit tests
      ---
      # Swift Testing Guide
      Always use `@Suite` and `@Test`.
      """

    let skill = Skill.parse(
      content: raw, filePath: "/tmp/skills/swift-testing/SKILL.md", isProjectScope: true)
    #expect(skill != nil)
    #expect(skill?.name == "swift-testing")
    #expect(skill?.description == "Best practices for writing Swift Testing unit tests")
    #expect(skill?.content.contains("Always use `@Suite` and `@Test`.") == true)
    #expect(skill?.isProjectScope == true)
  }

  @Test("✅ 缺乏 Frontmatter 時自動以資料夾或檔名作為 Skill 名稱")
  func testParseSkillWithoutFrontmatter() {
    let raw = """
      # Git Workflow
      Always branch from main and keep commits atomic.
      """

    let skill = Skill.parse(
      content: raw, filePath: "/tmp/skills/git-flow/SKILL.md", isProjectScope: false)
    #expect(skill != nil)
    #expect(skill?.name == "git-flow")
    #expect(skill?.description.contains("Git Workflow") == true)
  }

  @Test("✅ 初始化時只掃描索引，不預先載入完整技能內容 (lazy-load)")
  func testInitOnlyScansIndicesDoesNotLoadContent() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let skillsDir = tempDir.appendingPathComponent(".agents/skills/code-review")
    try FileManager.default.createDirectory(at: skillsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let skillFile = skillsDir.appendingPathComponent("SKILL.md")
    let skillContent = """
      ---
      name: code-review
      description: Automated code review checklist
      ---
      Check for clean code and tests.
      """
    try skillContent.write(to: skillFile, atomically: true, encoding: .utf8)

    let registry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])

    // 初始化後 skillIndices 應已掃描到，但 loadedSkills 應為空（尚未 lazy-load）
    #expect(registry.skillIndices.count == 1)
    #expect(registry.skillIndices[0].name == "code-review")
    #expect(registry.skillIndices[0].isProjectScope == true)
    #expect(registry.loadedSkills.isEmpty)

    // 系統摘要僅使用索引中繼資料，並以 <available_skills> XML 與 skill://<name> 格式輸出
    let summary = registry.systemPromptSummary
    #expect(summary.contains("<available_skills>"))
    #expect(summary.contains("<name>code-review</name>"))
    #expect(summary.contains("<description>Automated code review checklist</description>"))
    #expect(summary.contains("<location>skill://code-review</location>"))
    #expect(summary.contains("</available_skills>"))
  }

  @Test("✅ systemPromptSummary 自動對不可控的 XML 特殊字元 (<, >, &) 進行安全跳脫")
  func testSystemPromptSummaryEscapesXMLSpecialCharacters() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let skillsDir = tempDir.appendingPathComponent(".agents/skills/git-commit")
    try FileManager.default.createDirectory(at: skillsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let skillFile = skillsDir.appendingPathComponent("SKILL.md")
    let skillContent = """
      ---
      name: git-commit
      description: Run git add <file> & commit when changes > 0
      ---
      Detailed git commit instructions.
      """
    try skillContent.write(to: skillFile, atomically: true, encoding: .utf8)

    let registry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    let summary = registry.systemPromptSummary
    #expect(
      summary.contains(
        "<description>Run git add &lt;file&gt; &amp; commit when changes &gt; 0</description>"))
    #expect(summary.contains("<location>skill://git-commit</location>"))
  }

  @Test("✅ ReadTool 支援透過 skill://<name> 讀取專案與全域技能完整內容並觸發 lazy-load")
  func testReadToolLoadsSkillProtocol() async throws {
    let workspaceDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ws_" + UUID().uuidString)
    let globalSkillsRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
      "global_skills_" + UUID().uuidString)
    let globalCommitSkillDir = globalSkillsRoot.appendingPathComponent("git-commit")

    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: globalCommitSkillDir, withIntermediateDirectories: true)
    defer {
      try? FileManager.default.removeItem(at: workspaceDir)
      try? FileManager.default.removeItem(at: globalSkillsRoot)
    }

    let skillContent = """
      ---
      name: git-commit
      description: Conventional commit workflow
      ---
      # Git Commit Workflow
      Step 1: Run git status and git diff.
      Step 2: Write conventional commit message.
      """
    try skillContent.write(
      to: globalCommitSkillDir.appendingPathComponent("SKILL.md"),
      atomically: true,
      encoding: .utf8
    )

    let skillRegistry = SkillRegistry(
      workspaceURL: workspaceDir,
      globalSearchPaths: [globalSkillsRoot]
    )
    #expect(skillRegistry.loadedSkills.isEmpty)

    let context = try ToolContext(
      workspaceURL: workspaceDir,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true,
      skillRegistry: skillRegistry
    )

    let readTool = ReadTool()
    let result = try await readTool.execute(
      arguments: ["path": "skill://git-commit"],
      context: context
    )
    #expect(result.success)
    #expect(result.output.contains("# Git Commit Workflow"))
    #expect(result.output.contains("Step 1: Run git status and git diff."))
    #expect(skillRegistry.loadedSkills.count == 1)

    // 亦支援 skill://git-commit/SKILL.md 寫法與行號範圍
    let rangedResult = try await readTool.execute(
      arguments: [
        "path": "skill://git-commit/SKILL.md",
        "start_line": 2,
        "end_line": 2,
      ],
      context: context
    )
    #expect(rangedResult.success)
    #expect(rangedResult.output == "Step 1: Run git status and git diff.")
  }

  @Test("✅ 按需 lazy-load 特定技能，首次讀取後快取")
  func testLoadSkillLazyLoadsAndCaches() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let skillsDir = tempDir.appendingPathComponent(".agents/skills/code-review")
    try FileManager.default.createDirectory(at: skillsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let skillFile = skillsDir.appendingPathComponent("SKILL.md")
    let skillContent = """
      ---
      name: code-review
      description: Automated code review checklist
      ---
      Check for clean code and tests.
      """
    try skillContent.write(to: skillFile, atomically: true, encoding: .utf8)

    let registry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])

    // 未呼叫 loadSkill 前，loadedSkills 應為空
    #expect(registry.loadedSkills.isEmpty)

    // 首次按需載入
    let skill = registry.loadSkill(named: "code-review")
    #expect(skill != nil)
    #expect(skill?.name == "code-review")
    #expect(skill?.content.contains("Check for clean code and tests.") == true)

    // 載入後應進入快取，loadedSkills 可取得
    #expect(registry.loadedSkills.count == 1)
    #expect(registry.loadedSkills.first?.name == "code-review")

    // 第二次呼叫應命中快取，回傳相等內容
    let skillAgain = registry.loadSkill(named: "code-review")
    #expect(skillAgain == skill)

    // 不存在的技能應回傳 nil
    #expect(registry.loadSkill(named: "non-existent") == nil)
    #expect(registry.loadedSkills.count == 1)  // 非存在的技能不應增加快取
  }

  @Test("✅ 掃描專案目錄並成功載入專案層級 Skill 索引")
  func testScanProjectSkillsIndices() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let skillsDir = tempDir.appendingPathComponent(".agents/skills/code-review")
    try FileManager.default.createDirectory(at: skillsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let skillFile = skillsDir.appendingPathComponent("SKILL.md")
    let skillContent = """
      ---
      name: code-review
      description: Automated code review checklist
      ---
      Check for clean code and tests.
      """
    try skillContent.write(to: skillFile, atomically: true, encoding: .utf8)

    let registry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    #expect(registry.skillIndices.count == 1)
    #expect(registry.skillIndices[0].name == "code-review")
    #expect(registry.skillIndices[0].isProjectScope == true)
  }

  @Test("✅ 支援以 /skills 指令產生格式化清單輸出")
  func testFormatSkillsList() {
    let index = SkillIndex(
      name: "demo-skill",
      description: "Demonstration skill",
      sourcePath: ".agents/skills/demo-skill/SKILL.md",
      isProjectScope: true
    )
    let output = SkillRegistry.formatSkillsList([index])
    #expect(output.contains("demo-skill"))
    #expect(output.contains("Demonstration skill"))
    #expect(output.contains("[project]"))
  }

  @Test("✅ Skill 僅從 .agents/skills 掃描索引，不讀取 .perch/skills")
  func testSkillsOnlyScannedFromAgentDir() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let agentSkillDir = tempDir.appendingPathComponent(".agents/skills/valid-skill")
    let perchSkillDir = tempDir.appendingPathComponent(".perch/skills/ignored-skill")
    try FileManager.default.createDirectory(at: agentSkillDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: perchSkillDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    try "name: valid\n---\nvalid".write(
      to: agentSkillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    try "name: ignored\n---\nignored".write(
      to: perchSkillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

    let registry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    let names = registry.skillIndices.map { $0.name }
    #expect(names.contains { $0 == "valid-skill" || $0 == "valid" })
    #expect(!names.contains { $0 == "ignored-skill" || $0 == "ignored" })
  }

  @Test("✅ loadAllSkills 可一次載入全部技能內容（適合確實需要全部內容的場景）")
  func testLoadAllSkills() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let skillsDir = tempDir.appendingPathComponent(".agents/skills/skill-a")
    try FileManager.default.createDirectory(at: skillsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    try """
    ---
    name: skill-a
    description: Skill A description
    ---
    Content A
    """.write(to: skillsDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

    let registry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    #expect(registry.loadedSkills.isEmpty)  // 初始為空

    let all = registry.loadAllSkills()
    #expect(all.count == 1)
    #expect(all.first?.name == "skill-a")
    #expect(registry.loadedSkills.count == 1)  // 全部快取後可取得
  }

  @Test("✅ Frontmatter 缺少 description 時，SkillIndex 與 Skill 皆從內文首行擷取描述")
  func testFrontmatterWithoutDescriptionExtractsFromBody() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let skillsDir = tempDir.appendingPathComponent(".agents/skills/partial-fm")
    try FileManager.default.createDirectory(at: skillsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    try """
    ---
    name: custom-linter
    ---
    # Custom Linter Workflow
    Run linter before committing.
    """.write(to: skillsDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

    let registry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    #expect(registry.skillIndices.count == 1)
    #expect(registry.skillIndices[0].name == "custom-linter")
    #expect(registry.skillIndices[0].description == "Custom Linter Workflow")
  }

  @Test("✅ SkillRegistry.parseSkillName 正確從各種 skill:// URI 解析技能名稱")
  func testParseSkillNameFromURI() {
    #expect(SkillRegistry.parseSkillName(from: "skill://write-swift") == "write-swift")
    #expect(SkillRegistry.parseSkillName(from: "skill://write-swift/") == "write-swift")
    #expect(SkillRegistry.parseSkillName(from: "skill://write-swift/SKILL.md") == "write-swift")
    #expect(SkillRegistry.parseSkillName(from: "skill://write-swift/skill.md") == "write-swift")
    #expect(SkillRegistry.parseSkillName(from: "  SKILL://my-skill  ") == "my-skill")
    #expect(SkillRegistry.parseSkillName(from: "skill://") == nil)
    #expect(SkillRegistry.parseSkillName(from: "Sources/main.swift") == nil)
    #expect(SkillRegistry.parseSkillName(from: "") == nil)
  }

  @Test("✅ PerchTheme.skillLoadedString 輸出單行、包含 emoji 且套用黃色樣式的成功 log")
  func testPerchThemeSkillLoadedString() {
    TerminalColor.forceColor = true
    defer { TerminalColor.forceColor = nil }

    let output = PerchTheme.skillLoadedString(name: "write-swift")
    #expect(output.contains("write-swift"))
    #expect(output.contains("✅"))
    #expect(!output.contains("\n"))
    // 驗證包含黃色樣式（ANSI 代碼 33）
    #expect(output.contains("\u{001B}[33m"))
  }
}
