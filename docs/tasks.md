# QChat 實作任務清單與驗收條件

版本：v0.1（2026-12-17）  
對應規格：QChat 規格書 v0.2  
開發資料夾：`/Users/smallchen307/Programming/qchat`（規劃中）  
開發工具：orca

---

## Milestone 0：基礎與骨架

### M0-1 專案初始化
- [ ] 建立資料夾結構：`src/`、`migrations/`、`scripts/`、`tests/`
- [ ] `package.json`：name=qchat、type=module、scripts（dev、deploy、db:migrate:local/remote、typecheck、test、smoke）
- [ ] 安裝依賴：`@modelcontextprotocol/server`、`zod`、`@cloudflare/workers-types`、`wrangler`、`typescript`
- [ ] `tsconfig.json`：ES2022、Bundler、strict、verbatimModuleSyntax
- [ ] `wrangler.jsonc`：name=qchat、main=src/index.ts、compatibility_date、nodejs_compat、d1_databases binding=DB
- [ ] `.dev.vars`：MCP_API_KEY（本地測試用高熵 token）
- [ ] `.gitignore`：node_modules、.wrangler、.dev.vars、.env、*.log

**驗收**：`npm run typecheck` 通過；`wrangler dev --local` 能啟動無錯誤。

---

### M0-2 D1 資料庫 Schema（核心表）
建立 `migrations/0001_init.sql`，包含：

| 表 | 必備欄位 | 索引/約束 |
|---|---|---|
| `ledgers` | id, name, kind, base_currency, timezone, archived | base_currency DEFAULT 'TWD'、timezone DEFAULT 'Asia/Taipei' |
| `accounts` | id, ledger_id, name, type, currency, opening_balance_minor, credit_limit_minor, archived | type CHECK、currency DEFAULT 'TWD'、UNIQUE(ledger_id, name) |
| `payment_methods` | id, ledger_id, name, provider, kind, pay_enabled, receive_enabled, archived | kind CHECK、UNIQUE(ledger_id, name) |
| `payment_routes` | id, payment_method_id, direction, priority, conditions_json, funding_account_id, active | direction CHECK、priority 降冪索引 |
| `categories` | id, ledger_id, name, kind, parent_id, group_name, is_system, archived | kind CHECK、UNIQUE(ledger_id, name) |
| `merchants` | id, ledger_id, canonical_name, default_category_id, default_account_id, archived | UNIQUE(ledger_id, canonical_name) |
| `merchant_aliases` | id, merchant_id, alias, normalized_alias, source | INDEX(normalized_alias) |
| `rules` | id, ledger_id, name, kind, priority, enabled, conditions_json, actions_json, source, last_matched_at | priority 降冪索引 |
| `transactions` | id, ledger_id, kind, purpose, status, occurred_on, posted_on, currency, total_minor, merchant_id, description, note, installment_plan_id, proposal_id, source, created_at, updated_at, voided_at | kind CHECK、status CHECK、INDEX(occurred_on)、INDEX(category_id)、INDEX(status) |
| `transaction_splits` | id, transaction_id, category_id, amount_minor, tax_minor, note, project_id, document_item_id | FK、amount_minor > 0 |
| `transaction_tenders` | id, transaction_id, funding_account_id, payment_method_id, amount_minor, currency, fx_rate, fx_date, points_program_id, points_qty, voucher_id, statement_line_id | amount_minor > 0 |
| `proposals` | id, ledger_id, tool, action, payload_json, preview_json, status, idempotency_key UNIQUE, expires_at, created_at, confirmed_at | status CHECK、UNIQUE(idempotency_key) |
| `audit_events` | id, ledger_id, proposal_id, actor, action, entity, entity_id, before_json, after_json, request_id, created_at | INDEX(proposal_id) |
| `snapshots` | id, ledger_id, kind, storage_ref, row_counts_json, checksum, created_at, note |  |
| `settings` | key, value | PK(key) |

種子資料：系統分類（支出 17 類、收入 8 類）、系統規則（台灣常用商家關鍵字，約 150 條）。

**驗收**：`npm run db:migrate:local` 成功；本機 D1 能查到所有表與種子資料。

---

