-- QChat (錢聊) 初始資料庫結構
-- 版本：v0.1 對應規格 v0.2
-- 所有金額以最小單位整數儲存（TWD 為分）
-- 日期為 ISO 8601 字串；時間戳為 UTC；業務日期以 Asia/Taipei 為預設

PRAGMA foreign_keys = ON;

-- ============================================================
-- 設定表
-- ============================================================
CREATE TABLE settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

INSERT INTO settings (key, value) VALUES
  ('schema_version', '1'),
  ('timezone', 'Asia/Taipei'),
  ('base_currency', 'TWD');

-- ============================================================
-- 核心帳本
-- ============================================================
CREATE TABLE ledgers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  kind TEXT NOT NULL DEFAULT 'personal' CHECK (kind IN ('personal', 'family', 'travel', 'project', 'business')),
  base_currency TEXT NOT NULL DEFAULT 'TWD',
  timezone TEXT NOT NULL DEFAULT 'Asia/Taipei',
  archived INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

INSERT INTO ledgers (id, name, kind) VALUES (1, '主帳本', 'personal');

-- ============================================================
-- 帳戶（含信用卡、資產、負債）
-- ============================================================
CREATE TABLE accounts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  type TEXT NOT NULL CHECK (type IN ('cash', 'bank', 'credit_card', 'ewallet', 'epass', 'investment', 'loan', 'other')),
  currency TEXT NOT NULL DEFAULT 'TWD',
  opening_balance_minor INTEGER NOT NULL DEFAULT 0,
  credit_limit_minor INTEGER,
  archived INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (ledger_id, name)
);

-- 預設不建立任何帳戶，由使用者對話式新增

-- ============================================================
-- 支付工具
-- ============================================================
CREATE TABLE payment_methods (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  provider TEXT,
  kind TEXT NOT NULL CHECK (kind IN ('app', 'card', 'cash', 'bank_transfer', 'other')),
  pay_enabled INTEGER NOT NULL DEFAULT 1,
  receive_enabled INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (ledger_id, name)
);

-- ============================================================
-- 支付路由（付款/收款）
-- ============================================================
CREATE TABLE payment_routes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  payment_method_id INTEGER NOT NULL REFERENCES payment_methods(id),
  direction TEXT NOT NULL CHECK (direction IN ('pay', 'receive')),
  priority INTEGER NOT NULL DEFAULT 100,
  conditions_json TEXT NOT NULL DEFAULT '{}',
  funding_account_id INTEGER REFERENCES accounts(id),
  active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_payment_routes_lookup ON payment_routes(direction, priority DESC, active);

-- ============================================================
-- 分類（支出/收入、主/子、群組）
-- ============================================================
CREATE TABLE categories (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('expense', 'income')),
  parent_id INTEGER REFERENCES categories(id),
  group_name TEXT,
  is_system INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (ledger_id, name)
);

-- 系統內建分類：支出 17 類
INSERT INTO categories (name, kind, is_system, group_name) VALUES
  ('餐飲', 'expense', 1, '生活'),
  ('飲料', 'expense', 1, '生活'),
  ('便利商店', 'expense', 1, '生活'),
  ('超市', 'expense', 1, '生活'),
  ('交通', 'expense', 1, '生活'),
  ('居住', 'expense', 1, '生活'),
  ('水電瓦斯', 'expense', 1, '生活'),
  ('電信網路', 'expense', 1, '生活'),
  ('購物', 'expense', 1, '生活'),
  ('娛樂', 'expense', 1, '生活'),
  ('醫療', 'expense', 1, '生活'),
  ('保險', 'expense', 1, '生活'),
  ('教育', 'expense', 1, '生活'),
  ('旅遊', 'expense', 1, '生活'),
  ('人情', 'expense', 1, '生活'),
  ('稅費', 'expense', 1, '生活'),
  ('其他', 'expense', 1, '生活');

-- 系統內建分類：收入 8 類
INSERT INTO categories (name, kind, is_system, group_name) VALUES
  ('薪資', 'income', 1, '收入'),
  ('獎金', 'income', 1, '收入'),
  ('投資收益', 'income', 1, '收入'),
  ('退款', 'income', 1, '收入'),
  ('兼職', 'income', 1, '收入'),
  ('小費', 'income', 1, '收入'),
  ('中獎', 'income', 1, '收入'),
  ('其他收入', 'income', 1, '收入');

