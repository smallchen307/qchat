# QChat — 個人財務 OS 規格書

版本：v0.2（2026-12-17，已納入使用者回覆）  
入口：ChatGPT 自訂連接器（遠端 MCP）  
部署：Cloudflare Workers + D1 + 自訂網域  
狀態：功能與主要決策已定案，尚未開始實作

---

## 1. 願景與設計原則

### 1.1 願景

打造一套沒有自建 App／網頁介面的個人財務系統：**唯一入口是 ChatGPT 對話，所有能力透過 MCP 工具提供**。不只是記帳，而是涵蓋支付鏈、信用卡帳務、分期、點數、發票收據、預算、對帳、共享與資產的「個人財務 OS」。

### 1.2 核心原則

1. **AI 只調度，數字與規則由伺服器掌握**：所有金額、分類、日期、帳單週期、分期排程、預算與報表都由伺服器計算與驗證，不讓 LLM 自行心算或推測。
2. **先確認再存**：任何新增、修改、刪除、匯入、設定變更都先產生 proposal（預覽），使用者明確確認後才 commit。
3. **不確定不猜**：分類、支付路由、入帳日等無法由規則或使用者訊息確定時，標記 `needs_input`，由對話詢問；不靜默填入。
4. **語意操作，複式帳本核心**：使用者只講「全聯 356 刷台新卡」，系統自動產生正確的複式分錄；儲值、繳卡費、轉帳不會被誤認為消費。
5. **資料主權與可回溯**：完整匯出、定期快照、審計紀錄、可撤銷操作；不儲存網銀帳密。
6. **單一入口、低維護成本**：不維運手機 App；以 Workers + D1 免費額度為主，個人使用月成本接近 0。
7. **台灣本地化**：繁體中文、TWD 預設、Asia/Taipei、電子發票／載具、信用卡結帳日、街口支付等電子支付、ATM／超商繳費情境。

### 1.3 非目標（現階段）

- 自建 iOS／Android App、獨立網頁 UI
- 直接連線銀行帳戶（不儲存網銀帳密；改由對帳單匯入或未來串接合法 Open Banking）
- 多使用者即時協作 UI（共享帳本列為 P1，以對話與權限模型為主）
- 專業會計／營業稅申報（僅提供可匯出的報帳與稅務整理）

---

## 2. 名詞與帳務模型

### 2.1 三層支付鏈

每筆消費拆為三層，對應不同資料：

| 層 | 內容 | 範例 |
|---|---|---|
| 消費事件（transaction） | 買了什麼、商家、日期、金額、分類、標籤 | 全聯、356 元、12/17、超市 |
| 支付工具（payment method） | 結帳時使用的工具 | 街口支付、LINE Pay、Apple Pay、實體信用卡、現金、銀行轉帳 |
| 資金來源／付款組成（tenders） | 實際減少哪個帳戶或負債，可多筆 | 街口帳戶 200、街口幣 100、台新信用卡 56 |

**路由規則（payment route）**：依支付工具、商家、分類、金額、日期等條件，決定預設資金來源；每筆交易可覆寫。無法確定時回傳 `needs_input`。

### 2.2 關鍵規則

- **儲值不是消費**：銀行 → 街口帳戶、銀行 → 悠遊卡、自動加值，都是內部轉帳（`transfer`），不列入支出。
- **繳卡費不是消費**：銀行 → 信用卡是轉帳／負債清償，不列入支出。
- **錢包綁信用卡**：街口支付選「綁定信用卡」時，資金來源直接是信用卡，不經過錢包餘額。
- **付款方式不預設**：系統不假設現金、信用卡或 Apple Pay；使用者未指定且無唯一路由命中時，一律回 `needs_input` 詢問，不自動代入任何帳戶。
- **收款不等於收入**：只有從外部收到的款項（薪資、小費、中獎、貨款等）才計收入；自己的電子支付帳戶提領、帳戶互轉是轉帳；應收沖銷是收回資產，不重複計收入。
- **混合付款**：一筆消費可以有多個 tender（信用卡＋點數＋禮券＋現金）；各 tender 價值合計必須等於交易總額。
- **退款沿原路徑**：退款／退貨預設沖回原交易與原付款組成，不重複計為收入；可設定改記為新收入。
- **分期只認列一次消費**：分期購買在消費日全額認列支出；後續每期只是負債／現金流排程，不重複計入消費。利息、手續費於實際發生期認列。
- **點數另外記**：點數是獎勵子帳本，不是貨幣；賺點不影響支出；折抵時支出金額不變，只是付款組成多一筆點數。
- **雙金額**：外幣交易同時保存原幣金額與本位幣價值（匯率、換算日、手續費）。
- **雙日期**：每筆交易區分消費日（occurred_on）與入帳日（posted_on）；信用卡帳單期依卡別設定判定。
- **金額精確**：資料庫以整數最小單位儲存（TWD 為分；點數依 program 的小數位設定），禁止浮點數運算。

### 2.3 兩個主要視角

| 視角 | 依據 | 回答的問題 |
|---|---|---|
| 消費／損益 | 消費日、分類、split | 這個月花了多少？哪個分類增加？預算剩多少？ |
| 現金流／帳單 | 入帳日、帳單週期、分期排程、繳款日 | 這期卡費多少？下週要付什麼？月底前現金夠不夠？ |

同一筆資料要能同時支持兩種視角，且不重複認列。

---

## 3. 功能需求

優先級：

- **P0**：第一版上線必要，缺了就不算完整
- **P1**：第二階段，強烈建議
- **P2**：擴充功能，可晚點做

### 3.1 帳戶與支付路由

- **P0**
  - 帳戶類型：現金、銀行、儲值錢包（電子支付錢包、電子票證）、信用卡、其他；預留投資、貸款。
  - 帳戶屬性：名稱、類型、幣別、期初餘額、封存；信用卡另有信用額度與卡片設定。**不預設任何帳戶或付款方式**。
  - 支付工具管理：街口支付、LINE Pay、Apple Pay、實體卡、現金、銀行轉帳等。
  - 支付工具可分別標記是否支援付款（pay）／收款（receive）。
  - 路由規則：以優先序比對條件（支付工具、方向、商家、分類、金額區間、日期區間）決定資金來源（付款）或入帳帳戶（收款）。
  - 每筆交易可指定支付工具與資金來源；未指定時套路由；仍不唯一或無路由就回 `needs_input`，**不回退現金**。
  - 內部轉帳：錢包儲值、自動加值、繳卡費、帳戶互轉。
  - 混合付款（多 tender）與付款組成明細。
  - 退款／部分退款連結原交易並沖回原付款組成。
  - 對話式設定：使用者可一次告訴 AI 多張卡片、帳戶、支付工具與綁定關係，由 `propose_config_changes` 批次新增／更新並確認；沒提到的欄位（如繳款日）留空並詢問，不猜。
