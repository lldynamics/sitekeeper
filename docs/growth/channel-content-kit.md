# 工地掌柜 1.0.5 多渠道冷启动内容包

本内容包用于配合 [首月试用计划](launch.md) 分阶段投放。**发布前提**：
- 中国大陆 App Store 完成 ICP 备案上架前，抖音/快手等大陆强转化渠道仅做内容预热与需求收集，**优先投放当前已可直接下载的香港/台湾/海外华语与英文渠道，以及 iPad 装修/机电垂直人群**。
- 所有素材须使用示例工程数据，不虚构未上线功能，涉及工程计算与 CAD 测量均说明「仅供现场估算，以设计图纸与规范为准」。
- 渠道链接按 [首月试用计划](launch.md) 使用 `scripts/release/sitekeeper_campaigns.py` 生成对应的 `ct` 参数，未生成前使用 `https://apps.apple.com/app/id6766023111`。

---

## 一、小红书图文笔记（3 篇，主打 iPhone / iPad 装修与机电群体）

### 笔记 1：iPad 下工地离线看 CAD 图纸（最强差异化钩子）

- **封面大字**：`拿 iPad 下工地看 DWG 图纸｜居然离线还无广告`
- **标题备选**：
  1. 地下室没信号也能看 CAD 图纸！这个 iPad 工地工具太省心了
  2. 不充年费不弹窗，我用 iPad 离线看 DWG 图纸＋测距＋打点整改
- **正文**：
  > 跑工地最烦三件事：地下室没网打不开图纸、看图软件一打开先看广告还要登录、现场改了灯位回头全忘。
  >
  > 最近把项目图纸和台账挪到了 **工地掌柜**（iPhone / iPad 通用，免注册登录，数据存在自己设备里）：
  >
  > 1. **离线看 DWG / DXF / PDF**：不用把图纸传到别人服务器，双指缩放顺滑，还能关图层、暗显底图，原文件也不会被改坏。
  > 2. **长按放大镜捕捉测距**：量距离、测角度、按图层汇总工程量、数图块，测完还能直接带进电工/混凝土/钢筋/瓷砖计算器估算（现场仍以正式设计图为准）。
  > 3. **图上直接打点建整改**：哪个点位要返工，直接在图纸上插图钉拍前后照片，一键导出一份带位置放大图的整改单 PDF 发施工群。
  > 4. **账目和报价也在同一个项目里**：收款、材料、点工和日报不用切 5 个软件，还能直接导出完整 ZIP 备份带走。
  >
  > 目前在 App Store 港区/美区可直接搜「工地掌柜 / Sitekeeper」（国区还在补备案中）。用 iPad 跑装修、机电、弱电现场的同行可以试试示例工程感受一下。
- **配图建议（4–5 张实拍+截屏）**：手拿 iPad 在工地/桌面显示深色 CAD 平面图（封面）→ 放大镜捕捉测距特写 → 图钉整改单 PDF 预览 → iPad 分栏工作台。
- **标签**：`#iPad下工地 #CAD看图 #室内装修项目经理 #机电工程 #弱电施工 #工地日常 #效率工具`

---

### 笔记 2：小施工队老板隐私记账（直击「不敢把账本传云端」痛点）

- **封面大字**：`为什么我不用云端工地记账？内部月报和客户对账必须分开`
- **标题备选**：
  1. 做装修/包工程最怕对账扯皮：合同、收款、材料、点工终于理清了
  2. 免登录、无广告的离线工程记账，还能一键隐藏屏幕金额
- **正文**：
  > 自己带小施工队接活，最头疼不是干活，是月底核账：
  > - 合同 12 万，收了两笔进度款，还剩多少没收？
  > - 材料商的送货单拍了一相册，根本分不清是哪个工地的；
  > - 给客户核收款时，最怕把自己的材料底价和利润表一起截过去。
  >
  > 在 **工地掌柜** 里我是这样分的：
  > - **记账顺手拍送货单 OCR**：扫描一次同时归档票据并勾选进材料单，不会丢单；
  > - **内部收支月报 vs 客户精简对账单分开出**：自己查材料、人工和现金流看内部月报；发给甲方只发客户对账单，只列合同、累计已收和未收；
  > - **防偷看细节很实用**：在现场给甲方看手机时，开一下「隐藏经营金额」就能把敏感数字打码，还能加 Face ID 应用锁；
  > - **纯本地存储**：不用注册账号，不上传别人服务器，自己随时导出完整 ZIP 或备份到私人 iCloud。
  >
  > 第一次打开可以先点「示例工程」试记一笔收款，不录入真实数据也能体验。
