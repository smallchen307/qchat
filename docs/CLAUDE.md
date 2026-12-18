# QChat (錢聊) — 專案上下文文件

> 給 AI 助手（Claude、Cursor、Codex、Windsurf 等）閱讀的專案脈絡與設計決策紀錄。
> 更新日期：2026-12-17
> 對應規格版本：v0.2

---

## 專案定位

**QChat（錢聊）** 是一個**沒有自建 App／網頁介面**的個人財務系統：
- **唯一入口**：ChatGPT（Plus/Pro）自訂連接器 → 遠端 MCP 伺服器
- **部署**：Cloudflare Workers + D1 (SQLite) + 自訂網域 `mcp.<你的網域>`
- **核心哲學**：AI 只負責對話與調度，所有金額、分類、帳單、規則、報表由伺服器計算驗證
- **目標使用者**：台灣、長期使用 AndroMoney、想要「聊天就記帳、分類準、不猜、可回溯」的進階記帳者

---

## 關鍵設計決策（不得隨意更動）

### 1. 付款方式**不預設**
- 系統不假設現金、信用卡、Apple Pay、街口支付任何一種
- 使用者未指定且無唯一路由命中 → 回 `needs_input` 詢問
- 無回退預設值（連現金都不預設）

### 2. 先確認再存
- 所有寫入（含設定變更）走 `propose_*` → `confirm_proposal` 兩階段
- Proposal 有過期時間（預設 10 分鐘）、冪等鍵、狀態機
- 模型不得自行 propose 再 confirm，必須等使用者明確肯定

### 3. 不確定不猜（分類瀑布）
```
使用者明確說出的分類（仍需確認）
  ↓ 無
使用者規則（依優先序）
  ↓ 無
系統內建詞庫（約 150 條台灣常用商家關鍵字）
  ↓ 無
needs_input（可附 AI 建議，source=ai_suggested，不可自動採用）
```
- AI 建議只能放 `classification.suggestion`，不可偽裝成 `rule` 或 `stated`

### 4. 複式帳本核心，語意操作
- 使用者講「全聯 356 刷台新卡」→ 系統自動產生正確分錄
- 儲值、繳卡費、轉帳、點數折抵、分期、退款都有明確規則，不重複認列
- 金額整數（分）、雙日期（消費日/入帳日）、雙金額（原幣/本位幣）

### 5. 收款 ≠ 收入
- 只有外部收款（薪資、小費、中獎、貨款）才計收入
- 電子支付帳戶提領、帳戶互轉 = 轉帳
- 應收沖銷 = 收回資產，不重複計收入
- 退款預設沖減原交易/原分類，無原交易才記「退款」收入分類

### 6. 三層支付鏈
| 層 | 說明 | 範例 |
|---|---|---|
| 消費事件 | 買了什麼、商家、分類 | 全聯、356、超市 |
| 支付工具 | 結帳用什麼工具 | 街口支付、實體卡、Apple Pay |
| 資金來源 | 實際扣哪個帳戶 | 街口帳戶 200、街口幣 100、台新卡 56 |

- 路由規則可依支付工具、商家、分類、金額、日期、方向決定資金來源
- 混合付款：一筆交易多個 tender，總額必等於交易金額
- 街口支付綁信用卡 = 支付工具街口、資金來源信用卡，不扣街口帳戶餘額

### 7. 信用卡生命週期
- 每張卡獨立設定：結帳日、繳款日、認列依據、額度、年利率、回饋方案、帳單摘要別名
- 消費日一次認列支出；分期每期只影響負債/帳單/現金流
- 待入帳授權先記錄，請款後配對更新

### 8. 點數子帳本
- 點數不是貨幣；賺點不影響支出
- 折抵時支出金額不變，tender 多一筆點數
- 批次到期 FEFO；回饋規則可設卡別/分類/商家/期間/上限

### 9. 認證策略
- MVP：高熵靜態 token（URL query `?key=` 或 `Authorization: Bearer`）+ HTTPS + 速率限制
- 認證層做成可替換介面，正式版再升 OAuth 2.1 + DCR / Passkey
- 讀寫分權：可發行唯讀 token

### 10. 不做的事
- 不建 iOS/Android App、不建獨立網頁 UI
- 不直連銀行（不存網銀帳密，改匯入對帳單）
- 不做多使用者即時協作 UI（共享帳本以對話+權限模型為主，P1）
- 不做專業會計/營業稅申報（只提供可匯出的報帳資料）