- **P1**
  - 支付工具條件式路由：依金額上限、活動期間、商家切換資金來源。
  - 錢包自動加值規則與提醒。
  - 街口支付等掃碼交易的「支付工具名稱 vs 帳單摘要商家」對應。

### 3.2 信用卡、帳單、分期

- **P0**
  - 卡片設定：結帳日、繳款截止日（可直接指定日期或規則，如結帳後 N 天）、帳單認列依據（消費日或入帳日）、信用額度、年利率、年費、回饋方案、帳單摘要別名。
  - 交易欄位：消費日、入帳日、商家、帳單摘要（descriptor）、授權碼可選。
  - 帳單週期：依卡片設定自動歸屬每筆交易到帳單期，產生帳單日、繳款截止日、本期新增、前期餘額、分期應繳、費用／利息、退款、繳款、本期應繳。
  - 授權／待入帳（pending authorization）：先記錄，待請款後配對並更新金額；支援押金、預授權差額、部分請款。
  - 分期計畫：期數、本金、0 利率或年利率、每期本金／利息、首期入帳期、剩餘期數、結束日期。
  - 提前清償、退款取消分期：重算剩餘排程。
  - 消費日一次認列支出；每期只影響負債／帳單／現金流。
  - 月末、閏年、跨年、結帳日遇上例假日等邊界測試。
- **P1**
  - 結帳日遇例假日順延規則（可設定）。
  - 循環利息估算、預借現金、手續費分攤。
  - 多張卡同帳單日、附卡管理。

### 3.3 點數與回饋

- **P0**
  - 回饋方案管理：方案名稱、單位（街口幣、信用卡紅利、LINE Points、OPEN POINT 等）、估值、到期規則。
  - 點數批次（lot）：取得日、到期日、剩餘數量；兌換預設先用最早到期（FEFO）。
  - 點數紀錄：賺點、兌換、過期、手動調整，可連結交易與卡片。
  - 點數折抵付款：列為付款組成，不改變消費金額。
  - 現金回饋入帳／刷卡金折抵：獨立記錄，可設定為收入或折抵原分類。
  - 回饋規則可設定（卡別、分類、商家、期間、上限、回饋率）；系統可估算，但需確認才入帳。
- **P1**
  - 自動回饋估算與對帳（刷卡後先估、帳單入帳後校正）。
  - 點數到期提醒。
- **P2**
  - 卡片回饋最佳化：依消費分類／商家／活動期間建議用哪張卡，考量上限、年費門檻與活動日曆。

### 3.4 分類、商家、規則引擎

- **P0**
  - 分類：支出／收入、主分類與子分類、分類群組、系統／自訂、封存、合併分類。
  - 商家主檔：正規名稱、別名、預設分類、預設帳戶／支付方式、帳單摘要。
  - 規則引擎：
    - 條件：商家／備註關鍵字（substring）、正則、金額區間、日期區間、帳戶、支付工具、分類、方向（收入／支出）、星期。
    - 動作：指定分類、指定帳戶／支付路由、改寫商家名稱、加標籤／專案、指定拆分範本。
    - 優先序、啟用／停用、來源（使用者／系統／學習）、命中紀錄。
    - 乾跑（dry-run）預覽命中筆數與結果。
    - 重新套用到指定範圍歷史交易（需先確認）。
    - 衝突偵測與規則優先序說明。
  - 分類瀑布：
    1. 使用者在此次訊息明確說出的分類 → 可作為 `ai_user_stated`，仍需確認
    2. 使用者規則
    3. 系統內建關鍵字詞庫（台灣常用商家／品項）
    4. 無命中 → `needs_input`；AI 可提供「建議分類」但必須清楚標示為建議，且只能在使用者確認後才成為正式分類
  - 使用者修正分類時可選擇「記住此商家」產生學習規則；可針對過去交易一併套用。
- **P1**
  - 規則範本／公式（例：依金額比例拆分、依月份指定分類）。
  - 規則批次管理、匯入／匯出規則。
  - 合併／拆分商家；帳單摘要自動對應商家。
- **P2**
  - 正則規則效能最佳化與測試介面。
  - 條件式自動拆分（例：超商含飲料自動拆分類）。

### 3.5 交易、拆分、標籤、標註

- **P0**
  - 交易類型：支出、收入、轉帳、退款、調整；特殊用途（儲值、繳卡費）以轉帳＋purpose 表示。
  - 狀態：待授權／已入帳／已作廢；分類狀態：正常／待確認（needs review／needs input）。
  - 一筆交易拆多個 split：分類、金額、稅額、備註、標籤、專案；split 金額合計必須等於交易總額。
  - 多個 tender：帳戶、金額、原幣、匯率、點數、禮券；tender 價值合計必須等於交易總額。
  - 標籤、專案、備註、商家、附件參照。
  - 交易關聯：退款對原交易、代墊對請款、重複交易、分期對原購買、授權對請款。
  - 軟刪除、垃圾桶、還原。
  - 批次修改（分類、標籤、帳戶、日期等）透過 proposal。
- **P1**
  - 交易範本、複製交易、最近常用、金額計算機（120+35、AA 分帳、稅金／小費）。
  - 常用搜尋／儲存查詢。

### 3.6 待入帳、對帳、資料健康

- **P0**
  - 對帳：輸入帳戶或信用卡帳單期末餘額，系統比對已入帳／已清算交易，顯示差額；可建立調整交易、完成對帳、保留對帳紀錄、撤銷對帳。
  - 已對帳交易修改時警示，避免破壞歷史。
  - 待授權與已請款交易自動／半自動配對。
  - 資料健康檢查：重複交易、未對帳、異常餘額、缺匯率、孤立轉帳、未分類、未連結的退款、分期不一致、點數負值等。
  - 重複偵測指紋：日期、金額、帳戶／卡、商家、授權碼、來源批次（可設定規則）。
- **P1**
  - 批次合併重複交易、批次取消。

### 3.7 收據與發票

- **P0**
  - 文件類型：電子發票、紙本收據、刷卡簽單、對帳單、保固卡、合約／保單。
  - 欄位：發票號碼、載具、隨機碼、賣方名稱、統一編號、日期、幣別、金額、稅額、明細品項、付款方式、來源、OCR 文字、備註、標籤。
  - 文件與交易／split 多對多連結；可由收據品項產生 split。
  - 以 ChatGPT 上傳照片／PDF，由 ChatGPT 擷取後呼叫 MCP 建立文件與交易（仍需確認）。
  - 搜尋：商家、品項、關鍵字、日期、金額、發票號碼、載具、標籤。
  - 手動輸入與 CSV 匯入。
  - 附件（原始照片／PDF）為選填：建立文件時可先不附，日後用 `propose_document` 補上；有附件時存 R2。
