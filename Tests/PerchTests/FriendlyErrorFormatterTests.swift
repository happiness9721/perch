import Foundation
import PerchCore
import Testing

@Suite("使用者友善錯誤訊息格式化測試 (FriendlyErrorFormatter)")
struct FriendlyErrorFormatterTests {

  @Test("✅ 正確將 NSURLErrorTimedOut (Code=-1001) 轉化為易讀中文提示並移除 ObjC UserInfo")
  func testFormatNSURLErrorTimedOut() {
    let userInfo: [String: Any] = [
      "_kCFStreamErrorCodeKey": -2102,
      NSLocalizedDescriptionKey: "The request timed out.",
      "NSErrorFailingURLStringKey": "https://integrate.api.nvidia.com/v1/chat/completions",
    ]
    let nsError = NSError(domain: NSURLErrorDomain, code: -1001, userInfo: userInfo)

    let formatted = FriendlyErrorFormatter.format(nsError)
    #expect(formatted.contains("連線請求逾時"))
    #expect(formatted.contains("The request timed out"))
    #expect(!formatted.contains("Error Domain="))
    #expect(!formatted.contains("UserInfo="))
    #expect(!formatted.contains("_kCFStreamErrorCodeKey"))
  }

  @Test("✅ 正確將 URLError(.timedOut) 轉化為易讀中文提示")
  func testFormatURLErrorTimedOut() {
    let urlError = URLError(.timedOut)
    let formatted = FriendlyErrorFormatter.format(urlError)
    #expect(formatted.contains("連線請求逾時"))
    #expect(!formatted.contains("Error Domain="))
  }

  @Test("✅ 正確格式化 PerchAPIError.requestTimeout 包含重試次數與目標伺服器")
  func testFormatPerchAPIRequestTimeout() {
    let error = PerchAPIError.requestTimeout(
      url: "https://integrate.api.nvidia.com/v1",
      attempts: 3
    )
    let formatted = FriendlyErrorFormatter.format(error)

    #expect(formatted.contains("連線請求逾時"))
    #expect(formatted.contains("已連續重試 3 次"))
    #expect(formatted.contains("https://integrate.api.nvidia.com/v1"))
  }

  @Test("✅ 正確解析 HTTP 狀態碼與 JSON 中的 error message")
  func testFormatHTTPStatusErrorsWithJSONBody() {
    // 401 Unauthorized
    let authBody = """
      {"error": {"message": "Invalid API key provided", "type": "invalid_request_error"}}
      """
    let err401 = PerchAPIError.httpError(statusCode: 401, body: authBody)
    let msg401 = FriendlyErrorFormatter.format(err401)
    #expect(msg401.contains("HTTP 401 Unauthorized"))
    #expect(msg401.contains("API Key 無效或未提供"))
    #expect(msg401.contains("Invalid API key provided"))

    // 429 Too Many Requests
    let rateBody = """
      {"error": {"message": "Rate limit reached for requests", "code": "rate_limit_exceeded"}}
      """
    let err429 = PerchAPIError.httpError(statusCode: 429, body: rateBody)
    let msg429 = FriendlyErrorFormatter.format(err429)
    #expect(msg429.contains("HTTP 429 Too Many Requests"))
    #expect(msg429.contains("Rate limit reached"))

    // 500 Internal Server Error
    let err500 = PerchAPIError.httpError(statusCode: 500, body: "")
    let msg500 = FriendlyErrorFormatter.format(err500)
    #expect(msg500.contains("HTTP 500 Internal Server Error"))
    #expect(msg500.contains("服務端暫時異常"))

    // 504 Gateway Timeout
    let err504 = PerchAPIError.httpError(statusCode: 504, body: "")
    let msg504 = FriendlyErrorFormatter.format(err504)
    #expect(msg504.contains("HTTP 504 Gateway Timeout"))
    #expect(msg504.contains("閘道回應逾時"))
  }

  @Test("✅ 正確格式化常見網路斷線與連線失敗錯誤")
  func testFormatNetworkErrors() {
    let noNet = URLError(.notConnectedToInternet)
    #expect(FriendlyErrorFormatter.format(noNet).contains("目前沒有網際網路連線"))

    let connLost = URLError(.networkConnectionLost)
    #expect(FriendlyErrorFormatter.format(connLost).contains("網路連線中斷"))

    let cannotConnect = URLError(.cannotConnectToHost)
    #expect(FriendlyErrorFormatter.format(cannotConnect).contains("無法連線至模型伺服器"))

    let noHost = URLError(.cannotFindHost)
    #expect(FriendlyErrorFormatter.format(noHost).contains("找不到伺服器主機"))
  }

  @Test("✅ 正確格式化 SecurityError 安全邊界錯誤")
  func testFormatSecurityErrors() {
    let traversal = SecurityError.pathTraversal(path: "../../etc/passwd")
    let msgTraversal = FriendlyErrorFormatter.format(traversal)
    #expect(msgTraversal.contains("安全邊界阻擋"))
    #expect(msgTraversal.contains("../../etc/passwd"))

    let symlink = SecurityError.symlinkEscape(path: "link", destination: "/etc")
    let msgSymlink = FriendlyErrorFormatter.format(symlink)
    #expect(msgSymlink.contains("安全邊界阻擋"))
    #expect(msgSymlink.contains("/etc"))
  }

  @Test("✅ isTimeout 屬性能精準識別各類別之逾時錯誤")
  func testIsTimeoutDetection() {
    #expect(URLError(.timedOut).isTimeout)
    #expect(NSError(domain: NSURLErrorDomain, code: -1001).isTimeout)
    #expect(NSError(domain: "kCFErrorDomainCFNetwork", code: -1001).isTimeout)
    #expect(PerchAPIError.requestTimeout(url: "https://api.nvidia.com", attempts: 1).isTimeout)
    #expect(PerchAPIError.httpError(statusCode: 504, body: "").isTimeout)
    #expect(PerchAPIError.httpError(statusCode: 408, body: "").isTimeout)

    // 非逾時錯誤應為 false
    #expect(!URLError(.cannotConnectToHost).isTimeout)
    #expect(!PerchAPIError.httpError(statusCode: 401, body: "").isTimeout)
    #expect(!SecurityError.pathTraversal(path: "x").isTimeout)
  }
}