---

## 資料模型關鍵表（D1 / SQLite）

| 表 | 用途 | 關鍵約束 |
|---|---|---|
| `ledgers` | 帳本 | base_currency DEFAULT 'TWD' |
| `accounts` | 帳戶/信用卡 | type CHECK、UNIQUE(ledger_id,name)、**無 is_default** |
| `payment_methods` | 支付工具 | pay_enabled/receive_enabled 分開 |
| `payment_routes` | 路由 | direction(pay/receive)、priority、conditions_json |
| `categories` | 收入/支出分類 | kind(expense/income)、is_system |
| `merchants` / `merchant_aliases` | 商家主檔與別名 | normalized_alias 索引 |
| `rules` | 規則引擎 | priority 降冪、conditions/actions JSON |
| `transactions` | 語意交易主檔 | kind/purpose/status、雙日期、總額分 |
| `transaction_splits` | 拆分類/明細 | amount_minor > 0、sum=total |
| `transaction_tenders` | 付款組成 | 含點數、外幣、禮券、sum=total |
| `journal_postings` | 複式分錄 | 借貸平衡、本位幣計 |
| `card_profiles` / `card_statements` / `installment_*` | 信用卡/分期 | 結帳日 1-28、週期唯一 |
| `reward_programs` / `point_lots` / `point_entries` | 點數 | FEFO 索引 |
| `documents` / `document_items` | 發票/收據/對帳單 | 多對多連結交易 |
| `budgets` / `sinking_funds` | 預算/沉沒基金 | scope、rollover |
| `recurring_templates` | 定期交易 | recurrence_rule、auto_post |
| `import_batches` / `import_rows` | 匯入 | 指紋去重、rollback |
| `reconciliations` | 對帳 | 差額調整、可撤銷 |
| `proposals` | 所有寫入預覽 | idempotency_key UNIQUE、狀態機 |
| `audit_events` | 審計紀錄 | 含 before/after JSON |
| `receivables` | 應收/代墊/借出 | counterparty、status |
| `holdings` / `loans` / `assets` | 投資/貸款/資產 | P1/P2 預留 |

---

## MCP 工具面（12 個核心工具）

### 讀取工具
| 工具 | 主要 action |
|---|---|
| `get_context` | 今日日期、時區、帳戶、支付工具、分類、商家、規則、預算、待確認、近期到期 |
| `query_ledger` | search_transactions、get_transaction、list_pending、list_upcoming、list_rules、duplicate_candidates、data_health、get_statement、get_installments、get_points |
| `get_report` | spending_summary、income_vs_expense、category_trends、merchant_ranking、budget_status、cashflow_forecast、net_worth、subscription_audit、card_summary、tax_summary、income_report、custom_query |
| `get_proposal` | 重取提案內容 |
| `export_data` | csv/json/beancount、scope |

### 寫入工具（全部 two-phase）
| 工具 | 用途 |
|---|---|
| `propose_transactions` | 支出、收入、轉帳(儲值/繳卡費)、退款、調整；含 splits、tenders、分期、點數、外幣 |
| `propose_transaction_changes` | 更新、刪除/軟刪、還原、拆分、合併重複、批次改分類、分類待確認、連結退款、對帳、撤銷對帳 |
| `propose_config_changes` | 帳戶、支付工具、路由、分類、商家/別名、規則、預算、沉沒基金、定期交易、回饋方案、期初餘額、分期覆寫 |
| `propose_document` | 發票、收據、刷卡簽單、對帳單、保固；品項、OCR、連結交易 |
| `propose_import` | 結構化列、欄位映射、預覽、去重、衝突、套用規則結果 |
| `confirm_proposal` | 提交 proposal（冪等） |
| `cancel_proposal` | 取消 |
| `undo` | 撤銷已提交操作（反向分錄/還原快照） |

---

## 開發里程碑與任務

詳細見 `../qchat-implementation-tasks.md`（在專案根目錄上層 `outputs/` 資料夾）。

### Milestone 0：基礎與骨架
- M0-1 專案初始化（package.json、tsconfig、wrangler.jsonc、.dev.vars、.gitignore）
- M0-2 D1 Schema（migrations/0001_init.sql，含種子資料）
- M0-3 MCP 無狀態 Worker（createMcpHandler、密鑰驗證、速率限制、/health、CORS）
- M0-4 get_context、export_data
- M0-5 Proposal 基本流程（propose/confirm/cancel/undo）
- M0-6 部署、綁定自訂網域、ChatGPT 連接器驗證、煙霧測試

