# AGENTS.md — Perch 開發與協同規範

> **專案代號**：`perch`
> **核心定位**：極簡、無多餘依賴、以安全邊界為核心的 Swift Agent Harness CLI 工具。

---

## 1. 專案願景與定位 (Vision & Purpose)

在自主 Agent（Autonomous Agents）與 LLM 執行環境中，給予 Agent 過度寬鬆或無防護的本機權限是嚴重的安全隱患。`perch` 的核心使命是提供一個**極致輕量、可預測且受嚴格安全隔離**的工具執行 Harness（Tool Execution Harness）。

### 核心原則
1. **極簡設計（Minimalism）**：只保留最核心的 4 種基礎能力，拒絕過度設計與肥大抽象。
2. **零信任路徑防禦（Zero-Trust Path Defense）**：將 Agent 的一切操作死鎖在指定的工作目錄（Workspace）內。
3. **無多餘依賴（Minimal Dependencies）**：最大化依賴 Swift 標準庫與 Foundation，減少供應鏈攻擊面與建置複雜度。

### 支援的 4 大核心工具
| 工具名稱 | 用途說明 | 安全限制 |
| :--- | :--- | :--- |
| `view_file` | 檢視指定檔案內容（支援行號範圍或完整讀取） | 嚴禁讀取 Workspace 外部檔案 |
| `write_file`| 寫入或覆寫檔案內容（支援自動建立父目錄） | 嚴禁寫入 Workspace 外部路徑 |
| `list_dir`  | 列出目錄結構與檔案清單 | 嚴禁列出或遍歷 Workspace 外部目錄 |
| `bash`      | 執行 Shell 指令並捕獲 stdout / stderr / exit code | 工作目錄強制鎖定在 Workspace，防範路徑逃逸 |

---

## 2. 技術選型與依賴策略 (Tech Stack & Dependencies)

### 2.1 技術選型
- **開發語言**：Swift 6.0+（嚴格遵循現代 Swift 並發與型別安全規範）
- **套件管理**：Swift Package Manager (SPM)
- **測試框架**：優先採用現代 **Swift Testing** (`import Testing`, `@Test`, `#expect`)，搭配必要時的 `XCTest`
- **程式碼風格規範**：統一遵循根目錄 [`.swift-format`](.swift-format)（縮排 2 空格、行寬限制 100 字元、自動排序 Import 等），使用 Swift 內建 `swift format` 進行格式化與檢查。