### M0-3 MCP 無狀態 Worker 端點
- [ ] `src/index.ts`：`createMcpHandler` factory → 每請求新建 `McpServer` + `WebStandardStreamableHTTPServerTransport(sessionIdGenerator: undefined)`
- [ ] 掛載 `/mcp` 路由、支援 GET/POST/DELETE
- [ ] 密鑰驗證中間件：檢查 `Authorization: Bearer <token>` 或 `?key=<token>`，比對 `env.MCP_API_KEY`；失敗回 401
- [ ] 速率限制：簡單 in-memory（或 KV）滑動窗口，預設 60 req/min/IP
- [ ] 健康檢查：`GET /health` 回 `{status:"ok", version, timestamp}`
- [ ] CORS：允許 ChatGPT 連接器來源

**驗收**：
- `curl -H "Authorization: Bearer <key>" https://localhost:8787/health` → 200
- `curl -H "Authorization: Bearer <key>" -X POST -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' https://localhost:8787/mcp` → 回傳工具清單（初期僅 `get_context`、`export_data`）

---

### M0-4 `get_context` 與 `export_data` 工具
- [ ] `get_context`：回傳今日日期（Asia/Taipei）、時區、帳本資訊、帳戶清單、支付工具與路由、分類清單、熱門商家、規則摘要、預算、待確認提案、近期到期
- [ ] `export_data`：支援 format=csv/json/beancount、scope=transactions/documents/full；回傳檔案內容或簽名網址

**驗收**：在 ChatGPT 連接器測試中，呼叫 `get_context` 能正確回傳上下文；`export_data` 能產生 CSV。

---

### M0-5 Proposal 基本流程
- [ ] `propose_transactions`（骨架）：驗證必要欄位、寫入 `proposals(status='pending')`、回傳 proposal_id、preview_json、expires_at（預設 10 分鐘）
- [ ] `confirm_proposal`：驗證 pending、未過期、idempotency_key；執行寫入（此階段先只寫入 transactions 等核心表、產生 journal_postings）、回傳交易 ID、undo 參照
- [ ] `cancel_proposal`：標記 cancelled
- [ ] `undo`：讀取 audit_events、產生反向分錄、需再次確認

**驗收**：
1. 呼叫 `propose_transactions` → 回傳 proposal、DB 有 pending 記錄
2. 呼叫 `confirm_proposal` → 交易寫入、proposal 變 confirmed、audit_events 有紀錄
3. 重複 confirm 同一 proposal → 回傳相同結果（冪等）
4. 過期 proposal confirm → 400 錯誤

---

### M0-6 部署與連接器驗證
- [ ] `wrangler deploy` 到 production
- [ ] 在 Cloudflare Dashboard 綁定自訂子網域 `mcp.<你的網域>`
- [ ] 設定 Production `MCP_API_KEY`（高熵 token）
- [ ] ChatGPT Plus/Pro：開發者模式 → 自訂連接器 → 新增遠端 MCP → 驗證工具清單
- [ ] 跑煙霧測試：`npm run smoke`（腳本呼叫健康檢查、tools/list、get_context、propose→confirm 流程）

**驗收**：ChatGPT 能正常呼叫所有已實作工具、無認證錯誤、延遲 < 2 秒。

---

## Milestone 1：正確的日常記帳核心（P0）

### M1-1 帳戶 CRUD 與支付工具、路由
- [ ] `propose_config_changes` actions：`create_account`、`update_account`、`archive_account`、`create_payment_method`、`update_payment_method`、`create_payment_route`、`update_payment_route`
- [ ] 驗證：帳戶名稱唯一、類型合法、幣別合法、信用卡有額度
- [ ] 支付工具 `pay_enabled`/`receive_enabled` 分開控制
- [ ] 路由條件 JSON Schema：direction、merchant_pattern、category_id、amount_min/max、date_range、weekday
- [ ] 無預設帳戶：`accounts` 表無 `is_default` 欄位；查詢時不回傳預設

**驗收**：對話中說「新增帳戶 台新信用卡 類型 credit_card 結帳日 5 號 繳款日 22 號」→ proposal 正確、確認後可查詢。

---

