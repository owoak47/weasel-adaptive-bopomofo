# 小狼毫 (Weasel) 個人設定與智慧自適應注音 (`adaptive_bopomofo`)

本倉庫備份並分享個人於 Windows 平台使用之 **Rime / 小狼毫（Weasel 0.17.4 / librime 1.13.1）** 設定檔，以及基於原生注音方案延伸開發的 **「智慧自適應注音（Adaptive Probabilistic Bopomofo）」** Lua 擴充方案。

> **隱私提醒**：本倉庫已透過 `.gitignore` 排除個人輸入學習紀錄（`adaptive_bopomofo_profile.lua`）、個人詞庫（`*.userdb/`）、編譯快取（`build/`）以及本機裝置設定（`installation.yaml`、`user.yaml`），僅包含純設定檔與腳本。

---

## 主要特色

- **智慧自適應注音 (`adaptive_bopomofo`)**（獨立方案，不覆蓋原生 `bopomofo`）：
  - 支援大千式繁體中文注音之相鄰按鍵誤觸機率推估、聲調容錯、按鍵順序顛倒、遺漏與重複按鍵修正。
  - 結合按鍵時間間隔（timing）與靜態／上下文二元語法（bigram）評分，並可於本機持續學習個人按鍵習慣。
  - 按 `Ctrl+Shift+R` 可針對當前輸入切換為「原始按鍵序列（不套用修正）」。
  - 支援 `adaptive_bopomofo.custom.yaml` 彈性調整靈敏度、時間預算與開關參數。
- **小狼毫介面與操作自訂 (`default.custom.yaml` / `weasel.custom.yaml`)**：
  - 採用 `steam` 配色方案。
  - 停用單按 `Shift` / `Ctrl` / `CapsLock` 誤切換中英文。
  - 針對常見開發工具、終端機與創作軟體（VS Code、Cursor、Windows Terminal、PowerShell、Blender、Photoshop、After Effects 等）自動預設英文輸入模式（`ascii_mode: true`）。

---

## 檔案結構

```text
.
├── adaptive_bopomofo.schema.yaml   # 智慧自適應注音主方案定義
├── adaptive_bopomofo.custom.yaml   # 智慧自適應注音個人化可調參數
├── bopomofo.custom.yaml            # 原生注音方案微調（預設中文、傳統漢字）
├── default.custom.yaml             # 全域方案清單與切換鍵設定
├── weasel.custom.yaml              # 小狼毫外觀主題與各程式預設英文設定
└── lua/
    └── adaptive_bopomofo/
        ├── config.lua              # 方案參數讀取與預設值
        ├── corrector.lua           # 誤觸候選生成與機率評分核心
        ├── engine.lua              # Rime Lua processor / translator / filter 整合
        ├── keymap.lua              # 大千注音鍵位座標與相鄰鍵距模型
        ├── phonology.lua           # 注音音節合法性檢查與正規化
        ├── profile.lua             # 本機個人學習檔讀寫（僅存中文詞與混淆統計）
        ├── static_bigram.lua       # 冷啟動靜態繁體中文 Bigram 權重表
        └── utils.lua               # 輔助功能（反查／小工具）
```

---

## 安裝與使用方式

1. 請先安裝 Windows 版 **[小狼毫 (Weasel)](https://rime.im/)**（建議 `0.17.4` 或以上版本，需內建 `librime-lua` 與 `bopomofo` / `terra_pinyin` / `stroke` 預設方案）。
2. **備份**你原本的 Rime 使用者資料夾：`%APPDATA%\Rime`。
3. 將本倉庫中的 `.yaml` 檔案與 `lua/` 資料夾複製到 `%APPDATA%\Rime`。
4. 在工作列右下角小狼毫圖示上按右鍵，點擊 **「重新部署」** 即可生效。
5. 如需調整糾錯積極度，可編輯 `adaptive_bopomofo.custom.yaml` 內的 `auto_promote_margin` 並重新部署。

---

## 源作者與上游致謝 (Credits & Original Authors)

本專案之設定與擴充方案建立於以下優秀的開源專案與原作者成果之上，特此致謝：

- **Rime 中州韻輸入法引擎 & 小狼毫 (Weasel)**
  - 原作者：**佛振 ([@lotem](https://github.com/lotem))** 及 Rime 開發團隊
  - 專案連結：[rime/weasel](https://github.com/rime/weasel) | [rime/librime](https://github.com/rime/librime) | [官方網站 rime.im](https://rime.im/)
- **原生注音方案、地球拼音、五筆畫與八股文詞庫**
  - 原作者：**佛振 ([@lotem](https://github.com/lotem))** 及 Rime 社群貢獻者
  - 專案連結：[rime/rime-bopomofo](https://github.com/rime/rime-bopomofo) | [rime/rime-terra-pinyin](https://github.com/rime/rime-terra-pinyin) | [rime/rime-stroke](https://github.com/rime/rime-stroke) | [rime/rime-essay](https://github.com/rime/rime-essay)
  - 說明：`adaptive_bopomofo.schema.yaml` 係基於佛振之 `bopomofo.schema.yaml` 延伸改作；`static_bigram.lua` 係由 Rime 內建 `essay.txt` 與常見臺灣日常詞彙搭配整理生成。
- **librime-lua（Rime Lua 腳本引擎擴充）**
  - 原作者：**[@hchunhui](https://github.com/hchunhui)** 及貢獻者
  - 專案連結：[hchunhui/librime-lua](https://github.com/hchunhui/librime-lua)
- **OpenCC（開放中文轉換，提供繁簡與臺灣字形轉換）**
  - 原作者：**Carbo Kuo ([@BYVoid](https://github.com/BYVoid))** 及貢獻者
  - 專案連結：[BYVoid/OpenCC](https://github.com/BYVoid/OpenCC)
- **本倉庫設定與 `adaptive_bopomofo` 二次改作／維護**
  - 維護者：**[@owoak47](https://github.com/owoak47)**

---

## 免責聲明 (Disclaimer)

1. **按現狀提供**：本專案為個人使用之 Rime / 小狼毫設定與實驗性 Lua 方案分享，係依「現狀（AS IS）」提供，不附帶任何明示或默示之擔保（包括但不限於適售性、特定用途適用性或無錯誤保證）。
2. **使用風險自負**：在安裝、覆蓋或重新部署本倉庫設定前，請務必自行備份原有的 `%APPDATA%\Rime` 資料夾與個人詞庫。因使用、修改或部署本設定所導致之資料遺失、輸入法異常、系統相容性問題或其他任何直接或間接損害，維護者概不承擔任何責任。
3. **著作權與授權歸屬**：本倉庫不包含小狼毫主程式本體及上游輸入法原版二進位檔案；所有上游引擎、輸入方案、Lua 插件與詞庫之著作權、商標與開源授權條款均歸原開發者與各該專案所有。使用時請同時遵守各上游開源專案之授權規範。
4. **隱私說明**：本方案之個人自學習功能僅於使用者本機儲存資料（`adaptive_bopomofo_profile.lua`），不會主動上傳或回傳任何輸入內容至遠端伺服器；惟使用者若自行將本機 Rime 資料夾推送至公開倉庫時，請務必確認已排除個人詞庫與學習紀錄檔。
