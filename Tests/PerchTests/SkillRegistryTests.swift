import Foundation
import PerchCore
import Testing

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

  @Test("✅ 掃描專案目錄並成功載入專案層級 Skills")
  func testScanProjectSkills() throws {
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
    let skills = registry.loadedSkills
    #expect(skills.count == 1)
    #expect(skills[0].name == "code-review")
    #expect(skills[0].isProjectScope == true)

    let summary = registry.systemPromptSummary
    #expect(summary.contains("code-review: Automated code review checklist"))
  }

  @Test("✅ 支援以 /skills 指令產生格式化清單輸出")
  func testFormatSkillsList() {
    let skill = Skill(
      name: "demo-skill",
      description: "Demonstration skill",
      content: "instructions",
      sourcePath: ".agents/skills/demo-skill/SKILL.md",
      isProjectScope: true
    )
    let output = SkillRegistry.formatSkillsList([skill])
    #expect(output.contains("demo-skill"))
    #expect(output.contains("Demonstration skill"))
    #expect(output.contains("[project]"))
  }

  @Test("✅ Skill 僅從 .agents/skills 載入，不讀取 .perch/skills")
  func testSkillsOnlyLoadedFromAgentDir() throws {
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
    let loaded = registry.loadedSkills
    #expect(loaded.contains { $0.name == "valid-skill" || $0.name == "valid" })
    #expect(!loaded.contains { $0.name == "ignored-skill" || $0.name == "ignored" })
  }
}