- **标签**：`#装修施工 #工程记账 #包工头日常 #小型施工队 #工程报价 #施工管理`

---

### 笔记 3：水电/装修现场算量直出材料报价单

- **封面大字**：`现场算完电缆地砖混凝土，直接生成材料单和报价 PDF`
- **标题**：跑现场少按 10 遍计算器：算量、清点材料、出报价单一步到位
- **正文**：
  > 以前在工地算电缆线径/压降/空开、算地砖排料、算混凝土和钢筋重量，算完抄在微信备忘录，晚上再一条条敲进 Excel 做报价单，特别容易抄错单位和数量。
  >
  > **工地掌柜** 把常用工程算量和报价单打通了：
  > - 内置电流、电缆压降、线管穿线率、桥架填充率、空开选型、混凝土、钢筋、瓷砖、墙面面积、定尺下料等工具（估算辅助，施工以规范为准）；
  > - 算完的结果可以直接带入材料清单，再生成报价单；
  > - 导出报价 PDF 前可以单独核对对外单价、税率和折扣，还能加本次报价的公司标志，预览确认没问题再分享给客户。
  >
  > 全程离线可用，无弹窗广告。适合水电师傅、机电技术员和独立工长。
- **标签**：`#水电工 #电工计算 #装修报价单 #工程算量 #施工工具箱 #工地好物`

---

## 二、港澳台繁体中文社群文案（立即可下载，配合 `zh-Hant` 上线立刻推）

### 1. 香港工程／裝修／水電 Facebook 群組與 Threads（港式口語精簡版）

- **標題／首句**：做地盤／裝修最怕無訊號睇唔到圖、月底對數亂晒龍？分享一個免登入離線 App（支援繁體中文）
- **正文**：
  > 各位師傅、判頭你好，最近更新咗一款專為小型工程隊同施工負責人做嘅 iPhone / iPad 工具 **「工地掌櫃（Sitekeeper）」**，已經完整支援繁體中文，喺香港 App Store 直接搵到，**毋須註冊帳號、零廣告、純本機離線用**：
  >
  > - **無網都睇到圖則**：支援離線開 PDF、DWG、DXF 圖則，可開關圖層、長按放大鏡度尺算量、圖上打點記整改，唔會改壞原檔（度尺與計算只供現場估算，以正式圖則為準）。
  > - **每張單獨立計數**：合約額、已收款、未收尾數分開清清楚楚，送貨單同單據掃描 OCR 歸檔入材料單，內部收支月報同客戶對帳單分開出，唔驚發錯底價。
  > - **手機即出報價單同點工糧單 PDF**：整理好材料同點工日數，可加一次性公司 Logo 預覽 PDF 再 WhatsApp 畀客或班組。
  > - **資料留喺自己部機**：支援隨時匯出完整 ZIP 備份或用自己私人 iCloud 備份，換機唔怕唔見料。
  >
  > 首次打開可以直接試玩內置「示例工程」試記一筆數，唔使入自己真資料。如果各位師傅試完覺得邊度唔就手、或者想要邊款港式工程表格／功能，歡迎留言話我知！
  > 下載連結：`https://apps.apple.com/app/id6766023111`

---

### 2. 台灣水電／室內裝修／營造工地社團（台式用語自然版）

