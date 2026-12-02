# VSS 3.3 on AGX Thor — 離線安裝包 261118

[English](README.md)

在 Jetson AGX Thor 上安裝一套 NVIDIA VSS 3.3，**服務和模型都在這包裡，裝好後不需要網路、也不需要 NGC key 就能啟動**。結構跟 VSS 3.2.1 離線包（`vss-3.2.1-offline-bundle`）一樣。

- **內容**：VSS **LVS profile**（Agent UI 對話、影片報告、長影片摘要、VST）＋ **Alert Bridge** ＋ **Live Insight**（即時描述、RTSP 警報、中日韓翻譯）。build 名稱是 `lvs-insight-offline`，用官方 `vss-build-vision-ai` skill 產生，跟 MIC-741 上驗證過的組合相同。
- **模型（都已打包）**：
  - LLM：Nemotron 3.5 Lightning 30B-A3B NIM，約 20 GB
  - VLM：RT-VLM 上的 Cosmos3 Nano Reasoner NVFP4，約 6.5 GB
  - 翻譯：OPUS 中日韓（跟 261001 同一組）

  在 MIC-741 上拔掉網路線、NGC key 換成假的測試過，LLM 5 分鐘、VLM 3 分鐘就 ready。
- **不含**：search profile（硬碟空間不夠）、alerts profile 的 CV 偵測警報。
- **來源**：Docker Hub [`ispsae/vss-3.3-offline-bundle`](https://hub.docker.com/r/ispsae/vss-3.3-offline-bundle)（公開）和 GHCR [`advantech-edgeai/vss-3.3-offline-bundle`](https://github.com/orgs/advantech-EdgeAI/packages/container/package/vss-3.3-offline-bundle)（公開）。**GHCR 有全部 33 個**；Docker Hub 少了 layer 太大、傳不上去的 6 個（RT-VLM、NIM、VIOS ×3、logstash）。兩邊 tag 相同，`pull.sh` / `install.sh` 先找 Docker Hub、找不到再找 GHCR。tag 是 Harbor 名稱的 `/`、`:` 換成 `-`，對照表在 `images.txt`（33 個 image）。公司內部也可以改從 Harbor `172.17.4.45:5000/vss3.3-offline` 拉：所有指令前面加 `REGISTRY=172.17.4.45:5000/vss3.3-offline`。
- **Live Insight 和翻譯服務是編譯版**：用 Cython 把 Python 編成 `.so`，image 裡沒有 `.py` 原始碼（`compile/`）。
- **來源機器**：MIC-741（L4T R39.2.1），2026-11-18～19 製作。

| 檔案 | 用途 |
|---|---|
| `setup.sh` | **一行安裝**：主機前置 →（用 Harbor 時裝憑證）→ 拉 image → 安裝 → 啟動 |
| `images.txt` | 33 個 image 的對照表：本機名稱 ↔ registry 名稱（模型多一欄：要放進哪個 volume） |
| `pull.sh` | 從 Docker Hub / GHCR（或 Harbor）拉 image，改回本機名稱 |
| `load.sh` | 用檔案安裝時：檢查並匯入 `images.tar` |
| `install.sh` | 還原設定、填入本機路徑和 IP、建立容器、模型放進 volume、設定開機自動啟動 |
| `scripts/host-prereqs.sh` | 主機前置（sudo、需要網路）：Docker 鎖版本、NVIDIA runtime、nvidia-l4t-gstreamer 等 |
| `scripts/vss-ctl.sh` | 啟動／停止／狀態（安裝後在 `~/vss-setup/`） |
| `scripts/download-models.sh` | **備用**：模型 volume 遺失時才用（需要網路和 NGC key） |
| `build/`、`compile/` | 製作新版離線包用（見文末） |
| `github-route/` | **另一條路**：從 GitHub 下載官方 VSS 3.3，用驗證過的指令啟動 base／lvs／realtime-alert／alert-verification／search（見 `github-route/README.md`） |

## 前提

- Jetson AGX Thor，**L4T R39.2.1**：`head -1 /etc/nv_tegra_release`
- 使用者名稱不限，路徑和 IP 會自動填入
- 硬碟可用空間至少 **170 GB**：image 約 110 GB、模型約 27 GB，安裝時還要暫放一個模型 image
- 安裝時要能上網：apt、Docker Hub、ghcr.io（或公司 Harbor `172.17.4.45:5000`）
- **散熱**：滿載時溫度很高，MIC-741 曾經過熱關機。風扇要能全速運轉，出風口不要擋住

## 安裝（一行指令）

```bash
git clone https://github.com/advantech-EdgeAI/VSS-Live-Insight-and-Alert.git ~/vss3.3-offline-bundle
cd ~/vss3.3-offline-bundle && ./setup.sh
# 公司內網改從 Harbor 拉：REGISTRY=172.17.4.45:5000/vss3.3-offline ./setup.sh
```

- 用一般使用者執行，**不要加 sudo**；腳本一開始會問一次 sudo 密碼。
- 大約 1～2 小時，大部分時間在拉 image（約 60 GB）。全部記錄在 `setup.log`。
- 中斷或失敗就重跑 `./setup.sh`，做完的步驟會跳過。
- 要指定 IP：`HOST_IP=192.168.1.20 ./setup.sh`（預設自動偵測）。

`setup.sh` 依序做：

| 步驟 | 內容 |
|---|---|
| 1 | 檢查：Thor、L4T R39.2.1、硬碟空間 |
| 2 | 主機前置 `scripts/host-prereqs.sh`（已經裝好會跳過）。docker 群組不用登出再登入，腳本會自己處理 |
| 3 | 只有用 Harbor 時：Harbor 憑證放進系統信任清單和 `/etc/docker/certs.d`，再重啟 Docker |
| 4 | 拉服務 image（`SKIP_MODELS=1 ./pull.sh`）。Docker Hub、GHCR 和 Harbor 都是 public，不需要 `docker login` |
| 5 | `install.sh`：設定、資料夾、容器；模型一個一個拉下來、放進 volume，然後刪掉 image 省空間 |
| 6 | `vss-ctl.sh start`：依正確順序啟動，最後看到 `== READY` 和網址 |

完成後：
- VSS UI：`http://<IP>:7777/`
- Live Insight：`http://<IP>:8088/`

之後每次開機都會由 `vss-offline.service` 自動啟動。

### 分步驟安裝

想自己一步一步來，可以照 `setup.sh` 的順序手動執行：
```bash
sudo bash scripts/host-prereqs.sh      # 跑完要登出再登入（docker 群組）
# 用 Harbor 時才需要憑證：見 setup.sh 第 3 步
./pull.sh 2>&1 | tee pull.log          # 最後一行要是 failed=0
./install.sh
~/vss-setup/vss-ctl.sh start
```

### 用檔案安裝（完全沒有網路的時候）

把 `build/save.sh` 產生的資料夾（`images.tar`、`SHA256SUMS`、腳本）和 `nvidia-l4t-gstreamer_39.2.1*.deb` 複製到目標機器，然後：
```bash
sudo dpkg -i nvidia-l4t-gstreamer_*.deb
./load.sh
./install.sh
~/vss-setup/vss-ctl.sh start
```
注意：261118 的 `images.tar` 是加入模型前做的，裡面沒有兩個模型 image。

## 日常操作

```bash
~/vss-setup/vss-ctl.sh status   # Kafka、各服務狀態、溫度、記憶體
~/vss-setup/vss-ctl.sh start    # 手動啟動；Kafka 意外停掉時跑這個也會修好
~/vss-setup/vss-ctl.sh stop     # 停止（模型、影片、資料都保留）
```

- **啟動順序很重要**：RT-VLM 要比 Kafka 晚起來，不然它的 Kafka 連線會永久失效，Live Insight 會沒有描述、報告空白。所以 RT-VLM 設成 `restart: "no"`，由 `vss-ctl.sh start` 依序啟動，Live Insight 也會在 Kafka 起來後重啟一次。
- **Kafka 沒有自動重啟**：Docker 自己重啟後（不是整台開機），Kafka 會停著。`vss-ctl.sh status` 的第一行會顯示 `Kafka DOWN`；跑一次 `vss-ctl.sh start` 就會先把 Kafka 帶起來，再重啟失去 Kafka 的 RT-VLM 和 Alert Bridge。
- **保護機制**：`vss-guard.sh` 隨 `vss-ctl.sh start` 常駐。可用記憶體低於 8 GB 或溫度到 100°C 時停掉 LLM；溫度還是 100°C 的話，再停掉 RT-VLM。記錄在 `~/vss-setup/vss-guard.log`。

**不要使用**：
- 官方的 `dev-profile.sh up`：它會先 `down -v`，再 `rm -rf` 資料目錄，模型會被刪掉。
- Live Insight 的 `manage.sh up/restart`：它會從原始碼重新 build，蓋掉編譯版。

## 模擬攝影機（沒有實體攝影機時）

`~/demo-rtsp/mediamtx.yml` 可以把影片循環播放成 RTSP（`rtsp://<IP>:8554/<名稱>`）。影片放在 `~/vss-setup/test-videos/`：
```bash
docker run -d --name demo-rtsp --restart unless-stopped --network host \
  -v ~/demo-rtsp/mediamtx.yml:/mediamtx.yml:ro -v ~/vss-setup/test-videos:/videos:ro \
  bluenviron/mediamtx:1.21.2-ffmpeg
```

## 常見問題

| 症狀 | 原因與處理 |
|---|---|
| Live Insight 沒有描述、報告空白 | RT-VLM 比 Kafka 早啟動，或 Kafka 停了：`~/vss-setup/vss-ctl.sh start` |
| 即時串流沒有產生任何片段，log 有 `gst_buffer_add_meta: assertion` | 主機沒裝 `nvidia-l4t-gstreamer`（版本要跟 L4T 一樣），裝完重啟 `nvidia-cdi-refresh.service` 和 RT-VLM |
| Docker 每 30 秒被停掉一次 | JetPack ISO 的 `nv-install-docker.service` 還在：`sudo systemctl stop nv-install-docker; sudo systemctl disable nv-install-docker` |
| `x509: certificate signed by unknown authority` | Harbor 憑證沒進系統信任清單：重跑 `./setup.sh`（第 3 步會處理） |
| RT-VLM 出現 `PermissionError ... .lock`、Failed to load VLM | Cosmos 快取的擁有者要是 uid 1001（`install.sh` 會保留原本的擁有者） |
| UI 顯示「Sorry, I wasn't able to complete your request」 | Lightning 想太久，超過 agent 用戶端固定的 60 秒逾時，再送一次就好 |
| 串流報告要先「start captioning」 | LVS 的正常流程：串流要先開始描述，之後才能產報告。描述會持續佔用 VLM，溫度會升高 |
| 溫度太高、機器關機 | 一次只做一件事。散熱片可能需要檢查；`vss-guard.log` 有當機前的記錄 |

## 製作新版離線包（build/）

在一台已經驗證可以運作的來源機器上進行（261118 由 MIC-741 製作）：

1. `build/make-images.sh commits`：5 個 `-offline` image。啟動時會上網裝套件的服務（logstash、VST streamprocessing／nvstreamer、vss-agent 的 codecs、sdrc 小工具），在 build 階段先裝好（`build/offline-images/`）。跟 3.2.1 用 `docker commit` 不同，這次從原版 image 重建，image 裡不會帶到執行時的環境變數（例如 IP）。
2. `build/make-images.sh compile`：Live Insight 和翻譯服務的編譯版（需要網路下載 gcc 和 Cython）
3. `build/make-images.sh config`：設定 image。排除 `.git` 和測試資料，路徑、IP、NGC key 換成佔位符
4. 更新 `images.txt` 的版本，跑 `build/audit.sh` 檢查 image 有沒有金鑰；`docker login 172.17.4.45:5000` 後跑 `build/push.sh`（或用 `build/save.sh <資料夾>` 存成 tar 檔）；再 `docker login`（Docker Hub）後跑 `build/push-dockerhub.sh`，從 Harbor 直接複製到 Docker Hub（需要 `crane`），`VER`、`DST` 換成新版。從公司網路連 Docker Hub 每條連線只有約 150 KB/s，大 layer 常傳到一半斷掉：大的服務 image 改用 `DST=ghcr.io/advantech-edgeai/vss-3.3-offline-bundle build/push-dockerhub.sh <名稱>` 推 GHCR（`gh auth refresh -s write:packages` 後 `gh auth token | crane auth login ghcr.io -u <帳號> --password-stdin`，第一次推完要到 GitHub 把 package 設成 Public）；模型用 `build/split-model-layer.py` 切成 400 MB 的 layer，再用 `build/push-layers` 推
5. 模型：`build/push-volume.sh <volume> <repo> <tag>` 把模型 volume 直接串流上傳成 image（alpine ＋ `/model`），不在本機多存一份。用 `docker commit` 要多兩倍模型大小的硬碟空間，MIC-741 不夠
6. 在乾淨的 Thor 上照這份 README 從頭安裝驗證，通過後在 GitHub 打新版的 tag（例如 `v3.3-261118`）並發 release

不要整台 `docker commit`：Jetson 的 NVIDIA runtime 會把主機的驅動程式庫注入容器，commit 會把它們一起存進 image。
