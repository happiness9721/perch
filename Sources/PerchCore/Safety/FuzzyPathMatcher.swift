import Foundation

/// 檔名模糊比對工具：當工具找不到指定路徑時，在 Workspace 內搜尋相似檔名並提供建議
public struct FuzzyPathMatcher {
  public let workspaceURL: URL
  public let maxSuggestions: Int
  public let maxSearchDepth: Int

  public init(
    workspaceURL: URL,
    maxSuggestions: Int = 5,
    maxSearchDepth: Int = 4
  ) {
    self.workspaceURL = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
    self.maxSuggestions = maxSuggestions
    self.maxSearchDepth = maxSearchDepth
  }

  /// 收集 Workspace 內所有一般檔案的相對路徑（排除隱藏目錄與常見建構產出目錄）
  /// - Returns: 相對於 Workspace 的檔案相對路徑陣列
  public func listAllRegularFileRelativePaths() -> [String] {
    let allFiles = collectRegularFiles(in: workspaceURL, currentDepth: 0)
    return allFiles.compactMap { fileURL -> String? in
      let rel = relativePath(from: workspaceURL, to: fileURL)
      guard rel != "." else { return nil }
      return rel
    }.sorted()
  }

  /// 針對給定的目標路徑，在 Workspace 內尋找相似的檔案路徑建議
  /// - Parameter targetPath: 原始請求的路徑（相對或絕對）
  /// - Returns: 依相似度排序的建議路徑陣列（相對於 Workspace 的相對路徑）
  public func findSuggestions(for targetPath: String) -> [String] {
    let targetFileName = URL(fileURLWithPath: targetPath).lastPathComponent
    let targetDir = URL(fileURLWithPath: targetPath).deletingLastPathComponent().path

    // 收集 Workspace 內所有一般檔案（排除 .git、node_modules 等）
    let allFiles = collectRegularFiles(in: workspaceURL, currentDepth: 0)
    guard !allFiles.isEmpty else { return [] }

    // 計算每個檔案的相似度分數
    let scored = allFiles.map { fileURL in
      let relativePath = relativePath(from: workspaceURL, to: fileURL)
      let fileName = fileURL.lastPathComponent
      let dirRelative = self.relativePath(
        from: workspaceURL, to: fileURL.deletingLastPathComponent())

      var score = 0.0

      // 1. 檔名完全相符（不同目錄）+100
      if fileName == targetFileName {
        score += 100
      }

      // 2. 檔名模糊比對（Levenshtein 距離倒數）
      let nameDistance = levenshteinDistance(fileName.lowercased(), targetFileName.lowercased())
      let maxNameLen = max(fileName.count, targetFileName.count)
      if maxNameLen > 0 {
        score += (1.0 - Double(nameDistance) / Double(maxNameLen)) * 50
      }

      // 3. 目錄路徑相似度
      let targetDirNorm = normalizePath(targetDir)
      let fileDirNorm = normalizePath(dirRelative)
      if !targetDirNorm.isEmpty && !fileDirNorm.isEmpty {
        let dirDistance = levenshteinDistance(fileDirNorm.lowercased(), targetDirNorm.lowercased())
        let maxDirLen = max(fileDirNorm.count, targetDirNorm.count)
        if maxDirLen > 0 {
          score += (1.0 - Double(dirDistance) / Double(maxDirLen)) * 30
        }
      }

      // 4. 副檔名相符加分
      if fileURL.pathExtension == URL(fileURLWithPath: targetPath).pathExtension
        && !fileURL.pathExtension.isEmpty
      {
        score += 10
      }

      // 5. 路徑深度懲罰（越淺越好）
      let depth = relativePath.components(separatedBy: "/").count
      score -= Double(depth) * 2

      return (path: relativePath, score: score)
    }

    // 依分數降序排序，取前 N 個
    let sorted =
      scored
      .filter { $0.score > 25 }  // 提高門檻：需要一定程度的檔名或路徑相似度
      .sorted { $0.score > $1.score }
      .prefix(maxSuggestions)
      .map { $0.path }

    return Array(sorted)
  }

  /// 格式化建議訊息供 Model 參考
  public func formatSuggestions(_ suggestions: [String], for targetPath: String) -> String {
    guard !suggestions.isEmpty else {
      return "No similar files found in workspace for '\(targetPath)'."
    }
    var msg = "File '\(targetPath)' not found. Did you mean one of these?\n"
    for (idx, suggestion) in suggestions.enumerated() {
      msg += "  \(idx + 1). \(suggestion)\n"
    }
    return msg
  }