- **標題／首句**：跑工地免登入、完全離線的 iPhone/iPad 工具：看 CAD 圖、點工算薪水、做報價單一次搞定（已支援繁體中文）
- **正文**：
  > 各位工班前輩、監工和統包夥伴大家好，分享我們為小型工程團隊與現場負責人開發的 iOS／iPadOS 工具 **「工地掌櫃（Sitekeeper）」**，最新版本已補齊繁體中文，免註冊、無廣告、資料全存本機：
  >
  > 1. **工地沒收訊也能看 CAD 圖**：離線預覽 DWG／DXF／PDF，可切換圖層、長按放大鏡捕捉量測距離與角度、計算圖塊數量，也能直接在圖上標記缺失待辦匯出整改單 PDF（量測與算量僅供輔助估算，現場仍以設計圖與規範為準）。
  > 2. **工程款與單據分專案管**：合約金額、累計收款、未收款一目了然；送貨單拍照 OCR 直接記帳匯入材料單；內部收支月報和客戶對帳單分開產生。
  > 3. **點工出勤＋報價單 PDF**：月度點工表清楚區分工天與工時，月底一鍵匯出班組工資結算單 PDF；報價單可加公司 Logo 預覽確認後再傳給業主。
  > 4. **隱私與備份完全自己掌握**：可開啟 Face ID 鎖與螢幕金額遮罩，隨時匯出完整 ZIP 或備份到個人 iCloud。
  >
  > 剛打開可以先用「示例工程」試操作，不用先輸入自己的案場資料。歡迎台灣案場的夥伴試用並直接回饋覺得哪裡還能更貼近現場流程！
  > App Store 下載：`https://apps.apple.com/app/id6766023111`

---

### 3. 港澳台 Threads 短帖（適合配 15 秒 iPad 滑動 CAD 圖實拍短片）

> 做工程成日落到地庫無訊號開唔到 DWG 圖、月底又對唔齊點工同尾數？
> 整咗個 **免登入、零廣告、全離線** 嘅 iPhone／iPad 工具「工地掌櫃」：
> - 離線開 DWG／DXF 圖則＋放大鏡捕捉度尺＋圖上標記整改
> - 拍送貨單 OCR 記帳、內部月報同客戶對帳分開出
> - 點工考勤一鍵出工資單 PDF、報價單可加 Logo 預覽分享
> - 剛補齊繁體中文，資料全部留本機（可匯出 ZIP／私人 iCloud 備份）
>
> 打開即有示例工程試玩，毋須填真實資料：`https://apps.apple.com/app/id6766023111`

---

## 三、海外英文社群發帖稿（Reddit 實操分享風格，克制非硬廣）

> **發帖原則**：先確認各版區 Self-Promotion 規則（如 `r/iPadOS` 週六／App Showcase 帖、`r/Construction` / `r/electricians` 標明 Developer 身分），語氣真誠、主動說明限制（如目前 iOS/iPadOS 優先、本地單機無多人即時雲同步、測量僅作估算），反而最容易獲得高讚與真實反饋。

### 1. `r/iPadOS`（主打 iPad 帶到工地 + 離線 Metal DWG/DXF + 無訂閱）

- **Title**: `I built an offline, no-account iPad & iPhone utility for viewing DWG/DXF plans, site logs, and job costing (Sitekeeper)`
- **Body**:
  > Disclosure: I'm the developer.
  >
  > A lot of small contractors and site leads carry an iPad on site, only to hit dead Wi-Fi in basements or get locked behind pricey monthly seats just to inspect a DWG, log a day's work, or check what a client still owes.
  >
  > I built **Sitekeeper** as an offline-first, no-account, ad-free iOS/iPadOS tool where everything stays on your device (with manual ZIP exports and optional private iCloud backup—no third-party cloud lock-in or tracking):
  >
  > - **Offline Metal CAD & PDF preview**: Open compatible DWG/DXF/PDF files read-only without uploading drawings to a server. Toggle or fade layers, touch-hold magnifier with snap points, measure lengths/angles, count blocks, pin site issues on the plan, and export cropped issue PDFs. *(For field estimation only—originals stay untouched.)*
  > - **iPad split workspace**: Overview KPIs and risk reminders on the left, live project timeline on the right.
  > - **Job costing & client handoff**: Track contracts, payments, receipts (with on-device OCR), monthly crew timesheets/payroll PDFs, and clean client quotes with an optional one-off logo—while keeping internal monthly cost ledgers strictly separate from client statements.
  > - **Built-in sandbox**: Try an in-memory sample job (including a live CAD lighting plan and a reversible sample payment) before entering real data.
  >
  > App Store link: https://apps.apple.com/app/id6766023111
  >
  > Happy to answer technical questions (Rust CAD bridge + Metal renderer + SwiftUI) or hear what field workflows feel clunky on iPad.