- **P1**
  - 電子發票載具明細 CSV 匯入、對獎、中獎入帳。
  - 保固到期、退換貨期限提醒。
  - 附件版本管理與簽名網址（Cloudflare R2）。
  - 匯入去重（已刪除發票不再重複匯入）。
- **P2**
  - 對帳單 PDF 明細擷取、email 轉寄收據信箱、供應商發票／報帳統編管理。

### 3.8 匯入

> 已確認：不遷移 AndroMoney 舊資料（已棄用多年），不列為 MVP 前置條件。

- **P0**
  - `propose_import` 接受已結構化列（ChatGPT 從對帳單／CSV 擷取成結構化資料後傳入）。流程：預覽（總筆數、重複、錯誤、將套用規則、分類結果）→ 確認 → 寫入 → 產生 import batch。
  - 匯入批次可整批撤銷（rollback）與軟刪除。
  - 匯入時套用規則引擎，但需先預覽分類結果。
- **P1**
  - 通用 CSV／JSON 匯入：欄位映射、日期格式、金額格式、正負號規則、幣別。
  - PDF 對帳單、OFX／QFX、Excel；匯入時自動偵測重複與衝突，逐列接受／拒絕。

### 3.9 定期交易與訂閱

- **P0**
  - 定期交易範本：固定金額與可變金額、週期（每日、每週、雙週、每月、每季、每年、指定星期、每月第 N 日、最後一日）。
  - 週期到期時產生 proposal；預設不自動入帳，需確認。使用者可選擇對特定範本開「常設授權自動入帳」。
  - 下次扣款日、剩餘期數、結束日。
- **P1**
  - 訂閱稽核：偵測疑似訂閱、試用到期、續約、漲價、長期未使用提醒。
  - 帳單提醒、預算提醒（在對話中呈現）。

### 3.10 預算與規劃

- **P0**
  - 月預算：總預算、分類預算、專案預算、幣別。
  - 預算 vs 實際、剩餘、超支、每日可花額度（簡單版）。
  - 預算異動透過 proposal。
- **P1**
  - 多週期預算：週、雙週、月、季、年、自訂期間。
  - 滾存（surplus／deficit rollover）、複製上月、預算模板。
  - 固定／彈性／娛樂支出分類。
  - 沉沒基金（sinking funds）：目標金額、目標日、每月應存、自動提撥紀錄。
  - 零基預算／信封制／50-30-20 等框架（可選）。
  - 不規則收入、預期收入。
  - Safe-to-spend 計算。
- **P2**
  - 30／60／90 天現金流預測。
  - 蒙地卡羅財務預測。

### 3.11 共享、家庭、代墊、借還款

> 應收、代墊、借出等單人可用的收款流程屬 P0（見 3.17）；共享帳本與朋友拆帳介面為 P1。

- **P1**
  - 多帳本：個人、家庭、旅遊、專案、公司／工作室；各有成員與角色。
  - 共享帳本：共同帳戶、共享預算、私人交易（對其他成員隱藏）。
  - 拆帳：朋友聚餐分帳、誰付誰、結算紀錄。
  - 代墊／請款：支出建立應收，請款入帳時沖銷；報表以「淨支出」呈現，不把請款當收入。
  - 借還款：借出、借入、利息、還款、逾期。
- **P2**
  - 小孩零用金／家庭成員預算與核准流程。
  - 共享連結（唯讀給伴侶／會計師）。

### 3.12 多幣別與旅遊

- **P1**
  - 多幣別帳戶與交易；原幣金額、匯率、換算後本位幣金額、換算日與來源。
  - 海外刷卡：消費日原幣、入帳日台幣、海外手續費、匯率差。
  - 旅遊模式：旅程分組、旅程預算、跨時區日期、整趟花費報表。
  - 兌換損益、外幣現金。
- **P2**
  - 多幣別資產負債表、匯率歷史區間比較。

### 3.13 資產、負債、投資、淨資產

- **P1**
  - 手動資產與負債：存款、現金、房、車、保單、貸款、房貸、車貸。
  - 資產負債快照與淨資產趨勢。
  - 貸款：本金、利率、期數、每期攤還、剩餘本金、提前還款試算。
- **P2**
  - 投資持倉：股票、ETF、基金、加密；成本、市值、損益、配息、資產配置。
  - 保單與年度費用管理。

### 3.14 稅務與報帳

- **P2**
  - 列舉扣除額標記（捐贈、保險費、醫療費等）、年度報稅整理與匯出。
  - 報帳欄位：買受人統編、客戶、專案、可扣抵營業稅、員工代墊、 mileage。
  - 公司／工作室帳本與發票開立追蹤。

### 3.15 查詢、報表、洞察

- **P0**
  - 交易搜尋：日期區間、類型、分類、商家、帳戶、支付工具、金額區間、關鍵字、標籤、狀態、幣別。
  - 報表：期間收支、分類佔比、分類趨勢、商家排行、預算狀態、帳單與分期摘要、點數摘要、對帳狀態。
  - 查詢結果必須附上：統計區間、使用的條件、納入的交易 ID／筆數、排除條件（例如未入帳）。
- **P1**
  - 自訂日期範圍與比較（上月、去年同期）。
  - 收支比較、現金流、儲蓄率、淨資產趨勢、自訂報表。
  - 異常偵測：高於 12 個月基準、分類暴增、重複扣款、疑似訂閱。
  - 月度回顧、每週摘要。
- **P2**
  - 公式卡／自訂計算指標、自訂分析技能（skills）。
  - 客服式「幫我找可以省的錢」建議。

### 3.16 安全、隱私、資料主權

- **P0**
  - MCP 遠端連線使用 HTTPS；MVP 以高強度密鑰（URL query 或 Bearer）驗證，正式版升級 OAuth 2.1／DCR 或 passkey。
  - 認證決策（已定案）：MVP 使用高熵靜態 token（URL query 或 Bearer），以 HTTPS 傳輸並加速率限制；認證層做成可替換介面，之後再升 OAuth 2.1。
  - 讀寫分權：可發行唯讀 token 與讀寫 token。
  - 所有寫入需經 proposal 確認；proposal 有期限、一次性、冪等鍵（idempotency key）。
  - Audit log：記錄誰、何時、哪個工具、前後值、proposal id。
  - 不儲存網銀帳號密碼、OTP、信用卡完整卡號；只存必要末四碼與別名。
  - 結構化日誌不記錄完整敏感內容；密鑰可輪替。
  - 提案與確認流程防重放、防重複提交。
  - 完整資料匯出（CSV／JSON；P1 加 Beancount、Excel）。
  - 定期快照備份（D1 匯出＋保存多份版本），可還原。
