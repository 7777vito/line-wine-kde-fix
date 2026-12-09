# LINE on Linux (Wine / Bottles) — 簽章繞過與視窗陰影穿透修正

在 Kubuntu（KDE Plasma，X11）上用 Bottles + Wine 執行新版 Windows 版 LINE 的完整筆記，包含：

1. 新版 LINE 的「系統檔簽章檢查」繞過方法（自簽憑證，**方法出自他人，見出處**）
2. Emoji 無法顯示的解法（本專案實測）
3. LINE 視窗陰影／邊框穿透的修正程式 `line_strip_fixer`（本專案原創，原始碼見 `line_strip_fixer.c`）
4. KWin 規則、除錯方法與已知限制

> 狀態：以下步驟在作者環境實測有效。標示「未驗證」的部分只是推測或尚未完整測試。

## 測試環境

| 項目 | 內容 |
|---|---|
| 系統 | Kubuntu，KDE Plasma，**X11 工作階段** |
| Bottles | Flatpak 版（`com.usebottles.bottles`） |
| Runner | kron4ek-wine-proton-11.0 系列（作者實測 11.0-2 最穩定） |
| LINE | 26.1.0.3865（參考文章的測試版本） |
| GPU | NVIDIA GeForce RTX 3070（驅動 595），LINE 的 media 需啟用獨立顯卡才正常 |

---

## 一、安裝 LINE：自簽憑證繞過簽章檢查

### 出處與致謝

新版 LINE（26.1.0.3865）會檢查 Windows 系統檔案是否有數位簽章，導致無法在 Wine 正常執行。**此自簽名方法（建立自簽憑證、用 osslsigncode 為 Wine 的 system32 / syswow64 DLL 重新簽章）出自巴哈姆特討論串，作者為 sonyandy123，發表於 2026-08-10**：

- 串名：〈【心得】linux 出專欄啦！！！（23）：自己筆記，新版 LINE 懶人安裝大法〉（電腦應用綜合討論板，bsn=60030）
- 回文連結：<https://forum.gamer.com.tw/Co.php?bsn=60030&sn=2550747>
- 主串連結：<https://forum.gamer.com.tw/C.php?bsn=60030&snA=677146>

本節依該文章的流程以自己的話整理，並加入實測補充。原文圖解請至原文章查看。**本專案第二節之後的內容（Emoji 解法、視窗穿透修正、KWin 規則等）不是該文章作者的內容。**

### 原理

LINE 只檢查 DLL 是否「帶有簽章」，並不驗證憑證是否合法（或在 Wine 下無法正常驗證），因此用自簽憑證幫 Wine 的系統 DLL 簽名即可通過檢查。

### 安全提醒

- 自簽憑證的內容是偽稱 Microsoft，**只應用在 Wine 前綴內的 DLL**，不要安裝到主機的系統信任清單。
- `codesign.key` 是私鑰，請勿上傳到 Git 或分享。

### 步驟

1. 在 Bottles 建立新的 Bottle：Runner 選 `kron4ek-wine-proton-11.0-1-amd64`（或同系列版本），相依套件額外安裝 `cjkfonts`。
2. 瀏覽該 Bottle 的 `C:/` 磁碟，進入 `windows` 資料夾，把這個資料夾的完整路徑記下來（下面稱 `WINDIR_PATH`）。Flatpak 版通常是
   `~/.var/app/com.usebottles.bottles/data/bottles/bottles/<Bottle 名稱>/drive_c/windows`。
3. 安裝 `osslsigncode`：
   - Debian / Ubuntu：`sudo apt install osslsigncode`
   - Fedora：`sudo dnf install osslsigncode`
   - Arch：原文寫 `yay`（AUR 套件），請依你的環境確認
4. 建立工作資料夾：`mkdir wine_cert && cd wine_cert`
5. 建立 `codesign.conf`：

```ini
[req]
prompt = no
default_md = sha256
default_bits = 2048
distinguished_name = dn
x509_extensions = v3_req

[dn]
C = US
ST = Washington
L = Redmond
O = Microsoft Corporation
CN = Microsoft Windows

[v3_req]
subjectAltName = @alt_names

[alt_names]
DNS.1 = microsoft.com
```

6. 產生自簽憑證與金鑰：

```bash
openssl req -x509 -new -nodes -sha256 -utf8 -days 3650 \
  -newkey rsa:2048 -keyout codesign.key -out codesign.crt -config codesign.conf
```

7. 建立 `codesign.sh`，把 `windir` 改成步驟 2 的路徑：

```bash
#!/bin/bash
windir="WINDIR_PATH"
for file in "${windir}/system32"/*.dll "${windir}/syswow64"/*.dll
do
    echo "Signing ${file}"
    osslsigncode sign -certs codesign.crt -key codesign.key -in "${file}" -out "${file}.signed"
    mv "${file}.signed" "${file}" -f
done
```

