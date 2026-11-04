import Foundation

extension Error {
  /// 判斷當前錯誤是否為各層級（URLError、NSError、PerchAPIError 或 HTTP 408/504）之逾時錯誤
  public var isTimeout: Bool {
    if let urlError = self as? URLError {
      if urlError.code == .timedOut {
        return true
      }
    }

    let nsError = self as NSError
    if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorTimedOut {
      return true
    }
    if nsError.domain == "kCFErrorDomainCFNetwork" && nsError.code == -1001 {
      return true
    }

    if let apiError = self as? PerchAPIError {
      switch apiError {
      case .requestTimeout:
        return true
      case .httpError(let code, _):
        return code == 408 || code == 504
      default:
        break
      }
    }

    let desc = localizedDescription.lowercased()
    if desc.contains("timed out") || desc.contains("timeout") {
      return true
    }
    return false
  }
}

public enum FriendlyErrorFormatter {
  /// 將底層網路、API、安全邊界等錯誤格式化為人類可讀且結構清晰的使用者友善訊息
  public static func format(_ error: Error) -> String {
    // 1. PerchAPIError
    if let apiError = error as? PerchAPIError {
      switch apiError {
      case .requestTimeout(let url, let attempts):
        let target = url.isEmpty ? "模型伺服器" : url
        return "連線請求逾時 (Request timed out)：已連續重試 \(attempts) 次，\(target) 仍未回應。請確認網路連線或稍後再試。"

      case .httpError(let statusCode, let body):
        let detail = extractErrorMessage(from: body)
        let detailSuffix =
          detail.isEmpty
          ? (body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "" : "：\(body.prefix(200))")
          : "：\(detail)"

        switch statusCode {
        case 401:
          return
            "身份驗證失敗 (HTTP 401 Unauthorized)：API Key 無效或未提供。請檢查 ~/.perch/agent/auth.json\(detailSuffix)"
        case 403:
          return "存取權限不足 (HTTP 403 Forbidden)：目前憑證無權限存取該模型或端點\(detailSuffix)"
        case 404:
          return "找不到模型或端點 (HTTP 404 Not Found)：請確認模型 ID 或端點 URL 是否正確\(detailSuffix)"
        case 429:
          return "請求頻率過高或額度超限 (HTTP 429 Too Many Requests)：請稍候重試或檢查 API 帳戶額度\(detailSuffix)"
        case 500:
          return "模型伺服器內部錯誤 (HTTP 500 Internal Server Error)：服務端暫時異常，請稍後重試\(detailSuffix)"
        case 502:
          return "通訊閘道錯誤 (HTTP 502 Bad Gateway)：上游模型伺服器無回應\(detailSuffix)"
        case 503:
          return "模型服務暫時不可用 (HTTP 503 Service Unavailable)：服務過載或維護中\(detailSuffix)"
        case 504:
          return "閘道回應逾時 (HTTP 504 Gateway Timeout)：模型伺服器處理時間過長\(detailSuffix)"
        default:
          return "模型 API 回傳錯誤 (HTTP \(statusCode))\(detailSuffix)"
        }

      case .invalidResponse(let msg):
        return "模型回應解析失敗：\(msg)"

      case .networkUnavailable(let msg):
        return "網路連線失敗：\(msg)"
      }
    }

    // 2. URLError
    if let urlError = error as? URLError {
      switch urlError.code {
      case .timedOut:
        return "連線請求逾時 (The request timed out)，無法取得模型回應。請確認網路連線或稍後再試。"
      case .cannotConnectToHost:
        return "無法連線至模型伺服器 (Cannot connect to host)，請確認 baseUrl 端點網址或網路狀態。"
      case .networkConnectionLost:
        return "網路連線中斷 (Network connection lost)，請檢查網路環境。"
      case .notConnectedToInternet:
        return "目前沒有網際網路連線 (Not connected to internet)，請檢查網路設定。"
      case .cannotFindHost:
        return "找不到伺服器主機 (Cannot find host)，請確認網址是否正確。"
      case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
        .serverCertificateHasUnknownRoot:
        return "安全連線建立失敗 (SSL/TLS 憑證或安全連線異常)。"
      default:
        return "網路連線異常：\(urlError.localizedDescription)"
      }
    }

    // 3. NSError (檢查 NSURLErrorDomain / kCFErrorDomainCFNetwork 等底層 ObjC 錯誤)
    let nsError = error as NSError
    if nsError.domain == NSURLErrorDomain || nsError.domain == "kCFErrorDomainCFNetwork" {
      if nsError.code == NSURLErrorTimedOut || nsError.code == -1001 {
        return "連線請求逾時 (The request timed out)，無法取得模型回應。請確認網路連線或稍後再試。"
      }
      if nsError.code == NSURLErrorCannotConnectToHost || nsError.code == -1004 {
        return "無法連線至模型伺服器 (Cannot connect to host)，請確認 baseUrl 端點網址或網路狀態。"
      }
      if nsError.code == NSURLErrorNotConnectedToInternet || nsError.code == -1009 {
        return "目前沒有網際網路連線 (Not connected to internet)，請檢查網路設定。"
      }
      if nsError.code == NSURLErrorNetworkConnectionLost || nsError.code == -1005 {
        return "網路連線已中斷 (Network connection lost)。"
      }
    }

    // 4. SecurityError
    if let secError = error as? SecurityError {
      switch secError {
      case .outsideWorkspace(let path):
        return "安全邊界阻擋：存取路徑 '\(path)' 位於工作目錄外部。"
      case .pathTraversal(let path):
        return "安全邊界阻擋：禁止目錄遍歷存取 '\(path)'，所有操作必須在 Workspace 內部。"
      case .symlinkEscape(let path, let destination):
        return "安全邊界阻擋：符號連結 '\(path)' 指向外部目標 '\(destination)'。"
      case .dangerousWorkspaceRoot(let path):
        return "安全邊界阻擋：禁止將系統敏感目錄或家目錄 '\(path)' 設為工作目錄。"
      case .protectedWorkspacePath(let path):
        return "安全保護限制：禁止修改受保護路徑 '\(path)'。"
      case .sensitiveFileBlocked(let path):
        return "安全保護限制：禁止讀取機密憑證檔案 '\(path)'。"
      case .hardlinkBlocked(let path, let linkCount):
        return "安全保護限制：檔案 '\(path)' 具有多重硬連結 (count=\(linkCount))，禁止存取。"
      case .irregularFileBlocked(let path):
        return "安全保護限制：路徑 '\(path)' 不是一般檔案 (如 FIFO、Socket 或裝置節點)。"
      case .fileTooLarge(let path, let size, let limit):
        return "安全限制：檔案 '\(path)' 大小 (\(size) bytes) 超過上限 (\(limit) bytes)。"
      case .sandboxUnavailable(let reason):
        return "沙盒環境錯誤：\(reason)"
      }
    }

    // 5. Fallback：清理 NSError debug 輸出，避免 dump UserInfo / 記憶體指標
    let rawDescription = error.localizedDescription
    if !rawDescription.isEmpty && !rawDescription.hasPrefix("Error Domain=") {
      return rawDescription
    }

    if let localizedDesc = nsError.userInfo[NSLocalizedDescriptionKey] as? String,
      !localizedDesc.isEmpty
    {
      return localizedDesc
    }

    return String(describing: error)
  }

  /// 從 JSON 回應主體中提取模型端回傳的錯誤細節字串
  private static func extractErrorMessage(from body: String) -> String {
    guard let data = body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return ""
    }

    if let errorObj = json["error"] as? [String: Any],
      let message = errorObj["message"] as? String, !message.isEmpty
    {
      return message
    }
    if let message = json["message"] as? String, !message.isEmpty {
      return message
    }
    if let detail = json["detail"] as? String, !detail.isEmpty {
      return detail
    }
    return ""
  }
}