---

### 2. `r/Construction` / `r/estimators`（主打「不訂閱、不鎖資料、離線報價與算量」）

- **Title**: `For solo contractors & small crews tired of monthly subscriptions: offline iOS/iPadOS job tracker + read-only DWG viewer/takeoff`
- **Body**:
  > Disclosure: I built this app, so feel free to ask tough questions.
  >
  > Most construction apps are built for 50-person GCs with mandatory cloud accounts and per-seat subscriptions. If you're a small contractor running 2–8 jobs yourself, you usually just need to know:
  > 1. How much each client has paid vs. still owes (without accidentally sending your internal material/labor cost sheet).
  > 2. What receipts and delivery notes belong to which job.
  > 3. Quick offline access to DWG/DXF/PDF drawings on site for layer checks, quick measurements, block counts, and issue markups.
  > 4. Clean PDF quotes, daily logs, and monthly crew pay sheets you can preview before texting or emailing.
  >
  > **Sitekeeper** runs 100% locally on iPhone and iPad with **no account, no ads, and no telemetry**. You can export full ZIP archives anytime or back up to your own private iCloud container. *(Honest limitation: it's single-owner local-first, not real-time multi-user cloud collaboration; CAD tools are read-only preview + estimation helpers, not a replacement for AutoCAD.)*
  >
  > There's an isolated sample project on launch so you can test the quote PDF, payment tracking, and CAD plan in 60 seconds without typing real numbers: https://apps.apple.com/app/id6766023111
  >
  > If you run a small crew, what's the #1 friction point when moving from spreadsheets/text threads to a phone app?

---

## 四、抖音 / 快手 / 视频号高完播补充脚本（5 条，与 `launch.md` 10 条互补）

> 适用场景：`launch.md` 已有 10 条偏记账/对账/报价基础脚本；以下 5 条主打**强视觉冲击的工具钩子**（更适合短视频平台冷启动破圈），每条 20–25 秒。*等国区 App Store 或安卓版上线后集中投放，上架前可用于港澳台 YouTube Shorts / Reels / 小红书视频。*

| 编号与主题 | 前 3 秒痛点钩子（大字+口播） | 中段实操演示（12–15 秒，纯示例数据） | 结尾行动（3 秒） |
| --- | --- | --- | --- |
| **V1 离线 CAD 测距数灯具** | 地下室没信号，手机看 DWG 图纸还要充年费、看广告？ | 直接点开示例照明图：关掉墙体/亮出照明图层 → 长按放大镜精准捕捉两点测距 → 点开图块计数与图层汇总，提示数据全程离线不上传（加注：仅供现场估算） | 拿示例图试测一次距离 |
| **V2 图纸直接打点出整改单** | 班组总说找不到要改哪儿，微信发十张图还是改错位？ | 在 CAD 图纸上直接点位插图钉 → 拍整改前照片并写要求 → 一键生成含「全图位置＋局部放大图」的整改单 PDF 预览 | 下次巡检直接发图钉整改单 |
| **V3 送货单拍照 OCR 入材料单** | 一摞送货单塞包里，月底算材料费根本对不上项目？ | 打开记账点拍照扫描示例送货单 → 自动识别金额与明细行 → 勾选明细直接同步进材料单并挂好票据附件 | 下一张送货单当场扫进项目 |
| **V4 月度点工一键出工资单** | 月底给班组算点工工资，本子翻烂还怕算漏半天？ | 打开月度点工考勤矩阵点选工天/工时 → 切换班组查看已结与未结总额 → 一键预览「班组工资结算单 PDF」 | 用月度考勤表试算一个班组 |
| **V5 现场算量直出采购材料单** | 算完电线线径、地砖或混凝土，还要抄一遍再发材料商？ | 打开工程计算器填入示例尺寸算出估算用量（加注：以规范和图纸为准）→ 点一键批量入材料单 → 生成清晰材料单 PDF 预览 | 算完直接进单少抄一遍 |