  /// 尋找相符路徑並直接格式化為找不到檔案的建議訊息
  public func findAndFormatSuggestions(for targetPath: String) -> String {
    let suggestions = findSuggestions(for: targetPath)
    return formatSuggestions(suggestions, for: targetPath)
  }

  /// 建立「找不到檔案並附帶模糊建議」的 ToolResult.failure，消除工具間重複邏輯
  public static func notFoundResult(for targetPath: String, workspaceURL: URL) -> ToolResult {
    let matcher = FuzzyPathMatcher(workspaceURL: workspaceURL)
    return .failure(matcher.findAndFormatSuggestions(for: targetPath))
  }

  /// 格式化包含錯誤訊息與路徑建議的完整 failure 字串
  public func formatFailureMessage(prefix: String, error: Error, for targetPath: String) -> String {
    let suggestions = findSuggestions(for: targetPath)
    if !suggestions.isEmpty {
      let suggestionMsg = formatSuggestions(suggestions, for: targetPath)
      return "\(prefix): \(error.localizedDescription)\n\n\(suggestionMsg)"
    }
    return "\(prefix): \(error.localizedDescription)"
  }

  /// 建立包含模糊路徑建議的 ToolResult.failure，消除各工具間重複之建議組裝邏輯
  public static func failureResult(
    prefix: String,
    error: Error,
    targetPath: String,
    workspaceURL: URL
  ) -> ToolResult {
    let matcher = FuzzyPathMatcher(workspaceURL: workspaceURL)
    return .failure(matcher.formatFailureMessage(prefix: prefix, error: error, for: targetPath))
  }

  // MARK: - Private Helpers

  private func collectRegularFiles(in url: URL, currentDepth: Int) -> [URL] {
    guard currentDepth <= maxSearchDepth else { return [] }

    let skipDirs: Set<String> = [
      ".git", "node_modules", ".build", "build", "dist", "target",
      ".swiftpm", "DerivedData", ".xcassets", "Pods", ".venv", "venv",
      "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache",
      ".next", ".nuxt", ".output", "vendor", "bower_components",
    ]

    var results: [URL] = []
    let fileManager = FileManager.default

    // 使用遞迴函數來精確控制深度
    func collect(in dirURL: URL, depth: Int) {
      guard depth <= maxSearchDepth else { return }

      let dirRelative = relativePath(from: workspaceURL, to: dirURL)
      let components = dirRelative.split(separator: "/").map(String.init)
      if components.contains(where: { skipDirs.contains($0) }) {
        return
      }

      guard
        let contents = try? fileManager.contentsOfDirectory(
          at: dirURL,
          includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
          options: [.skipsHiddenFiles]
        )
      else { return }

      for fileURL in contents {
        do {
          let resourceValues = try fileURL.resourceValues(forKeys: [
            .isRegularFileKey, .isDirectoryKey,
          ])
          if resourceValues.isRegularFile == true {
            results.append(fileURL)
          } else if resourceValues.isDirectory == true {
            collect(in: fileURL, depth: depth + 1)
          }
        } catch {
          continue
        }
      }
    }

    collect(in: url, depth: currentDepth)
    return results
  }

  private func relativePath(from base: URL, to target: URL) -> String {
    let basePath = base.standardizedFileURL.path
    let targetPath = target.standardizedFileURL.path

    if targetPath == basePath { return "." }
    if targetPath.hasPrefix(basePath + "/") {
      return String(targetPath.dropFirst(basePath.count + 1))
    }
    return targetPath
  }

  private func normalizePath(_ path: String) -> String {
    if path == "." || path == "/" { return "" }
    return path
  }

  /// Levenshtein 編輯距離（字元級，單列滾動陣列 O(n) 空間）
  private func levenshteinDistance(_ a: String, _ b: String) -> Int {
    let aChars = Array(a)
    let bChars = Array(b)
    let m = aChars.count
    let n = bChars.count

    if m == 0 { return n }
    if n == 0 { return m }

    var prevRow = Array(0...n)
    var currRow = [Int](repeating: 0, count: n + 1)

    for i in 1...m {
      currRow[0] = i
      let aChar = aChars[i - 1]
      for j in 1...n {
        if aChar == bChars[j - 1] {
          currRow[j] = prevRow[j - 1]
        } else {
          currRow[j] =
            1
            + min(
              prevRow[j],  // 刪除
              currRow[j - 1],  // 插入
              prevRow[j - 1]  // 替換
            )
        }
      }
      swap(&prevRow, &currRow)
    }
    return prevRow[n]
  }
}