- **P1**
  - R2 附件加密／簽名網址。
  - 敏感欄位遮罩（帳號末四碼、金額隱藏）供 AI 回覆。
  - 兩階段確認：刪除、批次覆寫、規則套用歷史需額外確認。
  - IP／裝置速率限制、異常呼叫警示。
- **P2**
  - OAuth 2.1 + 動態客戶端註冊、Passkey、細緻 scope、OIDC。
  - 多成員權限（誰可讀、誰可寫、誰只能看共享帳本）。

### 3.17 收款、收入與應收

> 收款與收入是 P0 核心，與支出共用交易引擎，但流程、路由與報表分開處理。

- **P0**
  - 收入分類（可自訂、含子分類）：薪資、獎金／年終／三節、佣金／抽成、小費、接案／兼職／稿費、投資收益（股利、利息、配息、租金）、退款／折讓／現金回饋、中獎（統一發票、彩券、抽獎）、紅包／禮金、補助／津貼、二手出售、其他收入。
  - 收款來源／付款人欄位：付款人、平台、雇主、活動或發票號碼可選。
  - 收款管道與路由：現金、銀行入帳、電子支付收款（如街口支付收款、LINE Pay、悠遊付等，依實際支援）、平台撥款、外幣入帳。每種工具可設定「收款 → 入哪個帳戶」。
  - 電子支付收款與提領：客人用街口支付付款 → 街口收款入街口帳戶（收入）；街口帳戶提領到銀行 → 內部轉帳（不是收入）。
  - 毛額、費用、稅額、實收：收入交易可拆 `gross`、`fee`（平台抽成／手續費）、`tax_withheld`（扣繳）、`net`（實收）。預設以毛額認列收入、手續費列支出；可設定改以淨額認列，但不得同時重複認列。
  - 小費收入：列小費分類，可選擇填雇主／班別／來源；可與薪資同月彙總，也可分開追蹤。
  - 中獎收入：支援統一發票中獎（可連結發票文件）、彩券、抽獎；可記扣繳稅額與實收；中獎獎金為收入，發票對獎在 P1 自動化。
  - 退款不等於收入：連結原支出的退款、退貨、現金回饋折抵預設沖減原交易或原分類；無原交易時才記入「退款」收入分類，避免虛增收入。
  - 應收（P0）：代墊、貨款、借出、平台待撥；建立 `receivable` 並連結來源交易或單獨建立。
  - 部分／全部收款：收款時沖銷應收，不列收入；有手續費則另列支出；逾期未收可查詢。
  - 收入規則：與支出共用規則引擎，方向可為 income；支援薪資、小費、中獎、退款等系統詞庫與使用者規則；規則未命中時一樣走 `needs_input`（可附 AI 建議）。
  - 收入批次：多筆小費、多筆平台撥款可一次提議、確認。
  - 收入報表：收入總額（毛／淨）、分類、來源、收款管道、期間比較、儲蓄率、與支出合併的現金流。
- **P1**
  - 平台撥款對帳（平台報表 vs 銀行入帳 vs 手續費）、電子支付收款明細匯入。
  - 分派小費（多人拆分）、時薪／班表連結。
  - 中獎與扣繳稅額年度整理。
- **P2**
  - 多幣別收入、跨境平台結匯、店家收款與開立發票。

---

## 4. 資料模型（Cloudflare D1 / SQLite）

所有金額為整數最小單位（如 `amount_minor`）；日期為 ISO 字串；時間戳為 UTC；業務日期以 Asia/Taipei 為預設。

### 4.1 核心帳本

| 表 | 用途 | 關鍵欄位 |
|---|---|---|
| `ledgers` | 帳本（個人／家庭／旅遊／專案／公司） | id, name, kind, base_currency, timezone, archived |
| `members` / `ledger_members` | 成員與角色（P1） | ledger_id, member_id, role, privacy_level |
| `accounts` | 帳戶與信用卡（含資產／負債） | id, ledger_id, name, type, currency, opening_balance_minor, credit_limit_minor, is_default, archived |
| `payment_methods` | 支付工具 | id, ledger_id, name, provider, kind, default_route_id, archived |
| `payment_routes` | 支付工具到資金來源的路由 | id, payment_method_id, priority, conditions_json, funding_account_id, active |
| `categories` | 收入／支出分類 | id, ledger_id, name, kind, parent_id, group_name, is_system, archived |
| `merchants` | 商家主檔 | id, ledger_id, canonical_name, default_category_id, default_account_id, archived |
| `merchant_aliases` | 商家別名／帳單摘要 | id, merchant_id, alias, normalized_alias, source |
| `rules` | 分類／改名／路由／標籤／拆分規則 | id, ledger_id, name, kind, priority, enabled, conditions_json, actions_json, source, last_matched_at |

### 4.2 交易與分錄

| 表 | 用途 | 關鍵欄位 |
|---|---|---|
| `transactions` | 語意交易主檔 | id, ledger_id, kind, purpose, status, occurred_on, posted_on, currency, total_minor, merchant_id, description, note, installment_plan_id, proposal_id, source, created_at, updated_at, voided_at |
| `transaction_splits` | 一筆交易拆多分類／明細 | id, transaction_id, category_id, amount_minor, tax_minor, note, project_id, document_item_id |
| `transaction_tenders` | 付款組成（資金來源） | id, transaction_id, funding_account_id, payment_method_id, amount_minor, currency, fx_rate, fx_date, points_program_id, points_qty, voucher_id, statement_line_id |
| `transaction_links` | 交易關聯 | id, from_transaction_id, to_transaction_id, relation (refund_of / reimbursement_of / auth_of / duplicate_of / adjustment_of) |
| `tags` / `transaction_tags` | 標籤（含專案） | tag_id, transaction_id, name |
| `journal_postings` | 系統自動產生的複式分錄 | id, transaction_id, account_id, commodity, quantity, base_value_minor, direction |

規則：

- `sum(splits.amount_minor) = transactions.total_minor`（收入、支出、退款）。
- `sum(tenders.value_minor) = transactions.total_minor`（含點數估值）。
- 每筆交易產生的 `journal_postings` 以本位幣計必須借貸平衡。
- `transactions.kind` 為 `expense`、`income`、`transfer`、`refund`、`adjustment`；儲值、繳卡費、帳戶互轉為 `transfer` 加 `purpose`。

### 4.3 信用卡與分期

