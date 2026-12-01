# GitHub 路線：官方 VSS 3.3 ＋ 驗證過的啟動指令

從 GitHub 下載官方 VSS 3.3（v3.3.0），再放上在 MIC-741／MIC-743 驗證過的啟動腳本和設定，用指令啟動各功能。需要網路和 NGC key（Advantech org）。

跟離線包的差別：離線包只有 LVS + Insight Alert，不需要 NGC key；這條路可以切換下面五個功能。

## 安裝（新機器，一次）

```bash
git clone https://github.com/advantech-EdgeAI/VSS-Live-Insight-and-Alert.git ~/vss3.3-offline-bundle
cd ~/vss3.3-offline-bundle
sudo bash scripts/host-prereqs.sh          # 跑完登出再登入
NGC_API_KEY=<Advantech org NGC key> ./github-route/setup-github.sh
```

`setup-github.sh` 會：
1. 檢查 L4T R39.2.1、Docker、NVIDIA runtime、gstreamer
2. 從 GitHub clone 官方 VSS 到 `~/video-search-and-summarization`，切到 v3.3.0
3. NGC key 存到 `~/.ngc_api_key_advantech`（600）
4. 啟動腳本放到 `~/vss-setup/`
5. 設定放進 VSS repo：`_builds/`（base、lvs、realtime-alert）、alerts／search 的 `user-overrides.env`、GDINO 門檻改 0.3、建立資料夾
6. 產生 build 的 `resolved.yml`
7. 下載 Cosmos3 Nano Reasoner NVFP4，放進 RT-VLM 的 volume

IP 和家目錄會自動填入。要指定 IP：`HOST_IP=192.168.1.20 NGC_API_KEY=... ./github-route/setup-github.sh`

## 啟動指令

| 功能 | 指令 | 驗證的機器 |
|---|---|---|
| base | `~/vss-setup/vss-up.sh base` | MIC-741 |
| lvs | `~/vss-setup/vss-up.sh lvs` | MIC-741、MIC-743 |
| realtime-alert | `~/vss-setup/vss-up.sh alerts` | MIC-741、MIC-743 |
| alert-verification | `~/vss-setup/deploy-alerts.sh < /dev/null` | MIC-743 |
| search | `~/vss-setup/deploy-search.sh < /dev/null` | MIC-743 |
| 狀態 | `~/vss-setup/vss-up.sh status` | |
| 停止 | `~/vss-setup/vss-up.sh stop`（不刪模型和資料） | |

- 一次只跑一個功能。換功能前先 `~/vss-setup/vss-up.sh stop`。
- 第一次啟動會下載 image 和 LLM（約 1～2 小時），之後約 10 分鐘。
- 重開機後執行同一行指令。
- search 啟動後執行 `docker stop kibana phoenix`，不然記憶體不夠會當機。
- VSS UI：`http://<IP>:7777/`

## 檔案

| 路徑 | 內容 |
|---|---|
| `vss-setup/vss-up.sh` | base／lvs／realtime-alert 的啟動、切換、狀態、停止（MIC-741） |
| `vss-setup/resolve-build.sh` | build 的 `override.env` 改過後重新產生 `resolved.yml` |
| `vss-setup/deploy-alerts.sh`、`compose.alerts-thor.yml`、`alerts-verifier-config.yml` | alert-verification（MIC-743） |
| `vss-setup/deploy-search.sh`、`compose.search-thor.yml`、`search-ingest.sh` | search（MIC-743） |
| `vss-setup/rtcv-switch.sh`、`verdicts.sh` | alert-verification 換 CV 串流、看判定結果 |
| `vss-setup/download-cosmos3-nvfp4.sh`、`install-cosmos3-cache.sh` | Cosmos3 NVFP4 下載和放進 volume |
| `vss-setup/vss-guard.sh` | 記憶體不足或過熱時停掉 LLM |
| `vss-setup/fan-max.sh` | 風扇全速（MIC-741 散熱問題時用，sudo） |
| `vss-setup/write_*_overrides.py` | 當初產生 alerts／search `user-overrides.env` 的腳本（參考用） |
| `overlay/` | 放進 VSS repo 的設定，路徑跟 repo 一樣；IP 和家目錄是佔位符 |

## 不要用

官方的 `dev-profile.sh up`：每次都會先 `down -v` 加 `rm -rf` 資料目錄，模型會被刪掉、重新下載。