### Milestone 1：正確的日常記帳核心（P0）
- M1-1 帳戶 CRUD、支付工具、路由（對話式批次設定）
- M1-2 分類、商家、規則引擎（乾跑、套用歷史、學習規則、分類瀑布）
- M1-3 交易核心：收入/支出/轉帳/退款/拆分/混合付款/分期/外幣（不變量驗證）
- M1-4 **收款、收入與應收（P0 完整）**：收入分類、收款路由、電子支付收款、毛額/費用/淨額、小費、中獎、退款不重複、應收沖銷、收入規則、收入報表
- M1-5 基本查詢與報表（SQL 計算、含統計區間/筆數/排除條件）
- M1-6 匯入（結構化列、預覽、去重、rollback）
- M1-7 基本預算、定期交易、對帳（第一版）
- M1-8 黃金測試集（≥100 筆）、不變量測試、煙霧測試

---

## 環境變數與密鑰

| 環境 | MCP_API_KEY | D1 Database ID | 其他 |
|---|---|---|---|
| local | `.dev.vars` | 本機 `.wrangler/state/d1` |  |
| production | Cloudflare Dashboard Secrets | 遠端 D1 | R2 bucket (P1)、KV (P1 速率限制) |

---

## 測試資料集（需建立）

- 信用卡結帳日邊界（月末、閏年、跨年、例假日順延）
- 分期（0 利率、計息、提前清償、退款取消）
- 街口支付路由（錢包餘額、綁定信用卡、混合付款、自動加值）
- 收入：薪資、小費、中獎、平台撥款、退款
- 應收：代墊、分期收款、逾期
- 退款：全額、部分、連結原交易、沿原路徑沖回
- 混合付款：信用卡+點數+禮券+現金
- 附件：無附檔案、有 OCR 文字、之後補上
- 無預設付款路由 → 需回 `needs_input`

---

## 專案根目錄結構

```
/Users/smallchen307/Programming/qchat/
├── package.json
├── tsconfig.json
├── wrangler.jsonc
├── .dev.vars
├── .gitignore
├── migrations/
│   └── 0001_init.sql
├── src/
│   └── index.ts          # MCP Worker 進入點
├── scripts/
│   └── smoke-test.mjs
├── tests/
│   ├── golden.test.ts
│   ├── invariants.test.ts
│   └── ...
└── docs/
    ├── CLAUDE.md          # 本檔案
    └── ...
```

---

## 給後續 AI 的提醒

1. **不要**新增任何預設帳戶或付款方式（連現金都不預設）
2. **不要**讓模型自行分類未知商家（一定要走 needs_input）
3. **不要**在同一輪對話 propose 再 confirm
4. **一定要**驗證 splits/tenders 合計 = total、journal_postings 借貸平衡
5. **一定要**先寫入 proposals(status=pending)，confirm 才寫正式表
6. **一定要**保留 audit_events（含 before/after JSON）
7. 所有金額用整數最小單位（分），禁止浮點數
8. 日期用 ISO 字串，業務時區 Asia/Taipei
9. 規則引擎：使用者規則 priority > 系統規則，條件完整支援
10. 收入規則共用規則引擎 direction=income

---

## 規格與任務文件位置

- 規格書（v0.2）：`/Users/smallchen307/Documents/Codex/2026-12-17/andromoney-ai/outputs/andromoney-ai-spec.md`
- 實作任務清單：`/Users/smallchen307/Documents/Codex/2026-12-17/andromoney-ai/outputs/qchat-implementation-tasks.md`
- 本上下文文件：`docs/CLAUDE.md`

---

## 聯絡與決策紀錄

專案討論脈絡：
- 使用者原用 AndroMoney，缺 AI、介面舊、同步問題
- 需求：iPhone、多裝置同步、ChatGPT 聊天記帳、自動分類正確
- 選擇：自建遠端 MCP（Cloudflare Workers + D1），ChatGPT Plus/Pro 唯一入口
- 關鍵決策：不預設付款方式、先確認再存、收款≠收入、三層支付鏈、信用卡分期、點數子帳本、靜態 token MVP、不遷移 AndroMoney 舊資料
- 專案命名：QChat（錢聊），英文品牌 QChat
- 開發資料夾：`/Users/smallchen307/Programming/qchat`
- 開發工具：orca