### 2.2 依賴控管準則（Phase 1 政策）
- **唯一允許的外部依賴**：[`apple/swift-argument-parser`](https://github.com/apple/swift-argument-parser) 用於建構型別安全的 CLI 命令列介面。
- **標準庫優先**：所有檔案 I/O、進程執行（Process / Pipe）、正規化路徑運算，一律使用 Swift 標準庫及 `Foundation`。
- **嚴禁引入額外第三方庫**：Phase 1 階段禁止引入第三方檔案監視、Shell 包裝、JSON 解析或網路套件。

---

## 3. 安全防禦準則（核心安全紅線）

所有工具執行時，**安全檢查必須先於任何 I/O 操作與 Process 呼叫**。任何試圖突破 Workspace 邊界的行為都必須立即中斷並回傳明確的安全性錯誤。

```
                    [ Agent Tool Request ]
                               │
                               ▼
               ┌───────────────────────────────┐
               │    Safety / Sandbox Barrier   │
               │  - Canonicalize Path          │
               │  - Resolve Symlinks (realpath)│
               │  - Subpath / Prefix Check     │
               │  - Sensitive Target Shield    │
               └───────────────┬───────────────┘
                               │
                      Pass? ───┴─── Fail?
                        │            │
                        ▼            ▼
               [ Execute Tool ]   [ Security Error ]
```

### 3.1 目錄遍歷（Path Traversal）防禦
- 禁止透過包含 `..`、多重斜線或相對路徑跳脫 Workspace。
- 所有路徑必須在標準化（Canonicalization）後，確認其絕對路徑之字首嚴格符合 `Workspace.standardizedFileURL.path`。

### 3.2 符號連結攻擊（Symlink Attack）防禦
- 在讀取、寫入或遍歷路徑前，必須解析符號連結（`resolvingSymlinksInPath` / `realpath`）。
- 若符號連結的最終目標（Target）位於 Workspace 外部，**必須直接拒絕並拋出安全違規**。
- 寫入檔案時，若目標路徑已存在且為指向外部的符號連結，一律禁止寫入。

### 3.3 危險根目錄防禦（Dangerous Root Shield）
- 嚴禁使用者將系統根目錄（`/`、`/etc`、`/var`、`/private`、`/System`、`/usr`）或使用者家目錄（`$HOME`）直接設為 Workspace。
- 只要 Workspace 鎖定在專案子目錄中，敏感憑證（如 `~/.ssh`、`~/.kube`）本來即位於 Workspace 外部，完全由零信任路徑邊界（Boundary Containment）自然阻擋，免去脆弱的字串黑名單維護。

### 3.4 跨平台 OS 級 Process 沙箱（SandboxProvider）
- 執行 Shell 指令時，優先採用作業系統原生無特權沙箱包裝：
  - **macOS**：利用內建 `/usr/bin/sandbox-exec`（Seatbelt Profile）動態將寫入權限鎖定在 Workspace，其餘系統目錄皆為唯讀。
  - **Linux**：利用 `bwrap`（Bubblewrap）無特權容器技術，將根目錄設為 `--ro-bind` 唯讀，僅將 Workspace 掛載為讀寫。
  - **Fallback**：環境不支援時回退為基礎進程約束（鎖定 `currentDirectoryURL`、淨化環境變數）。
- **巢狀沙盒相容規範（Nested Sandbox Notice）**：
  - macOS 核心不允許巢狀呼叫 `sandbox-exec`（回傳 `sandbox_apply: Operation not permitted`）。
  - 當 Agent 在受沙盒約束的 Shell 中執行自帶內部沙盒的建置/測試工具（如 SwiftPM、Bazel、Chromium/Puppeteer 等）時，必須附帶關閉內部巢狀沙盒的參數（例如 `swift build --disable-sandbox`、`swift test --disable-sandbox`、`bazel --spawn_strategy=local`）。
  - `BashTool` 於偵測到 `sandbox_apply` 失敗時，會自動回傳結構化診斷提示輔助修復。
- 設定執行逾時（Timeout）與輸出 Buffer 上限防 DoS。

---

## 4. 架構分層概念 (Architecture)

專案結構應清晰拆分為四大層級，職責單一：

```
Sources/
├── PerchCLI/                 # CLI 執行檔入口 Target (產出二進位檔名: perch)
│   ├── UI/                   # 終端機樣式與風格排版組件
│   │   ├── TerminalStyle.swift
│   │   └── PerchTheme.swift
│   └── PerchCommand.swift    # AI Agent 互動入口 (支援自然語言、/model、/help)
└── PerchCore/                # 核心領域邏輯與工具庫 Target
    ├── Core/
    │   ├── AgentTool.swift       # Tool Protocol 與標準介面
    │   ├── ToolResult.swift      # 執行結果封裝（success, failure, output）
    │   ├── ToolContext.swift     # 執行環境上下文（包含 Workspace 路徑等）
    │   └── ToolRegistry.swift    # 工具註冊與調度中樞
    ├── Model/
    │   ├── ToolCall.swift        # Model 產生的 Tool Call 結構
    │   ├── ChatMessage.swift     # 對話歷程訊息結構
    │   ├── ModelResponse.swift   # 模型回應型別 (message / toolCalls)
    │   ├── LLMClient.swift       # LLM Client 協議
    │   └── MockLocalModel.swift  # 本地測試模型 (支援意圖映射與安全邊界測試)
    ├── Agent/
    │   └── AgentLoop.swift       # Agent 對話與 Tool Calling 執行迴圈
    ├── Safety/
    │   ├── SafePathResolver.swift          # 路徑檢查器、正規化與符號連結驗證
    │   ├── SecurityError.swift             # 安全違規錯誤定義（Traversal, Escape, Root 等）
    │   ├── SandboxProvider.swift           # 跨平台沙盒協定與 Factory
    │   ├── SandboxedCommand.swift          # 沙盒指令封裝
    │   ├── MacOSSeatbeltSandboxProvider.swift # macOS Seatbelt (sandbox-exec)
    │   ├── LinuxBubblewrapSandboxProvider.swift # Linux Bubblewrap (bwrap)
    │   └── PassthroughSandboxProvider.swift# 基礎回退沙盒
    └── Tools/
        ├── ViewFileTool.swift    # 檢視檔案
        ├── WriteFileTool.swift   # 寫入檔案
        ├── ListDirTool.swift     # 列出目錄
        └── BashTool.swift        # 執行受限命令
```

### 核心介面概念設計
```swift
public protocol AgentTool: Sendable {
  var name: String { get }
  var description: String { get }
  func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult
}
```

---

## 5. 開發與 TDD 工作流規範 (TDD Workflow)

專案開發**嚴格執行測試驅動開發（Test-Driven Development, TDD）**，確保每項安全防護與工具邏輯都有防禦性測試覆蓋。

### 5.1 Red-Green-Refactor 循環
1. **Red（紅燈）**：
   - 針對新功能或安全邊界撰寫測試案例。
   - 執行 `swift test`，確認**測試必須如期失敗**（確保測試並非偽陽性）。
2. **Green（綠燈）**：
   - 撰寫最少且足夠的業務邏輯程式碼，使測試通過。
   - 再次執行 `swift test` 確保綠燈。
3. **Refactor（重構）**：
   - 在測試保護下清理程式碼、去除重複、優化架構與命名。
   - 執行 `swift format format --in-place --recursive Sources Tests` 確保排版完全符合規範。
   - 保持所有測試持續通過。

### 5.2 測試撰寫核心原則
- **安全邊界先於正常流程**：先測試 `../` 越界、符號連結逃逸、黑名單路徑，再測試正常檔案操作。
- **獨立暫存測試環境**：每個測試案例必須使用獨立的臨時目錄（`FileManager.default.temporaryDirectory`），測試結束後自動清理，不可互相干擾。

### 5.3 常用開發與建置指令

```bash
# 1. 抓取依賴與解析 Package
swift package resolve

# 2. 建置除錯版本 (Debug Build，在 Perch 沙盒 Harness 內執行時請加上 --disable-sandbox)
swift build --disable-sandbox

# 3. 執行所有測試案例
swift test --disable-sandbox

# 4. 執行特定測試套件或測試方法 (Swift Testing / XCTest)
swift test --disable-sandbox --filter SafePathResolverTests
swift test --disable-sandbox --filter SafePathResolverTests/testBlockSymlinkEscape

# 5. 建置正式發布版本 (Release Build)
swift build -c release --disable-sandbox

# 6. 程式碼格式化與靜態風格檢查
swift format format --in-place --recursive Sources Tests
swift format lint --recursive Sources Tests
```

---

## 6. 錯誤處理與輸出規範

- 工具執行失敗時，區分「工具正常執行但發生操作錯誤」（如檔案不存在）與「安全性阻斷」（如試圖逃逸 Workspace）。
- 嚴禁靜默忽略任何 I/O 錯誤或路徑驗證失敗。
- CLI 必須輸出結構化、對 LLM 友善的錯誤訊息，清晰指出失敗原因與違反的安全邊界。