| 表 | 用途 | 關鍵欄位 |
|---|---|---|
| `card_profiles` | 信用卡設定 | account_id, statement_closing_day, due_day, due_offset_days, cutoff_basis, apr_bps, annual_fee_minor, reward_program_id |
| `card_statements` | 每期帳單 | id, account_id, period_start, period_end, closing_date, due_date, opening_balance_minor, closing_balance_minor, minimum_due_minor, status, reconciled_at |
| `statement_lines` | 帳單明細 | id, statement_id, transaction_id, installment_schedule_id, kind, amount_minor, descriptor |
| `installment_plans` | 分期計畫 | id, purchase_transaction_id, account_id, principal_minor, tenor, apr_bps, fee_minor, first_statement_period, status |
| `installment_schedules` | 每期分期排程 | id, plan_id, period_no, due_period, principal_minor, interest_minor, fee_minor, total_minor, status |
| `authorizations` | 待入帳授權（P0，與 transactions 整合） | id, account_id, occurred_on, merchant_id, authorized_minor, posted_transaction_id, status |

### 4.4 點數、回饋

| 表 | 用途 | 關鍵欄位 |
|---|---|---|
| `reward_programs` | 回饋方案 | id, name, unit_name, valuation_minor_per_unit, expiry_policy |
| `reward_rules` | 回饋規則 | id, program_id, account_id, category_id, merchant_id, date_from, date_to, rate_bps, cap, priority |
| `point_lots` | 點數批次（到期管理） | id, program_id, earned_on, expires_on, qty_earned, qty_remaining, source_transaction_id |
| `point_entries` | 點數流水 | id, program_id, lot_id, transaction_id, kind, qty, occurred_on, note |

### 4.5 文件、預算、定期、匯入、工作流程

| 表 | 用途 | 關鍵欄位 |
|---|---|---|
| `documents` | 發票／收據／對帳單／保固 | id, ledger_id, kind, seller_name, seller_tax_id, invoice_number, invoice_period, carrier_id, random_code, doc_date, currency, total_minor, tax_minor, source, attachment_key, ocr_text, metadata_json |
| `document_items` | 文件品項 | id, document_id, description, qty, unit_price_minor, amount_minor, tax_minor, category_id |
| `document_links` | 文件與交易／split 關聯 | document_id, transaction_id, split_id, relation |
| `budgets` | 預算 | id, ledger_id, scope, category_id, project_id, amount_minor, currency, period_type, starts_on, ends_on, rollover |
| `budget_instances` | 各期預算執行 | id, budget_id, period_start, period_end, allocated_minor, carried_in_minor, spent_minor |
| `sinking_funds` | 沉沒基金／目標 | id, ledger_id, name, target_minor, target_date, currency, status |
| `recurring_templates` | 定期交易／訂閱 | id, ledger_id, name, template_json, recurrence_rule, next_run_on, amount_mode, auto_post, status |
| `recurring_occurrences` | 定期交易實例 | id, template_id, due_on, proposal_id, transaction_id, status |
| `import_batches` | 匯入批次 | id, ledger_id, source_kind, source_name, mapping_json, status, counts_json, rolled_back_at |
| `import_rows` | 匯入列 | id, batch_id, row_no, raw_json, normalized_json, fingerprint, status, transaction_id, error |
| `reconciliations` | 對帳紀錄 | id, account_id, statement_id, reconciled_on, statement_balance_minor, cleared_balance_minor, difference_minor, adjustment_transaction_id, status |
| `fx_rates` | 匯率 | id, base, quote, rate, as_of, source |

### 4.6 工作流程與稽核

| 表 | 用途 | 關鍵欄位 |
|---|---|---|
| `proposals` | 所有寫入的預覽與確認 | id, ledger_id, tool, action, payload_json, preview_json, status, idempotency_key UNIQUE, expires_at, created_at, confirmed_at |
| `audit_events` | 審計紀錄 | id, ledger_id, proposal_id, actor, action, entity, entity_id, before_json, after_json, request_id, created_at |
| `snapshots` | 備份／還原點 | id, ledger_id, kind, storage_ref, row_counts_json, checksum, created_at, note |
| `receivables` | 代墊／借出／應收（P1） | id, ledger_id, counterparty, principal_minor, due_on, source_transaction_id, status |
| `holdings` / `loans` / `assets` | 投資、貸款、資產（P1／P2） | 依階段定義 |

---

## 5. MCP 工具面

設計原則：**工具數量少、以 action 分流**（社群經驗：60～100 個工具會讓模型選錯；actual-mcp-server 以約 15 個工具涵蓋 100+ 操作）。目標：**12 個核心工具**，其中寫入工具一律只產生 proposal。

### 5.1 讀取工具（readOnlyHint）

| 工具 | 用途 | 主要 action／輸入 |
|---|---|---|
| `get_context` | 取得目前工作上下文 | 今日日期、時區、預設帳本、帳戶、支付工具與路由、分類、熱門商家、規則摘要、預算、待確認清單、待確認提案、近期到期 |
| `query_ledger` | 查詢帳本 | `search_transactions`、`get_transaction`、`search_documents`、`list_pending`、`list_upcoming`、`list_rules`、`duplicate_candidates`、`data_health`、`get_statement`、`get_installments`、`get_points` |
| `get_report` | 報表與分析（全部由 SQL 計算） | `spending_summary`、`income_vs_expense`、`category_trends`、`merchant_ranking`、`budget_status`、`cashflow_forecast`、`net_worth`、`subscription_audit`、`card_summary`、`tax_summary`、`custom_query` |
| `get_proposal` | 重新取得提案內容 | proposal_id |
| `export_data` | 匯出資料 | format: csv/json/beancount；scope：交易、文件清單、完整備份 |

### 5.2 寫入工具（全部 two-phase：propose → confirm）

| 工具 | 用途 | 主要操作 |
|---|---|---|
| `propose_transactions` | 提議新增交易（可批次） | 支出、收入、轉帳／儲值／繳卡費、退款、調整；每筆可含 splits、tenders、支付工具、分期、點數折抵、外幣、標籤、發票收據連結 |
| `propose_transaction_changes` | 提議修改既有資料 | 更新、刪除／軟刪除、還原、拆分、合併重複、批次改分類／標籤、分類待確認交易、連結退款、對帳、撤銷對帳 |
| `propose_config_changes` | 提議設定變更 | 帳戶、支付工具、路由、分類、商家／別名、規則、預算、沉沒基金、定期交易、回饋方案、期初餘額、帳本、分期覆寫 |
| `propose_document` | 提議新增／連結文件 | 發票、收據、刷卡簽單、對帳單、保固；品項、OCR 文字、與交易／split 連結 |
| `propose_import` | 提議匯入 | CSV／JSON／列資料；欄位映射、乾跑預覽、重複與衝突報告、套用規則結果 |
| `confirm_proposal` | 確認並提交 proposal | proposal_id、可選 idempotency_key；提交後回傳交易 ID、undo 參照 |
| `cancel_proposal` | 取消 proposal | proposal_id、原因 |
| `undo` | 撤銷已提交的操作 | proposal_id 或 audit event；以反向分錄／還原快照處理，需再次確認 |

