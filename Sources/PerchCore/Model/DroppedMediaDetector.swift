import Foundation

/// 負責解析終端機貼上（Paste）或拖曳（Drag & Drop）進來的文字內容，判斷是否為本機圖片檔案。
public enum DroppedMediaDetector {
  /// 支援識別的圖片副檔名清單
  public static let imageExtensions: Set<String> = [
    "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tiff", "tif", "ico", "heic", "heif", "avif",
  ]

  /// 解析字串中是否為一個或多個合法的圖片檔案路徑。
  /// 若所有提取出的項目皆為存在的圖片檔案，回傳標準化後的絕對路徑陣列；
  /// 若包含任何非圖片檔案、不存在的路徑、或為一般自然語言文字，回傳 nil（維持一般文字貼上處理）。
  public static func extractImagePaths(
    from text: String,
    workspaceURL: URL? = nil,
    fileManager: FileManager = .default
  ) -> [String]? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    // 1. 先嘗試整體單一檔案路徑（針對未加引號但含空格的路徑，例如 /Users/joe/my image.png ）
    if let singlePath = resolveImagePath(
      candidate: trimmed, workspaceURL: workspaceURL, fileManager: fileManager)
    {
      return [singlePath]
    }

    // 2. 解析多個 Token（支援單引號、雙引號、反斜線跳脫空格、空格或換行分隔）
    let tokens = tokenize(trimmed)
    guard !tokens.isEmpty else { return nil }

    var result: [String] = []
    for token in tokens {
      guard
        let resolved = resolveImagePath(
          candidate: token, workspaceURL: workspaceURL, fileManager: fileManager)
      else {
        // 只要有一個 token 不是存在的圖片檔案，代表這是一般文字貼上，回傳 nil
        return nil
      }
      if !result.contains(resolved) {
        result.append(resolved)
      }
    }

    return result.isEmpty ? nil : result
  }

  /// 檢查單一候選字串是否為存在的圖片檔案，若是則回傳標準化後的絕對路徑
  public static func resolveImagePath(
    candidate: String,
    workspaceURL: URL? = nil,
    fileManager: FileManager = .default
  ) -> String? {
    var raw = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return nil }

    // 移除外層成對的單引號或雙引號
    if (raw.hasPrefix("'") && raw.hasSuffix("'")) || (raw.hasPrefix("\"") && raw.hasSuffix("\"")),
      raw.count >= 2
    {
      raw = String(raw.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // 處理 file:// 協議
    if raw.hasPrefix("file://") {
      if let url = URL(string: raw), url.isFileURL {
        raw = url.path
      } else {
        raw = String(raw.dropFirst(7))
      }
    }

    // 處理反斜線跳脫空格 "\ " -> " "
    raw = raw.replacingOccurrences(of: "\\ ", with: " ")

    // 展開家目錄波浪號 "~"
    raw = (raw as NSString).expandingTildeInPath

    // 判斷是否為相對路徑並結合 workspaceURL
    let fileURL: URL
    if raw.hasPrefix("/") {
      fileURL = URL(fileURLWithPath: raw).standardized
    } else if let ws = workspaceURL {
      fileURL = ws.appendingPathComponent(raw).standardized
    } else {
      fileURL = URL(fileURLWithPath: raw).standardized
    }

    // 檢查副檔名是否為支援的圖片
    let ext = fileURL.pathExtension.lowercased()
    guard imageExtensions.contains(ext) else { return nil }

    // 檢查檔案是否存在且非目錄
    var isDir: ObjCBool = false
    guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
      return nil
    }

    return fileURL.path
  }

  /// 將貼上的字串拆解為候選路徑 Token（處理單引號、雙引號、反斜線空格）
  public static func tokenize(_ input: String) -> [String] {
    var tokens: [String] = []
    var current = ""
    var inSingleQuote = false
    var inDoubleQuote = false
    var isEscaped = false

    for char in input {
      if isEscaped {
        current.append(char)
        isEscaped = false
        continue
      }

      if char == "\\" && !inSingleQuote {
        isEscaped = true
        continue
      }

      if char == "'" && !inDoubleQuote {
        inSingleQuote.toggle()
        continue
      }

      if char == "\"" && !inSingleQuote {
        inDoubleQuote.toggle()
        continue
      }

      if (char == " " || char == "\t" || char == "\n" || char == "\r") && !inSingleQuote
        && !inDoubleQuote
      {
        if !current.isEmpty {
          tokens.append(current)
          current = ""
        }
        continue
      }

      current.append(char)
    }

    if !current.isEmpty {
      tokens.append(current)
    }

    return tokens
  }
}