### M1-2 分類、商家、規則引擎
- [ ] `propose_config_changes` actions：`create_category`、`update_category`、`merge_categories`、`create_merchant`、`create_merchant_alias`、`create_rule`、`update_rule`、`disable_rule`、`dry_run_rules`、`reapply_rules`
- [ ] 規則條件 JSON Schema：完整支援 substring、regex、amount_range、date_range、account_ids、payment_method_ids、category_ids、direction、weekday
- [ ] 規則動作 JSON Schema：`set_category`、`set_account`、`set_payment_route`、`rewrite_merchant`、`add_tags`、`set_project`、`set_split_template`
- [ ] 優先序：priority 越大越優先；使用者規則 priority > 系統規則
- [ ] 系統內建規則：匯入 150+ 台灣常用商家關鍵字（見規格 3.4）
- [ ] 分類瀑布：user_stated → user_rule → system_rule → needs_input
- [ ] AI 建議只能放 `classification.suggestion`，source=ai_suggested，不可自動採用

**驗收**：
- 新增規則「全聯 → 超市」→ 記帳「全聯 356」自動分類超市
- 記帳「IKEA 1280」無規則 → proposal 顯示 needs_input、AI 建議購物
- 使用者回「算購物 以後 IKEA 都購物」→ 自動建立學習規則並寫入
- `dry_run_rules` 能正確預覽命中筆數

---

### M1-3 交易核心：收入、支出、轉帳、退款、拆分、混合付款
- [ ] `propose_transactions` 完整實作：
  - `kind`: expense/income/transfer/refund/adjustment
  - `purpose`: 一般、儲值、繳卡費、帳戶互轉
  - `splits[]`：category_id、amount_minor、tax_minor、note、project_id
  - `tenders[]`：funding_account_id、payment_method_id、amount_minor、currency、fx_rate、points_qty、voucher_id
  - 支付路由解析：指定 payment_method → 套路由 → 仍不唯一回 needs_input
  - 分期資訊：installment_plan 參數
  - 外幣：原幣金額、fx_rate、fx_date
  - 標籤、專案、商家、備註
- [ ] 驗證不變量：`sum(splits.amount_minor) = total_minor`、`sum(tenders.value_minor) = total_minor`、journal_postings 借貸平衡
- [ ] `propose_transaction_changes`：update、delete/soft_delete、restore、split、merge_duplicates、batch_update_category、categorize_pending、link_refund、reconcile、unreconcile

**驗收**：
- 「早餐 80、午餐 120 街口、全聯 356 刷台新卡」一次 propose、confirm → 3 筆交易、分類正確、付款組成正確
- 「全聯 500 用街口幣 100+街口帳戶 400」→ tender 兩筆、點數 FEFO 扣除
- 「從銀行轉 1000 到街口帳戶」→ kind=transfer purpose=top_up、不列支出
- 退款「上週全聯 356 退貨」→ 連結原交易、tender 沿原路徑沖回

---

### M1-4 收款、收入與應收（P0 完整）
- [ ] 收入分類種子資料：薪資、獎金、小費、兼職、投資收益、退款、中獎、紅包、補助、二手出售、其他
- [ ] `propose_transactions` 支援 income kind：
  - gross/fee/tax_withheld/net 拆分
  - 付款人、平台、發票號碼欄位
  - 收款路由：payment_method(receive_enabled) → funding_account
  - 電子支付收款：街口收款入街口帳戶；提領到銀行 = transfer
  - 小費收入：可填雇主/班別
  - 中獎收入：可連結發票文件、記扣繳稅額
  - 退款收入：無原交易時才記「退款」分類
- [ ] 應收：`propose_transactions` 可同時建立 receivable（counterparty、principal_minor、due_on、source_transaction_id）
- [ ] 收款沖銷：`propose_transaction_changes` action=collect_receivable → 沖銷應收、不列收入、手續費另列支出
- [ ] 收入規則：共用規則引擎 direction=income
- [ ] `get_report` action=income_report：毛額/淨額、分類、來源、管道、期間比較、儲蓄率

**驗收**：
- 「薪資 60000 入銀行帳戶」→ income、gross=net=60000、收款路由銀行帳戶
- 「街口收款 500 手續費 10」→ gross=500、fee=10、net=490、收入 500、支出 10、入街口帳戶
- 「小費 200 雇主 星巴克」→ income 小費分類、雇主星巴克
- 「代墊高鐵 1200 給同事」→ expense 交通 + receivable 1200 同事
- 「同事還 1200」→ collect_receivable、沖銷、不列收入