8. 執行 `bash codesign.sh`，替 Wine 的系統 DLL 簽章。
9. 從官網下載安裝檔 <https://desktop.line-scdn.net/win/new/LineInst.exe>，放到 Bottle 的 `C:/` 後用 Bottle 執行安裝。
10. 安裝完成即可啟動 LINE 並登入。

### 注意

- **不要把舊 Bottle 直接換成更新的開發版 Runner**。作者測試 kron4ek-wine 11.20 對既有前綴會出現 `err:environ:run_wineboot failed to start wineboot 1`，建議換 Runner 時新建 Bottle 並重做簽章與 LINE 安裝。
- 若 Bottle 內的 Wine DLL 被更新（例如更新 Runner），需要重新執行簽章。

---

## 二、Emoji 無法顯示（本專案實測）

> 此節不是上述文章作者的內容，而是本專案作者在排查中找到的解法。

**現象：** LINE 中的 Unicode emoji 顯示為方框或空白。

**無效的做法：** 在系統安裝 `fonts-noto-color-emoji`、執行 `fc-cache` 都沒有改善。推測原因是 Wine 不會自動把 Windows 的 Segoe UI Emoji 對應到系統的 Noto Color Emoji（推測，未驗證）。

**有效的做法：使用 OpenMoji（OpenEmoji）的 TTF 字型。**

1. 下載 OpenMoji 的 TTF 字型檔。
2. 複製到 Bottle 的 `drive_c/windows/Fonts/`。
3. 完整關閉 LINE（包含背景程序）後重新啟動。

> 若仍不顯示，可嘗試在 Wine 登錄檔 `HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion\Fonts` 註冊該字型（未驗證是否必要）。另一種常見做法是放入 Windows 的 `seguiemj.ttf`（Segoe UI Emoji），但該字型有授權限制，不能隨本倉庫散布。

---

## 三、視窗陰影／邊框穿透問題（本專案原創）

### 症狀

- LINE 視窗被其他視窗蓋住時，LINE 的邊框「穿透」顯示在其他視窗上方。
- 隔著別的視窗仍能拖曳 LINE 的邊緣來調整大小。
- 在 Wine 與 WinApps（RDP RemoteApp）都會發生，所以問題在 LINE 本身的視窗結構。

### 根因分析

LINE 是 Qt 程式（視窗類別 `Qt663QWindowIcon`），它用**獨立的透明頂層視窗**畫陰影與縮放邊緣：每個 LINE 視窗周圍各有 8 個，4 條邊（類別 `shadow_side_*`）加 4 個角（`shadow_corner_*`），寬度約 11 像素。

這些視窗的特徵（用 `xprop` 與除錯 log 取得）：

- `WS_POPUP`，無標題，標題為空
- 擴充樣式 `WS_EX_LAYERED | WS_EX_TOOLWINDOW`（`0x00080080`）
- 在 Wine 的 X11 驅動下被建立成 **override-redirect**（KWin 偵測視窗屬性時顯示「視窗未被 KWin 管理」），所以永遠浮在所有視窗上方，KWin 規則也無法套用
- 獨立聊天視窗的陰影還額外帶有 `WS_EX_TOPMOST`（`0x000c0088`），會被設成 `_NET_WM_STATE_ABOVE / STAYS_ON_TOP`，即使轉成受管理仍永遠置頂

Wine 以視窗樣式決定是否交給視窗管理員管理：沒有標題列的 popup 若沒有 `WS_EX_APPWINDOW` 就會是 override-redirect。這與 WineHQ 已知問題同類（owned `WS_EX_TOOLWINDOW` popup 被建成 override-redirect，bug 60191；Codejock 陰影視窗也有類似問題）。

Wine 的 Wayland 驅動沒有這個問題，但作者環境下 LINE 的 media 視窗在 Wayland 驅動下會出現大量異常視窗而無法使用，因此選擇留在 X11。

### 修正：`line_strip_fixer.exe`

這是一個在同一個 Bottle 內執行的小型 Win32 程式，作法與 Fusion 360 Linux 專案的視窗修正相同：對陰影視窗加上 `WS_EX_APPWINDOW` 並用 `SetWindowPos(SWP_FRAMECHANGED)` 讓 Wine 重新評估，使它們轉為受 KWin 管理；若帶有 `WS_EX_TOPMOST` 則一併清除。原始碼見本倉庫的 `line_strip_fixer.c`。

行為：

