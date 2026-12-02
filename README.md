# VSS Live Insight and Alert

[繁體中文](README.zh-TW.md)

VSS Live Insight and Alert is an Advantech web application built on **NVIDIA VSS 3.3**. It analyzes live RTSP streams and uploaded videos with a vision language model (VLM), shows a description for each video segment, and raises real-time alerts on the events you describe.

It is delivered as an **offline bundle** (261118) together with **VSS 3.3 — Jetson AGX Thor** (**LVS (Long Video Summarization)** profile with Alert Bridge) and local models. The installation downloads everything once; after that, the whole stack runs without an internet connection and without an NGC API key. The two applications work as a pair:

| Feature | VSS Live Insight & Alert | VSS 3.3 (LVS) |
| --- | --- | --- |
| **Main Focus** | Real-time monitoring | Deep analysis |
| **User Interface** | Developed by Advantech | NVIDIA VSS native |
| **Video Input** | Live streams & uploaded videos | Live streams & uploaded videos |
| **Output** | Instant alerts & clip notes | Chat, full reports (PDF) & long-video summaries |

![](./images/segments.png)

> Looking for the previous version (VSS 3.2.1, bundle 261001)? See the [`v3.2.1-261001` release](https://github.com/advantech-EdgeAI/VSS-Live-Insight-and-Alert/releases/tag/v3.2.1-261001).

## Key Features

* **Live Stream Analysis**: Analyzes live RTSP streams and shows a live preview in the browser through WebRTC.
* **Video File Analysis**: Upload a video file and analyze it segment by segment.
* **Segment Descriptions**: Shows each video segment together with its VLM description.
* **Real-Time Alerts**: Shows a pop-up window when the VLM detects an event you describe.
* **Caption Translation**: Translates English descriptions into Traditional Chinese, Japanese, and Korean.
* **VSS Agent and Reports**: Ask questions about a video, get long-video summaries, and generate reports with snapshots in the VSS UI.
* **Offline Operation**: All container images and models are installed locally, and the whole stack starts automatically at boot without an internet connection.

![](./images/alert.png)

## What Is Included

| Part | Details |
| --- | --- |
| VSS 3.3 | LVS profile (VSS Agent + UI, long-video summarization, VST) + Alert Bridge |
| Live Insight | Web application + translation service (Python compiled with Cython, no source in the images) |
| LLM | NVIDIA Nemotron 3.5 Lightning 30B-A3B (NIM), about 20 GB |
| VLM | NVIDIA Cosmos3 Nano Reasoner NVFP4 on RT-VLM, about 6.5 GB |
| Translation | OPUS-MT English → Chinese / Japanese / Korean (CTranslate2 int8) |

All images are on the GitHub Container Registry: [`advantech-edgeai/vss-3.3-offline-bundle`](https://github.com/orgs/advantech-EdgeAI/packages/container/package/vss-3.3-offline-bundle). Most are also on Docker Hub: [`ispsae/vss-3.3-offline-bundle`](https://hub.docker.com/r/ispsae/vss-3.3-offline-bundle), with the same tags (a few with very large layers, such as RT-VLM and the LLM NIM, are on GHCR only). The scripts try Docker Hub first, then GHCR. `images.txt` lists each image and its tag.

Not included: the VSS search profile and the CV-based alerts of the alerts profile. To run those from the official VSS 3.3 repository instead (needs an NGC API key), see [`github-route/`](github-route/README.md).

## Installation Guide

### Prerequisites

**Hardware and OS**

* Jetson AGX Thor (tested on Advantech MIC-741) with JetPack 7.2, **Jetson Linux R39.2.1**.
* At least **170 GB** of free disk space (images about 110 GB, models about 27 GB, plus one model image while it is copied).
* Good cooling: the device runs hot under full load. Make sure the fan runs at full speed and the air outlet is not blocked.

**Network (installation only)**

* Access to GitHub, the Ubuntu and Docker apt repositories, Docker Hub, and `ghcr.io`.

### 1. Check the Host

Confirm that the system is Jetson Linux R39.2.1:

```bash
head -1 /etc/nv_tegra_release
```

### 2. Get the Installation Scripts

```bash
git clone https://github.com/advantech-EdgeAI/VSS-Live-Insight-and-Alert.git ~/vss3.3-offline-bundle
cd ~/vss3.3-offline-bundle
```

### 3. Install (One Command)

Run it as the normal user that will run VSS, **not** with `sudo`. It asks for the `sudo` password once.

```bash
./setup.sh
```

`setup.sh` runs these steps and logs everything to `setup.log`:

| Step | What it does |
| --- | --- |
| 1 | Checks: aarch64, Jetson Linux R39.2.1, free disk space |
| 2 | Host prerequisites (`scripts/host-prereqs.sh`): Docker (pinned version), NVIDIA container runtime, `nvidia-l4t-gstreamer`. Skipped if already done. |
| 3 | Registry certificate (only when pulling from a private registry) |
| 4 | Pulls the service images from Docker Hub or GHCR (`pull.sh`) |
| 5 | `install.sh`: restores the configuration, fills in the paths and IP, creates the containers, pulls each model image and copies it into its volume, and sets up the boot service `vss-offline.service` |
| 6 | Starts everything in order (`vss-ctl.sh start`) and prints `== READY` with the URLs |

It takes about 1 to 2 hours, most of it downloading. If it stops or fails, run `./setup.sh` again; finished steps are skipped. To use a specific IP for the UI URLs, run `HOST_IP=192.168.1.20 ./setup.sh` (default: detected).

After this step, no internet connection is needed.

<details>
<summary>Step by step instead of <code>setup.sh</code></summary>

```bash
sudo bash scripts/host-prereqs.sh      # then log out and in again (docker group)
./pull.sh 2>&1 | tee pull.log          # the last line must be failed=0
./install.sh
~/vss-setup/vss-ctl.sh start
```

</details>

## Usage / Quick Start

### 1. Start the Application

All services start automatically at boot through `vss-offline.service`. No manual step is needed. The LLM is ready about 5 minutes and the VLM about 3 minutes after the start. Check the status:

```bash
~/vss-setup/vss-ctl.sh status
```

### 2. Open the Web UI

* **Live Insight (this application)**: `http://<IP>:8088/`
* **VSS UI (agent chat, reports)**: `http://<IP>:7777/`

### 3. Analyze a Video or Stream

* **Video file** — upload a video in the application and start the analysis.
* **Live stream** — add a camera with its RTSP URL.

Before you start, set the chunk duration, frame count, prompt, alert rules, and translation language in the UI. Each video segment then appears with its description, and matching events show up as alert pop-ups.

### 4. Manage the Application

These commands do not need an internet connection:

```bash
~/vss-setup/vss-ctl.sh status   # Kafka, every service, temperature, memory
~/vss-setup/vss-ctl.sh start    # start in the right order (also repairs a stopped Kafka)
~/vss-setup/vss-ctl.sh stop     # stop everything (models, videos and data are kept)
```

* `vss-guard.sh` runs with `vss-ctl.sh start`. It stops the LLM when free memory drops below 8 GB or the temperature reaches 100 °C, and then the VLM if the temperature stays at 100 °C. See `~/vss-setup/vss-guard.log`.
* Do **not** use the official `dev-profile.sh up` (it runs `down -v` and deletes the model data) or Live Insight's `manage.sh up/restart` (it rebuilds from source).

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| Live Insight shows no descriptions, or a VSS report is empty | RT-VLM started before Kafka, or Kafka stopped: run `~/vss-setup/vss-ctl.sh start` |
| A live stream produces no segments, and the log shows `gst_buffer_add_meta: assertion` | `nvidia-l4t-gstreamer` (same version as Jetson Linux) is missing on the host. Install it, then restart `nvidia-cdi-refresh.service` and RT-VLM. |
| Docker is stopped every 30 seconds | The JetPack image's `nv-install-docker.service` is still enabled: `sudo systemctl disable --now nv-install-docker` |
| RT-VLM fails with `PermissionError ... .lock` | The Cosmos model cache must be owned by uid 1001 (`install.sh` keeps the original owner). |
| The VSS UI shows "Sorry, I wasn't able to complete your request" | The LLM took longer than the agent's fixed 60-second timeout. Send the request again. |
| The device overheats or shuts down | Run one task at a time and check the cooling. `vss-guard.log` has the records from before the shutdown. |

## Building a New Bundle

See the last section of [README.zh-TW.md](README.zh-TW.md) and `build/`. New versions are published as new Docker Hub / GHCR tags and a new GitHub release.