---

### M1-5 基本查詢與報表
- [ ] `query_ledger` actions：`search_transactions`、`get_transaction`、`list_pending`、`list_upcoming`、`list_rules`、`duplicate_candidates`、`data_health`、`get_statement`、`get_installments`、`get_points`
- [ ] `get_report` actions：`spending_summary`、`income_vs_expense`、`category_trends`、`merchant_ranking`、`budget_status`、`card_summary`、`income_report`
- [ ] 所有報表由 SQL 計算、回傳需含：統計區間、條件、納入筆數、排除條件

**驗收**：對話問「這個月跟上月比哪類增加最多」→ 正確回傳分類增減、筆數、若有未分類標明排除。

---

### M1-6 匯入（通用結構化列）
- [ ] `propose_import`：接受結構化列（ChatGPT 從 CSV/對帳單擷取）、欄位映射、預覽（總筆數、重複、錯誤、將套用規則、分類結果）、確認寫入、產生 import_batch、支援 rollback
- [ ] 指紋去重：日期、金額、帳戶、商家、授權碼、來源批次

**驗收**：貼上 CSV 文字 → propose_import 預覽正確 → confirm → 匯入批次可 rollback。

---

### M1-7 基本預算、定期交易、對帳（第一版）
- [ ] `propose_config_changes`：`create_budget`、`update_budget`、`create_recurring_template`、`update_recurring_template`
- [ ] 定期交易到期產生 proposal、預設需確認
- [ ] 對帳：輸入期末餘額 → 比對 → 差額調整 → 完成對帳記錄

**驗收**：設定月預算「餐飲 10000」→ 超支時報表顯示紅字；定期「房租 15000 每月 1 號」→ 到期產生 proposal。

---

### M1-8 黃金測試集、不變量測試、煙霧測試
- [ ] `tests/golden.test.ts`：≥100 筆台灣常見語句（早餐 80、全聯 356、小七 35、Uber Eats 220、台電 1200、薪資 60000...），驗證：
  - 已知規則命中且分類正確
  - 未知商家 = needs_input
  - AI 建議不寫成 rule
- [ ] `tests/invariants.test.ts`：每筆交易 splits 合計、tenders 合計、journal_postings 平衡、預算總額
- [ ] `scripts/smoke-test.mjs`：端到端跑完 M0+M1 關鍵路徑

**驗收**：`npm run test` 全綠；`npm run smoke` 通過。

---

## 實作順序建議

1. M0-1 → M0-2 → M0-3 → M0-4 → M0-5 → M0-6（部署並能在 ChatGPT 連上）
2. M1-1 → M1-2 → M1-3 → M1-4 → M1-5 → M1-6 → M1-7 → M1-8

每完成一個子任務跑一次 `typecheck` 與相關測試，確保不累積錯誤。

---

## 環境變數與密鑰管理

| 環境 | MCP_API_KEY | D1 Database ID | 其他 |
|---|---|---|---|
| local | .dev.vars | 本機 .wrangler/state/d1 |  |
| production | Cloudflare Dashboard Secrets | 遠端 D1 | R2 bucket（P1）、KV（速率限制 P1） |

---

## 完成定義

- [ ] 所有 `☐` 變 `☑`
- [ ] `npm run typecheck`、`npm run test`、`npm run smoke` 全綠
- [ ] ChatGPT 連接器能正常完成：記帳多筆（含收入/支出/轉帳/退款/混合付款）、查詢報表、設定帳戶/規則、匯入/對帳、撤銷操作
- [ ] 程式碼無 `any`、無 `@ts-ignore`、關鍵邏輯有測試覆蓋

---

## 給 orca 的啟動指令參考

```bash
cd /Users/smallchen307/Programming/qchat
# 首次
npm install
cp .dev.vars.example .dev.vars  # 填入本地 MCP_API_KEY
npm run db:migrate:local
npm run dev  # 背景跑 wrangler dev --local

# 開發時
npm run typecheck
npm run test
npm run smoke

# 部署
wrangler deploy
# 然後在 Cloudflare Dashboard 綁定自訂網域、設定 Secrets
```