-- ============================================================
-- 商家主檔與別名
-- ============================================================
CREATE TABLE merchants (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  canonical_name TEXT NOT NULL,
  default_category_id INTEGER REFERENCES categories(id),
  default_account_id INTEGER REFERENCES accounts(id),
  archived INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (ledger_id, canonical_name)
);

CREATE TABLE merchant_aliases (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  merchant_id INTEGER NOT NULL REFERENCES merchants(id),
  alias TEXT NOT NULL,
  normalized_alias TEXT NOT NULL,
  source TEXT NOT NULL DEFAULT 'user' CHECK (source IN ('user', 'system', 'statement')),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_merchant_aliases_lookup ON merchant_aliases(normalized_alias);

-- ============================================================
-- 規則引擎
-- ============================================================
CREATE TABLE rules (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('categorize', 'route', 'rewrite_merchant', 'split_template', 'tag', 'project')),
  priority INTEGER NOT NULL DEFAULT 100,
  enabled INTEGER NOT NULL DEFAULT 1,
  conditions_json TEXT NOT NULL DEFAULT '{}',
  actions_json TEXT NOT NULL DEFAULT '{}',
  source TEXT NOT NULL DEFAULT 'user' CHECK (source IN ('user', 'system', 'learned')),
  last_matched_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_rules_lookup ON rules(priority DESC, enabled);

-- 系統內建規則（台灣常用商家關鍵字，約 150 條）
-- 格式：優先序 10，source='system'
-- 為節省空間，這裡只示範結構，實際資料由腳本批次匯入
-- 範例：
-- INSERT INTO rules (name, kind, priority, enabled, conditions_json, actions_json, source) VALUES
--   ('全聯→超市', 'categorize', 10, 1,
--    '{"merchant_patterns": ["全聯", "pxmart", "全聯福利中心"]}',
--    '{"set_category": "超市"}',
--    'system');

-- ============================================================
-- 交易與分錄
-- ============================================================
CREATE TABLE transactions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  kind TEXT NOT NULL CHECK (kind IN ('expense', 'income', 'transfer', 'refund', 'adjustment')),
  purpose TEXT,
  status TEXT NOT NULL DEFAULT 'posted' CHECK (status IN ('pending', 'posted', 'voided', 'needs_review')),
  occurred_on TEXT NOT NULL CHECK (occurred_on GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
  posted_on TEXT NOT NULL CHECK (posted_on GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
  currency TEXT NOT NULL DEFAULT 'TWD',
  total_minor INTEGER NOT NULL CHECK (total_minor > 0),
  merchant_id INTEGER REFERENCES merchants(id),
  description TEXT,
  note TEXT NOT NULL DEFAULT '',
  installment_plan_id INTEGER,
  proposal_id INTEGER,
  source TEXT NOT NULL DEFAULT 'manual' CHECK (source IN ('manual', 'import', 'recurring', 'rule', 'ai_user_stated', 'adjustment')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  voided_at TEXT
);
CREATE INDEX idx_transactions_date ON transactions(occurred_on);
CREATE INDEX idx_transactions_posted ON transactions(posted_on);
CREATE INDEX idx_transactions_category ON transactions(merchant_id);
CREATE INDEX idx_transactions_status ON transactions(status);
CREATE INDEX idx_transactions_kind ON transactions(kind);

CREATE TABLE transaction_splits (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
  category_id INTEGER REFERENCES categories(id),
  amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
  tax_minor INTEGER NOT NULL DEFAULT 0,
  note TEXT,
  project_id TEXT,
  document_item_id INTEGER
);

CREATE TABLE transaction_tenders (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
  funding_account_id INTEGER REFERENCES accounts(id),
  payment_method_id INTEGER REFERENCES payment_methods(id),
  amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
  currency TEXT NOT NULL DEFAULT 'TWD',
  fx_rate REAL,
  fx_date TEXT,
  points_program_id INTEGER,
  points_qty INTEGER,
  voucher_id TEXT,
  statement_line_id INTEGER
);

CREATE TABLE transaction_links (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  from_transaction_id INTEGER NOT NULL REFERENCES transactions(id),
  to_transaction_id INTEGER NOT NULL REFERENCES transactions(id),
  relation TEXT NOT NULL CHECK (relation IN ('refund_of', 'reimbursement_of', 'auth_of', 'duplicate_of', 'adjustment_of', 'installment_of', 'transfer_pair')),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE tags (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  kind TEXT NOT NULL DEFAULT 'tag' CHECK (kind IN ('tag', 'project')),
  UNIQUE (ledger_id, name, kind)
);

CREATE TABLE transaction_tags (
  transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
  tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
  PRIMARY KEY (transaction_id, tag_id)
);

-- 複式分錄（系統自動產生，供審計與報表）
CREATE TABLE journal_postings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
  account_id INTEGER NOT NULL REFERENCES accounts(id),
  commodity TEXT NOT NULL,
  quantity INTEGER NOT NULL,
  base_value_minor INTEGER NOT NULL,
  direction TEXT NOT NULL CHECK (direction IN ('debit', 'credit')),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_journal_tx ON journal_postings(transaction_id);

-- ============================================================
-- 信用卡與分期
-- ============================================================
CREATE TABLE card_profiles (
  account_id INTEGER PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
  statement_closing_day INTEGER NOT NULL CHECK (statement_closing_day BETWEEN 1 AND 28),
  due_day INTEGER,
  due_offset_days INTEGER,
  cutoff_basis TEXT NOT NULL DEFAULT 'posted_on' CHECK (cutoff_basis IN ('occurred_on', 'posted_on')),
  apr_bps INTEGER,
  annual_fee_minor INTEGER,
  reward_program_id INTEGER,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE card_statements (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  account_id INTEGER NOT NULL REFERENCES accounts(id),
  period_start TEXT NOT NULL,
  period_end TEXT NOT NULL,
  closing_date TEXT NOT NULL,
  due_date TEXT NOT NULL,
  opening_balance_minor INTEGER NOT NULL DEFAULT 0,
  closing_balance_minor INTEGER NOT NULL DEFAULT 0,
  minimum_due_minor INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reconciled', 'paid')),
  reconciled_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (account_id, period_start, period_end)
);
CREATE INDEX idx_card_statements_account ON card_statements(account_id, period_start);

CREATE TABLE statement_lines (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  statement_id INTEGER NOT NULL REFERENCES card_statements(id) ON DELETE CASCADE,
  transaction_id INTEGER REFERENCES transactions(id),
  installment_schedule_id INTEGER,
  kind TEXT NOT NULL CHECK (kind IN ('purchase', 'payment', 'fee', 'interest', 'refund', 'installment', 'adjustment')),
  amount_minor INTEGER NOT NULL,
  descriptor TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE installment_plans (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  purchase_transaction_id INTEGER NOT NULL REFERENCES transactions(id),
  account_id INTEGER NOT NULL REFERENCES accounts(id),
  principal_minor INTEGER NOT NULL CHECK (principal_minor > 0),
  tenor INTEGER NOT NULL CHECK (tenor > 0),
  apr_bps INTEGER NOT NULL DEFAULT 0,
  fee_minor INTEGER NOT NULL DEFAULT 0,
  first_statement_period TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'completed', 'cancelled', 'early_settled')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE installment_schedules (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  plan_id INTEGER NOT NULL REFERENCES installment_plans(id) ON DELETE CASCADE,
  period_no INTEGER NOT NULL CHECK (period_no > 0),
  due_period TEXT NOT NULL,
  principal_minor INTEGER NOT NULL,
  interest_minor INTEGER NOT NULL DEFAULT 0,
  fee_minor INTEGER NOT NULL DEFAULT 0,
  total_minor INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'posted', 'paid', 'cancelled')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_installment_schedules_due ON installment_schedules(due_period, status);

-- 待入帳授權
CREATE TABLE authorizations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  account_id INTEGER NOT NULL REFERENCES accounts(id),
  occurred_on TEXT NOT NULL,
  merchant_id INTEGER REFERENCES merchants(id),
  authorized_minor INTEGER NOT NULL CHECK (authorized_minor > 0),
  posted_transaction_id INTEGER REFERENCES transactions(id),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'posted', 'expired', 'cancelled')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================
-- 點數與回饋
-- ============================================================
CREATE TABLE reward_programs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  unit_name TEXT NOT NULL,
  valuation_minor_per_unit INTEGER,
  expiry_policy TEXT NOT NULL DEFAULT 'fixed_date' CHECK (expiry_policy IN ('fixed_date', 'rolling_months', 'no_expiry')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE reward_rules (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  program_id INTEGER NOT NULL REFERENCES reward_programs(id),
  account_id INTEGER REFERENCES accounts(id),
  category_id INTEGER REFERENCES categories(id),
  merchant_id INTEGER REFERENCES merchants(id),
  date_from TEXT,
  date_to TEXT,
  rate_bps INTEGER NOT NULL,
  cap_minor INTEGER,
  priority INTEGER NOT NULL DEFAULT 100,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE point_lots (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  program_id INTEGER NOT NULL REFERENCES reward_programs(id),
  earned_on TEXT NOT NULL,
  expires_on TEXT,
  qty_earned INTEGER NOT NULL CHECK (qty_earned > 0),
  qty_remaining INTEGER NOT NULL CHECK (qty_remaining >= 0),
  source_transaction_id INTEGER REFERENCES transactions(id),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_point_lots_fefo ON point_lots(program_id, expires_on, earned_on);

CREATE TABLE point_entries (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  program_id INTEGER NOT NULL REFERENCES reward_programs(id),
  lot_id INTEGER REFERENCES point_lots(id),
  transaction_id INTEGER REFERENCES transactions(id),
  kind TEXT NOT NULL CHECK (kind IN ('earned', 'redeemed', 'expired', 'adjusted', 'transferred')),
  qty INTEGER NOT NULL,
  occurred_on TEXT NOT NULL,
  note TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================
-- 文件（發票/收據/對帳單/保固）
-- ============================================================
CREATE TABLE documents (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  kind TEXT NOT NULL CHECK (kind IN ('einvoice', 'receipt', 'card_slip', 'statement', 'warranty', 'contract')),
  seller_name TEXT,
  seller_tax_id TEXT,
  invoice_number TEXT,
  invoice_period TEXT,
  carrier_id TEXT,
  random_code TEXT,
  doc_date TEXT NOT NULL,
  currency TEXT NOT NULL DEFAULT 'TWD',
  total_minor INTEGER NOT NULL DEFAULT 0,
  tax_minor INTEGER NOT NULL DEFAULT 0,
  source TEXT NOT NULL DEFAULT 'manual' CHECK (source IN ('manual', 'chatgpt_upload', 'carrier_import', 'ocr')),
  attachment_key TEXT,
  ocr_text TEXT,
  metadata_json TEXT NOT NULL DEFAULT '{}',
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_documents_date ON documents(doc_date);
CREATE INDEX idx_documents_seller ON documents(seller_name);
CREATE INDEX idx_documents_invoice ON documents(invoice_number);

CREATE TABLE document_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  document_id INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  description TEXT NOT NULL,
  qty INTEGER,
  unit_price_minor INTEGER,
  amount_minor INTEGER NOT NULL,
  tax_minor INTEGER NOT NULL DEFAULT 0,
  category_id INTEGER REFERENCES categories(id)
);

CREATE TABLE document_links (
  document_id INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  transaction_id INTEGER REFERENCES transactions(id),
  split_id INTEGER REFERENCES transaction_splits(id),
  relation TEXT NOT NULL DEFAULT 'evidence' CHECK (relation IN ('evidence', 'generated_from', 'split_source')),
  PRIMARY KEY (document_id, transaction_id, relation)
);

-- ============================================================
-- 預算與沉沒基金
-- ============================================================
CREATE TABLE budgets (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  scope TEXT NOT NULL DEFAULT 'category' CHECK (scope IN ('total', 'category', 'project')),
  category_id INTEGER REFERENCES categories(id),
  project_id TEXT,
  amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
  currency TEXT NOT NULL DEFAULT 'TWD',
  period_type TEXT NOT NULL DEFAULT 'monthly' CHECK (period_type IN ('weekly', 'biweekly', 'monthly', 'quarterly', 'yearly', 'custom')),
  starts_on TEXT NOT NULL,
  ends_on TEXT,
  rollover INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE UNIQUE INDEX idx_budgets_unique ON budgets(ledger_id, scope, COALESCE(category_id, 0), COALESCE(project_id, ''), period_type, starts_on);

CREATE TABLE budget_instances (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  budget_id INTEGER NOT NULL REFERENCES budgets(id) ON DELETE CASCADE,
  period_start TEXT NOT NULL,
  period_end TEXT NOT NULL,
  allocated_minor INTEGER NOT NULL DEFAULT 0,
  carried_in_minor INTEGER NOT NULL DEFAULT 0,
  spent_minor INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE sinking_funds (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  target_minor INTEGER NOT NULL CHECK (target_minor > 0),
  target_date TEXT NOT NULL,
  currency TEXT NOT NULL DEFAULT 'TWD',
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'completed', 'paused', 'cancelled')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================
-- 定期交易與訂閱
-- ============================================================
CREATE TABLE recurring_templates (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  template_json TEXT NOT NULL,
  recurrence_rule TEXT NOT NULL,
  next_run_on TEXT NOT NULL,
  amount_mode TEXT NOT NULL DEFAULT 'fixed' CHECK (amount_mode IN ('fixed', 'variable', 'formula')),
  auto_post INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'paused', 'cancelled')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE recurring_occurrences (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  template_id INTEGER NOT NULL REFERENCES recurring_templates(id) ON DELETE CASCADE,
  due_on TEXT NOT NULL,
  proposal_id INTEGER,
  transaction_id INTEGER REFERENCES transactions(id),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'proposed', 'confirmed', 'skipped', 'failed')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_recurring_next_run ON recurring_templates(next_run_on, status);

-- ============================================================
-- 匯入
-- ============================================================
CREATE TABLE import_batches (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  source_kind TEXT NOT NULL,
  source_name TEXT,
  mapping_json TEXT NOT NULL DEFAULT '{}',
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'previewed', 'confirmed', 'rolled_back', 'failed')),
  counts_json TEXT NOT NULL DEFAULT '{}',
  rolled_back_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE import_rows (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  batch_id INTEGER NOT NULL REFERENCES import_batches(id) ON DELETE CASCADE,
  row_no INTEGER NOT NULL,
  raw_json TEXT NOT NULL,
  normalized_json TEXT,
  fingerprint TEXT,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'ok', 'duplicate', 'error', 'skipped')),
  transaction_id INTEGER REFERENCES transactions(id),
  error TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_import_rows_batch ON import_rows(batch_id, status);

-- ============================================================
-- 對帳
-- ============================================================
CREATE TABLE reconciliations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  account_id INTEGER NOT NULL REFERENCES accounts(id),
  statement_id INTEGER REFERENCES card_statements(id),
  reconciled_on TEXT NOT NULL,
  statement_balance_minor INTEGER NOT NULL,
  cleared_balance_minor INTEGER NOT NULL,
  difference_minor INTEGER NOT NULL DEFAULT 0,
  adjustment_transaction_id INTEGER REFERENCES transactions(id),
  status TEXT NOT NULL DEFAULT 'completed' CHECK (status IN ('completed', 'voided')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================
-- 匯率
-- ============================================================
CREATE TABLE fx_rates (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  base TEXT NOT NULL,
  quote TEXT NOT NULL,
  rate REAL NOT NULL,
  as_of TEXT NOT NULL,
  source TEXT NOT NULL DEFAULT 'manual',
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (base, quote, as_of, source)
);

-- ============================================================
-- 工作流程與稽核
-- ============================================================
CREATE TABLE proposals (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  tool TEXT NOT NULL,
  action TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  preview_json TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'confirmed', 'cancelled', 'expired', 'failed')),
  idempotency_key TEXT NOT NULL UNIQUE,
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  confirmed_at TEXT
);
CREATE INDEX idx_proposals_status ON proposals(status, expires_at);

CREATE TABLE audit_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  proposal_id INTEGER REFERENCES proposals(id),
  actor TEXT NOT NULL,
  action TEXT NOT NULL,
  entity TEXT NOT NULL,
  entity_id INTEGER,
  before_json TEXT,
  after_json TEXT,
  request_id TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_audit_proposal ON audit_events(proposal_id);
CREATE INDEX idx_audit_entity ON audit_events(entity, entity_id);

CREATE TABLE snapshots (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  kind TEXT NOT NULL,
  storage_ref TEXT,
  row_counts_json TEXT NOT NULL DEFAULT '{}',
  checksum TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  note TEXT
);

-- 應收（代墊/借出/貨款/平台待撥）
CREATE TABLE receivables (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  counterparty TEXT NOT NULL,
  principal_minor INTEGER NOT NULL CHECK (principal_minor > 0),
  currency TEXT NOT NULL DEFAULT 'TWD',
  due_on TEXT,
  source_transaction_id INTEGER REFERENCES transactions(id),
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'partial', 'collected', 'written_off', 'cancelled')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_receivables_counterparty ON receivables(counterparty, status);

-- 投資/貸款/資產（P1/P2 擴充預留）
CREATE TABLE holdings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  symbol TEXT NOT NULL,
  name TEXT,
  type TEXT NOT NULL CHECK (type IN ('stock', 'etf', 'fund', 'crypto', 'bond', 'other')),
  currency TEXT NOT NULL DEFAULT 'TWD',
  quantity REAL NOT NULL,
  avg_cost_minor INTEGER,
  current_price_minor INTEGER,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE loans (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('mortgage', 'car', 'personal', 'student', 'other')),
  principal_minor INTEGER NOT NULL,
  currency TEXT NOT NULL DEFAULT 'TWD',
  apr_bps INTEGER,
  tenor_months INTEGER,
  start_date TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'paid_off', 'refinanced', 'defaulted')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE assets (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ledger_id INTEGER NOT NULL DEFAULT 1 REFERENCES ledgers(id),
  name TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('property', 'vehicle', 'insurance', 'cash_equiv', 'other')),
  currency TEXT NOT NULL DEFAULT 'TWD',
  value_minor INTEGER NOT NULL,
  purchase_date TEXT,
  metadata_json TEXT NOT NULL DEFAULT '{}',
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================
-- 觸發器：自動更新 updated_at
-- ============================================================
CREATE TRIGGER trg_accounts_updated
AFTER UPDATE ON accounts
BEGIN
  UPDATE accounts SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_payment_methods_updated
AFTER UPDATE ON payment_methods
BEGIN
  UPDATE payment_methods SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_payment_routes_updated
AFTER UPDATE ON payment_routes
BEGIN
  UPDATE payment_routes SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_categories_updated
AFTER UPDATE ON categories
BEGIN
  UPDATE categories SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_merchants_updated
AFTER UPDATE ON merchants
BEGIN
  UPDATE merchants SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_rules_updated
AFTER UPDATE ON rules
BEGIN
  UPDATE rules SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_transactions_updated
AFTER UPDATE ON transactions
BEGIN
  UPDATE transactions SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_proposals_updated
AFTER UPDATE ON proposals
BEGIN
  UPDATE proposals SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_card_profiles_updated
AFTER UPDATE ON card_profiles
BEGIN
  UPDATE card_profiles SET updated_at = datetime('now') WHERE account_id = NEW.account_id;
END;

CREATE TRIGGER trg_reward_programs_updated
AFTER UPDATE ON reward_programs
BEGIN
  UPDATE reward_programs SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_documents_updated
AFTER UPDATE ON documents
BEGIN
  UPDATE documents SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_budgets_updated
AFTER UPDATE ON budgets
BEGIN
  UPDATE budgets SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_recurring_templates_updated
AFTER UPDATE ON recurring_templates
BEGIN
  UPDATE recurring_templates SET updated_at = datetime('now') WHERE id = NEW.id;
END;

CREATE TRIGGER trg_receivables_updated
AFTER UPDATE ON receivables
BEGIN
  UPDATE receivables SET updated_at = datetime('now') WHERE id = NEW.id;
END;