### 5.3 Proposal 回應格式（草案）

```json
{
  "proposal_id": "prop_...",
  "status": "pending_confirmation",
  "expires_at": "2026-12-17T12:30:00Z",
  "requires_user_confirmation": true,
  "summary": "新增 4 筆交易",
  "items": [
    {
      "item_ref": 1,
      "kind": "expense",
      "occurred_on": "2026-12-17",
      "merchant": "全聯福利中心",
      "total": 356,
      "currency": "TWD",
      "splits": [{ "category": "超市", "amount": 356 }],
      "tenders": [
        {
          "payment_method": "台新信用卡",
          "funding_account": "台新信用卡",
          "amount": 356,
          "billing_cycle": {
            "statement_period": "2026-12-06~2027-01-05",
            "closing_date": "2027-01-05",
            "due_date": "2027-01-22"
          }
        }
      ],
      "classification": {
        "source": "rule",
        "rule_id": 12,
        "rule_name": "全聯 → 超市"
      },
      "assumptions": [],
      "warnings": []
    }
  ],
  "needs_input": [],
  "confirmation_prompt": "請確認是否寫入以上 4 筆交易。"
}
```

### 5.4 工具錯誤與不變量

- 任何寫入工具都不得直接寫入正式資料；只寫入 `proposals`（狀態 pending）。
- `confirm_proposal` 只在狀態 pending、未過期、且使用者明確確認後執行；重複確認回傳同一個結果（idempotent）。
- 金額、日期、分類、帳戶必須由伺服器驗證；不存在的分類／帳戶直接標為錯誤，不自動建立（除非使用者明確要求建立）。
- 每筆交易必須通過：splits 合計＝total、tenders 合計＝total、借貸平衡、幣別合法、分期排程完整。
- 規則未命中且使用者未明確講分類時，`classification.source = "unclassified"`，分類為 `null`，狀態 `needs_input`；不可用 `rule` 或 `stated` 偽裝。
- AI 建議的分類只以 `classification.suggestion` 欄位呈現，`classification.source = "ai_suggested"`，必須經使用者確認才生效。
- 錯誤訊息要可行動：指出缺少什麼、可用選項、如何修正。

---

## 6. 對話流程與典型情境

### 6.1 一般流程

1. 使用者用自然語言描述（可多筆、可混合支付）。
2. 模型呼叫 `get_context`（首次或需要帳戶／分類清單時）。
3. 模型呼叫對應的 `propose_*` 工具，只傳遞使用者訊息可支持的金額、日期、商家、分類；不得捏造。
4. 伺服器回傳 proposal（含完整預覽、規則命中、假設、警示、缺資料）。
5. 模型以白話摘要請使用者確認；若 `needs_input`，只問必要問題。
6. 使用者確認 → 模型呼叫 `confirm_proposal` → 回報已寫入的 ID、分類、付款組成與可撤銷方式。
7. 使用者修正 → 用 `propose_transaction_changes` 再走一次預覽確認；可同時提議產生學習規則。

### 6.2 情境 A：多筆日常記帳

> 使用者：「今天早餐 80、午餐 120 街口、全聯 356 刷台新卡」

預覽：

| 日期 | 商家 | 金額 | 分類（來源） | 付款 |
|---|---|---|---|---|
| 12/17 | 早餐 | 80 | 餐飲（規則：早餐） | 現金（預設） |
| 12/17 | 午餐 | 120 | 餐飲（規則：午餐） | 街口支付 → 街口帳戶（路由） |
| 12/17 | 全聯福利中心 | 356 | 超市（規則：全聯） | 台新信用卡（帳單 1/05 結帳、1/22 到期） |

使用者確認後寫入；模型回報交易 ID 與分類來源。

### 6.3 情境 B：規則沒命中

> 使用者：「IKEA 買收納盒 1,280 刷卡」

系統無 IKEA 規則（或使用者自訂規則未命中）→ proposal 顯示：

- 分類：未分類（無規則命中）
- AI 建議（僅供參考）：購物
- 選項：購物／其他／建立新分類／先不記

使用者：「算購物，以後 IKEA 都購物」→ 重新提議／或確認時套用 → 建立學習規則後寫入。

### 6.4 情境 C：分期

> 使用者：「11/20 在 momo 買 12,000 分 6 期 0 利率，刷台新卡」

預覽必須包含：

- 消費認列：11/20、購物、12,000（一次認列）
- 信用卡帳單：所屬帳單期與繳款日
- 分期計畫：6 期、每期 2,000、首期入帳期、最後一期、剩餘期數
- 提醒：每期只列為帳單／負債清償，不再計入消費

### 6.5 情境 D：錢包儲值與混合付款

- 「從銀行轉 1,000 到街口帳戶」→ 轉帳，不計支出。
- 「全聯 500，用街口幣 100＋街口帳戶 400」→ 支出 500；tenders：點數 100（估值）、街口帳戶 400；扣點 FEFO。
- 街口支付綁台新卡消費 → 支付工具街口、資金來源台新信用卡，不扣街口帳戶餘額。

### 6.6 情境 E：退款

> 使用者：「上週全聯那筆 356 退貨了」

系統找回原交易 → 提議退款交易（連結原交易）→ 付款組成沿原路徑沖回 → 使用者確認 → 報表以原分類淨額呈現。

### 6.7 情境 F：收據／發票

使用者上傳照片或 PDF → ChatGPT 擷取文字 → `propose_document` → 預覽商家、日期、金額、稅額、品項、建議分類 → 使用者確認 → 儲存文件與連結交易 → 可查詢、保固提醒、對獎（P1）。

### 6.8 情境 G：匯入與對帳

使用者貼上 AndroMoney CSV 或對帳單文字 → `propose_import` → 預覽：筆數、重複、分類結果、異常列 → 確認匯入 → 取得批次 ID、可 rollback → 若為對帳單，進入對帳：比對期末餘額、列出未配對交易、差異 → 建立調整或修正 → 完成對帳。

### 6.9 情境 H：查詢與報表

> 使用者：「這個月跟上月比，哪個分類增加最多？」

模型呼叫 `get_report` → 伺服器計算 → 回覆必須列出：比較期間、各分類金額與增減、納入筆數、若有未入帳或未分類交易則標明排除。

