# perch

[English](README.md) | 繁體中文

Perch 是一套極簡的本機 Swift Agent Harness，可在工作區中執行程式設計
Agent。它提供終端機介面以及沙箱化的工具執行環境，支援 AI 協助軟體開發。

Perch 使用 Swift 6 實作，目的在於將檔案與 Shell 操作限制在指定的工作區內。

## 功能

- 互動式終端機 REPL 與單次執行模式
- 嚴格限制工作區路徑
- 核心工具：`read`、`write`、`edit` 與 `bash`
- 支援 OpenAI 相容、Anthropic、Gemini 與本機 mock 模型
- 模型、推理層級、追蹤、權杖與工作階段控制
- 透過工作區信任驗證的選用 MCP 工具
- 延遲載入技能與工作區 `AGENTS.md` 上下文
- 使用 SQLite 儲存工作階段與待辦事項
- macOS Seatbelt 與 Linux Bubblewrap 沙箱提供者

## 系統需求

- Swift 6.0 或更新版本
- macOS 13 或更新版本，或 Linux
- 已設定一個模型提供者，或使用內建的 `mock-local` 測試模型

## 建置

解析相依套件並建置套件：

```bash
swift package resolve
swift build
```

執行檔位於 `.build/debug/perch`。

若要直接建置並執行：

```bash
swift run perch
```

## 使用方式

### 互動模式

啟動 REPL：

```bash
.build/debug/perch
```

也可以明確指定互動子命令：

```bash
.build/debug/perch interactive
```

預設工作區是目前目錄。使用 `--workspace` 指定另一個工作區：

```bash
.build/debug/perch interactive --workspace /path/to/project
```

常用選項包括：

- `--workspace <path>`：工作區覆寫
- `--model <name>`：模型覆寫
- `--reasoning <tier>`：推理層級覆寫
- `--tracing`：啟用要求與回應追蹤
- `--tokens`：顯示權杖使用量
- `--resume`：繼續最近一次工作區工作階段
- `--session <id>`：繼續指定的工作階段

在 REPL 中可使用 `/help` 查看 `/ask`、`/todo`、`/model`、`/skills`、
`/mcp`、`/resume`、`/settings`、`/tracing` 與 `/tokens` 等命令。

`/ask <question>` 在唯讀模式中執行。一般回合中的工具執行僅限於選定的工作區。

### 單次執行模式

執行一項自然語言任務：

```bash
.build/debug/perch run "Inspect this workspace and summarize the project"
```

使用唯讀問題：

```bash
.build/debug/perch run "/ask What is this project?"
```

可視需要加入模型與工作區選項：

```bash
.build/debug/perch run --workspace /path/to/project --model mock-local "Explain the current workspace"
```

## 專案結構

```text
Sources/
  PerchCLI/       CLI 入口點、REPL、終端機介面
  PerchCore/      Agent 迴圈、工具、模型客戶端、安全、工作階段與 MCP
Tests/
  PerchCoreTests/ PerchCore 單元與整合測試
  PerchTests/     CLI 與 Harness 測試
Package.swift     Swift 套件與執行檔／程式庫目標
```

## 測試

```bash
swift test
```

Swift 原始碼使用儲存庫中的 `.swift-format` 設定。格式化與 lint 檢查使用
Swift 工具鏈內建的 `swift format` 呢令：

```bash
swift format format --in-place --recursive Sources Tests
swift format lint --recursive Sources Tests
```

選用 `swift-format` 而不是額外的 lint 相依套件，例如 SwiftLint，因為它遵循
儲存庫的單一工具鏈與最小相依性原則，並可供 Swift 開發者與 CI 一致使用。

## 安全性

Perch 會解析工作區路徑、拒絕路徑穿越與受保護的目標，並在檔案操作前
檢查符號連結與檔案描述符。Shell 執行會在可用時使用作業系統特定的沙箱提供者；
Linux 使用 Bubblewrap，macOS 使用 Seatbelt。

專案範圍的 MCP 設定在伺服器啟動前需要明確信任。

## 架構

一頁實作導讀請見 [Architecture](docs/architecture.md)；
可重現的本機 trace 範例請見 [Trace Examples](docs/trace-examples.md)。

## 教學用途與維護狀態

此儲存庫定位為**教學與參考成品**，用於學習 Agent Harness 架構、工具安全、
模型提供者適配、追蹤紀錄與本機工作階段行為。可供研究、fork 與修改，
但專案不再進行積極維護，不再規劃新功能、不承諾定期發布或主動修復所有問題。

內建的 mock-local 模型不需要 API key，可用於重現文件中的 trace 範例。

## 授權

MIT License。Copyright (c) 2026 Joe Jiang。