- 同時用 `SetWinEventHook`（視窗建立／顯示事件）與每 500 ms 的 `EnumWindows` 掃描，LINE 主視窗、聊天視窗、後開的視窗都會處理。
- 只處理符合條件的視窗：`WS_POPUP`、無標題列、`LAYERED + TOOLWINDOW`、標題為空、寬或高 ≤ 32 像素。
- 用 `line.exe` 是否仍在執行判斷結束：LINE 消失 3 秒後自動結束，讓 Wine 能正常關閉；LINE 一直沒出現則等 120 秒後結束。
- 用具名互斥鎖，重複啟動只會有一份。
- 加上 `-d` 參數會把視窗資訊與修補動作寫到 `C:\line_fixer.log`。

> 條件並未限定「只屬於 LINE」，同一個前綴中若有其他程式的視窗符合條件，也會被轉為受管理。

### 編譯

```bash
sudo apt install mingw-w64
x86_64-w64-mingw32-gcc line_strip_fixer.c -o line_strip_fixer.exe -mwindows -luser32
```

把 `line_strip_fixer.exe` 複製到 Bottle 的 `drive_c/`。

### 使用方式（手動啟動）

本專案採用**手動啟動**，方便隨時開關：

1. 在 Bottles 該 Bottle 的「Programs」中，新增 `C:\line_strip_fixer.exe` 作為一個獨立程式項目。
2. 需要時先啟動 LINE，再從 Bottles 手動啟動 `line_strip_fixer`（先啟動修正程式也可以，它會等 LINE 出現）。
3. 關閉 LINE 後，修正程式會在約 3 秒後自動結束；如需強制停止，可在 Bottles 中終止該 Bottle 的程序（或在終端機用該 prefix 的 `wineserver -k`）。

> Bottles 的 pre-run / post-run 腳本在 Flatpak 沙箱內執行，作者測試中沒有成功觸發（沙箱內沒有 `flatpak` 指令，屬推測），所以未採用自動啟動。

### KDE 視窗規則（避免 Alt+Tab 出現一堆小區塊）

陰影視窗轉為受管理後，會出現在 Alt+Tab。到「系統設定 → 視窗管理 → 視窗規則」新增規則：

- 視窗類別（應用程式）：完全符合 `steam_proton`
- 視窗標題：正規表示式 `^\s*$`
- 強制屬性：略過切換器 = 是、略過工作列 = 是、略過頁面程式 = 是

### 驗證

```bash
xwininfo -root -tree | grep steam_proton           # 列出所有 LINE 視窗，陰影視窗約 11 像素寬
xwininfo -id <視窗ID> | grep -i override           # 應顯示 Override Redirect State: no
xprop -id <視窗ID> | grep _NET_WM_STATE            # 不應再有 ABOVE / STAYS_ON_TOP
```

### 除錯

用 `line_strip_fixer.exe -d` 啟動，開啟 LINE、聊天視窗與 media 視窗，查看 Bottle 內 `drive_c/line_fixer.log`：

- 每個新視窗一行，內含類別、標題、樣式、擴充樣式、尺寸、擁有者與 `cand`（是否符合條件）
- `PATCHED` 表示已修補，並顯示擴充樣式前後變化
- 若某視窗 `cand=0` 但仍穿透，從該行判斷是哪個條件不符，再調整程式條件

---

## 已知問題與限制

- **Wayland 驅動下 LINE 的 media 視窗異常**（出現大量輪廓不同的 UI 視窗）。Wine 的 Wayland 驅動對多子視窗與彈出視窗仍有已知缺陷，未來版本可能改善。
- media 在 X11 下需要啟用**獨立顯示卡**才會正常（NVIDIA 環境）。
- 點擊聊天室圖片時預覽視窗曾出現全白，作者環境未留下完整的解法紀錄。
- 修正程式只針對 `line.exe` 的存活決定結束時機；若 LINE 的執行檔名稱改變需要同步調整原始碼。
- `kron4ek-wine` 11.20 在既有前綴上初始化失敗（`run_wineboot` 錯誤），原因未確定。

## 出處與授權

- 自簽名簽章繞過方法：sonyandy123，巴哈姆特討論串（連結見上）。本倉庫僅用自己的文字整理，原文與圖片的著作權屬原作者；公開前建議向原作者確認轉載方式。
- Emoji 解法、視窗穿透分析與 `line_strip_fixer`：本專案作者在排查中取得，非上述文章內容。
- 視窗修正思路參考：Fusion 360 Linux 專案對 `WS_EX_APPWINDOW` 的處理，以及 WineHQ bug 60191 對 owned tool window 的描述。
- 授權請依你的倉庫設定（例如 MIT）自行加入 `LICENSE`。

> LINE 為 LINE Corporation 的商標。本專案與 LINE 公司無關，僅提供在 Linux 上以 Wine 執行的相容性筆記。