### 6.10 情境 I：代墊與共享

> 使用者：「這筆高鐵 1,200 幫同事墊，他還沒還」

提議：支出（分類交通）＋應收 1,200（對象：同事）；使用者確認。還款時記為應收沖銷，不列收入。共享帳本／拆帳流程在 P1。

### 6.11 情境 J：多幣別

> 使用者：「東京晚餐 3,200 日圓刷台新」

提議：原幣 JPY 3,200、預估換算 TWD（使用近期匯率，標示為預估）、海外手續費可選；帳單入帳後再以實際台幣金額校正，保留匯差紀錄。

### 6.12 強制確認規則

- 模型**不得**在同一輪對話中先 `propose` 再自行 `confirm`；必須等待使用者明確肯定（「確認」「好」「寫入」等）。
- 若使用者只回答部分內容（例如只修正日期），重新提議並再次確認。
- 批次中部分項目有誤：可整批取消或修正後重新提議；不允許未確認部分項目。
- 刪除、大量改分類、套用規則到歷史、覆寫設定，一律預覽筆數與影響範圍，必要時要求二次確認。

---

## 7. 防錯與分類品質機制

### 7.1 分類瀑布

```
使用者明確說出的分類（仍需確認）
  ↓ 無
使用者規則（依優先序）
  ↓ 無
系統內建詞庫
  ↓ 無
needs_input（可附 AI 建議，但不得自動採用）
```

### 7.2 品質保證

- **黃金測試集**：建立至少 100 筆台灣常見語句／商家／備註（例：「早餐 80」「全聯 356」「小七 35」「Uber Eats 220」「台電 1,200」「薪資 60,000」），驗證：
  - 已知規則必須命中且分類正確
  - 未知商家必須是 `needs_input`，不得自動分類
  - AI 建議不得寫成 `rule` 或直接 posted
- **規則優先序測試**：較長／較具體規則優先；使用者規則優先於系統詞庫；衝突可解釋。
- **回歸測試**：規則修改後，重跑黃金測試集；不允許大幅降低正確率。
- **可解釋性**：每筆分類回傳 source、rule_id、suggestion（若有）、原因說明。
- **稽核**：所有 AI 建議、使用者確認與修正都留 audit log。
- **數量不變量**：splits、tenders、分錄平衡、帳單總額、預算總額皆有自動檢查。

---

## 8. 系統架構與部署

### 8.1 技術架構

```
iPhone 上的 ChatGPT App
  │  （遠端 MCP，HTTPS）
  ▼
Cloudflare Worker（TypeScript，MCP Streamable HTTP，無狀態）
  │
  ├─ D1（SQLite）：帳本、交易、規則、提案、稽核、快照
  ├─ R2（選用，P1）：發票／收據附件
  └─ 密鑰管理：Worker secrets（MCP token、加密金鑰）
```

- **MCP 傳輸**：Streamable HTTP（新版 protocol 及 2025 相容），無狀態 per-request；工具全部由伺服器端 schema 驗證。
- **時間**：Worker 以 UTC 執行，業務日期以 ledger.timezone（預設 Asia/Taipei）計算。
- **金流**：全部金額整數；SQL 統計，不交給模型心算。
- **附件**：P1 使用 R2；P0 可只存 OCR 文字與外部連結，暫不存原檔。

### 8.2 環境與部署

| 項目 | 內容 |
|---|---|
| 帳號 | Cloudflare 免費帳號；網域已在 Cloudflare |
| 執行環境 | 本機 `wrangler dev --local`；正式 `wrangler deploy` |
| 資料庫 | D1，本機與遠端各自 migrations；正式前先備份 |
| 網域 | 自訂子網域（例：`mcp.<你的網域>`），由 Cloudflare 提供 TLS |
| 密鑰 | `MCP_API_KEY`（MVP）；正式版升級 OAuth 2.1 |
| 環境 | local／staging（可選）／production |
| 備份 | 每日 D1 匯出快照，保留至少 30 天；手動快照可隨時建立 |
| 成本 | Workers 免費 10 萬請求/日；D1 免費 5GB／500 萬讀取／10 萬寫入/日；R2 免費層足夠個人使用；超量才需 US$5/月等級方案 |

### 8.3 ChatGPT 連接器

1. 部署 Worker 並綁定自訂網域。
2. 設定 MCP 密鑰，取得連線 URL（MVP：`https://mcp.<網域>/mcp?key=<secret>`）。
3. 在 ChatGPT（Plus／Pro）啟用開發者模式／自訂連接器，新增遠端 MCP。
4. 驗證工具清單、跑測試對話。
5. 正式版改用 OAuth 2.1，不在 URL 放密鑰。

### 8.4 非功能需求

- 讀取工具 p95 < 1 秒；單筆記帳 proposal p95 < 2 秒。
- 所有寫入具冪等性；Worker 重試不重複寫入。
- 錯誤可讀且可行動（告訴使用者缺什麼欄位、可用分類清單）。
- 遷移（migration）向後相容；每次上線前自動跑煙霧測試。
- 日誌不落敏感資料；只有 request id、工具名、耗時、狀態。

---

## 9. 分階段 Backlog

### Milestone 0：基礎與骨架

- Worker + MCP 無狀態端點 + 密鑰驗證 + `/health`
- D1 schema、migrations、種子資料（分類、帳戶、系統規則）
- `get_context`、`export_data`
- proposal／confirm／audit 基本流程
- 部署與自訂網域、連接器驗證

### Milestone 1（修訂版）：正確的日常記帳核心（P0）

- 帳戶、付款組成、支付工具與路由（不預設任何帳戶／付款方式）
- 分類、商家／別名、規則引擎（條件、優先序、乾跑、套用歷史）
- 交易：收入（薪資、小費、中獎、退款等）、支出、轉帳（儲值／繳卡費）、退款、拆分、混合付款
- 收款、收入與應收（P0 完整：收入分類、收款管道路由、電子支付收款、毛額／費用／實收、退款不重複計收入、應收沖銷不列收入、收入規則、收入報表）
- `needs_input` 與 AI 建議分離；學習規則
- 基本查詢與報表（分類、商家、期間、預算狀態、收入報表）
- 通用匯入（結構化列、預覽、去重、rollback）
- 基本預算、定期交易範本、對帳（第一版）
- 黃金測試集、不變量測試、煙霧測試

### Milestone 2（修訂版）：支付、卡片、點數、單據、附件（P0）

- 支付路由完整版（依商家／分類／金額／日期、條件式路由）
- 信用卡設定、帳單週期、待入帳授權配對、帳單摘要對應、對話式批次設定
- 分期計畫（0 利率與計息、提前清償、退款取消）
- 點數方案、批次到期 FEFO、折抵與回饋估算、現金回饋入帳
- 收據／發票：文件新增、連結交易／split、搜尋、載具 CSV 匯入、對獎
- 附件可選保存（R2）、OCR 文字、版本管理、簽名網址
- 對帳完整版、資料健康檢查
- 完整審計、undo、快照、匯出（CSV／JSON）

### Milestone 3（修訂版）：規劃、共享、多幣別、資產負債（P1）

- 多週期預算、滾存、預算模板、固定／彈性分類、沉沒基金、safe-to-spend
- 共享帳本、家庭成員、拆帳、代墊、應收應付、借還款
- 多幣別帳戶與交易、海外刷卡、旅遊模式、匯兌損益
- 訂閱稽核、漲價與試用提醒、定期交易進階週期
- 資產負債、淨資產、貸款攤還、手動資產（房、車、保單）
- PDF／OFX 匯入（ChatGPT 擷取）、附件存 R2
- OAuth 2.1、唯讀 token、敏感資料遮罩、速率限制
- 共用的月度／每週回顧（在對話中產生）

### Milestone 4（修訂版）：財富與洞察（P2）

- 投資持倉、成本、配息、資產配置、淨資產歷史
- 現金流預測、蒙地卡羅、目標規劃
- 卡片回饋最佳化與活動日曆
- 稅務／列舉扣除額整理、公司報帳與統編、電子發票開立追蹤
- 自訂公式卡與分析技能、自訂報表
- email 轉寄收據、進階自動化與主動提醒

---

## 10. 社群研究摘要（需求依據）

### 10.1 取樣

- 台灣區 App Store：11 款 App、約 4,800 則近期／最有幫助評論
  - AndroMoney、CWMoney、天天記帳、記帳城市、簡單記帳、Money+記帳、Ahorro、MOZE、麻布記帳、說說記帳、MoneyWiz
- 美國區 App Store：6 款 App、約 2,700 則評論
  - YNAB、Copilot Money、Monarch Money、Spendee、Wallet、Toshl Finance
- Reddit：r/budget、r/ynab 的 missing features 討論串
- GitHub：Actual Budget、Firefly III、actual-mcp、actual-mcp-server、LunchMoney MCP、Fungible、Finlynq、Accountant24、beancount-io

> 註：App Store RSS 僅取近期與最有幫助頁面，非全量評論；以上作為需求方向與痛點證據，不作為統計推論。

### 10.2 台灣 App 負評主軸

- **AndroMoney**：電子發票匯入失敗／重複、同步失敗與資料遺失、備註歷史消失、日期選擇難用、分類圖示亂掉、PDF 匯出功能失效。
- **CWMoney**：交易排序、刪除發票後重複匯入、無法離線開啟、計算與預算錯誤、出國日期錯位。
- **MOZE**：漲價、沒有買斷、應收與卡費對帳 bug、折扣被列收入、收入沒有子分類、沒有投資功能、小工具與同步問題。
- **麻布記帳**：銀行同步缺漏／重複、規則沒套用、漲價、要輸入網銀帳密與手機註冊的隱私疑慮。
- **記帳城市**：廣告體驗、強制看廣告、改版介面、同步與出國時間跳動。
- **說說記帳**：輸入後沒記到、報表錯誤、描述被覆蓋、使用次數限制。
- **Money+ 記帳**：只能美金、無法複製帳本、備份／會員跨機問題。

### 10.3 國際 App 負評與許願

- **YNAB**：自訂週期不足、報表弱、手機版看不到收支比較、對帳流程、匯入／同步中斷、改版後 UX 變差。
- **Copilot**：只適合基本用途、深度自訂與分析不足、同步重複／漏資料、部分銀行不支援、Amazon 品項無法自動拆分類。
- **Monarch**：價格上漲、行動版卡頓、設定問題多、銀行連線。
- **Spendee**：更新後閃退、Shortcuts 整合不足、UI 改版反彈。
- **Wallet**：各平台功能不一致、銀行連線與 PIN 問題、純手動帳戶理解困難。
- **Toshl**：自動分類無法重新套用歷史、商家欄位、同步、iPad 版。

### 10.4 開源與 GitHub 許願

- Actual：規則動作範本、公式卡與公式規則、多幣別、手機計算機、蒙地卡羅分析、借還款追蹤、匯入去重。
- Firefly III：OIDC、passkeys、Teller.io 連線、轉帳手續費、交易範本、匯入乾跑預覽、信用卡分期、QIF／QFX、合併分類。
- actual-mcp：多帳本、OIDC、貨幣符號、同步相容性。
- Accountant24：純文字帳本、PDF 對帳單／收據匯入、可教導的持久記憶、skills、Git 還原。
- Fungible：規則在重新同步後仍存活、CSV 彈性映射、重複審查、12 個月基準分數卡。
- Finlynq：第一方 MCP、OAuth 2.1、CSV／Excel／PDF 匯入、預算、投資、貸款、訂閱、FX。

---

## 11. 待確認事項（已定案，不阻擋實作）

1. ~~優先順序：P1 中「共享家庭／代墊」「多幣別旅遊」「資產投資」哪一項最先？~~ → **不重要，由實作順序自然決定**。
2. 信用卡與支付工具實際清單 → **使用者稍後對話式提供**，系統需支援 `propose_config_changes` 批次新增／更新、缺欄位時詢問不猜。
3. 附件是否需要保存 → **需要但不強制**，先實作文件結構與 OCR 文字，R2 可後續啟用。
4. ~~匯入舊資料時，AndroMoney 哪個匯出格式與欄位~~ → **不遷移（已棄用多年）**，不列為 MVP 前置條件。
5. 預設帳戶與預設幣別 → **幣別預設 TWD、時區 Asia/Taipei、不預設任何帳戶或付款方式**（現金、信用卡、Apple Pay 都不預設）。
6. 正式版驗證方式 → **MVP 用高熵靜態 token（URL query 或 Bearer）+ HTTPS + 速率限制**，認證層做成可替換介面，正式版再升 OAuth 2.1。

---

## 12. 下一步（已定案可執行）

1. 確認本規格（v0.2）與修訂版 Milestone 範圍。
2. 依修訂版 Milestone 0、1 拆成實作任務清單與驗收條件。
3. 建立測試資料集：信用卡結帳日邊界、分期、街口支付路由、收入（薪資、小費、中獎）、應收、退款、混合付款、附件無附檔案、無預設付款路由回 `needs_input`。
4. 開始實作 Milestone 0（Worker + MCP + D1 schema + proposal 流程 + 部署 + 連接器驗證）。
