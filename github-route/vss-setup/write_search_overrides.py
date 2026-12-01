"""Write dev-profile-search/user-overrides.env for MIC-743 (AGX Thor), fully local on the board:
Nemotron 3.5 Lightning NIM (LLM) + RT-VLM Cosmos3 Nano Reasoner NVFP4 (critic VLM) + RT-CV + RT-Embed.
dev-profile.sh forces remote LLM/VLM for search on AGX-THOR; per Jordan everything stays on MIC,
so this keeps the profile's own in-compose local services instead (skill env-level flow).
"""
import re, sys

D = "__VSS_HOME__/video-search-and-summarization/deploy/docker"
HOST_IP = sys.argv[1] if len(sys.argv) > 1 else "__HOST_IP__"
src = open(f"{D}/developer-profiles/dev-profile-search/overrides.env").read()
sets = {
    "HARDWARE_PROFILE": "AGX-THOR",
    # single unified-memory GPU: everything on device 0
    "LLM_DEVICE_ID": "0", "VLM_DEVICE_ID": "0", "RT_VLM_DEVICE_ID": "0",
    "LLM_MODE": "local_shared", "LLM_NAME": "nvidia/nemotron-3.5-lightning-30b-a3b",
    "LLM_NAME_SLUG": "nemotron-3.5-lightning-30b-a3b", "LLM_BASE_URL": "http://vss-llm-nim:8000",
    "LLM_MODEL_TYPE": "nim",
    # critic VLM: local RT-VLM, NVFP4 checkpoint already in vss_rtvi-ngc-model-cache (stock: FP8)
    "VLM_MODE": "local_shared",
    "VLM_NAME": "nim_nvidia_cosmos3-nano-reasoner_modelopt-nvfp4-full-quantize-final_format_fix",
    "VLM_NAME_SLUG": "none", "VLM_BASE_URL": "http://rtvi-vlm:8000", "VLM_MODEL_TYPE": "rtvi",
    "RTVI_VLM_MODEL_TO_USE": "cosmos-reason3",
    "RTVI_VLM_MODEL_PATH": "ngc:nim/nvidia/cosmos3-nano-reasoner:modelopt-nvfp4-full-quantize-final_format_fix",
    # stock search 0.4. 0.25 + LLM 0.3 + RT-CV + RT-Embed hung the box (117/122 GB, 2026-11-16) -> 0.15.
    "RTVI_VLLM_GPU_MEMORY_UTILIZATION": "0.15",
    "VSS_APPS_DIR": D, "VSS_DATA_DIR": f"{D}/data-dir", "HOST_IP": HOST_IP,
    "NGC_CLI_API_KEY": "", "NVIDIA_API_KEY": "",
}
s = src
for k, v in sets.items():
    pat = re.compile(r"^%s=.*$" % re.escape(k), re.M)
    if pat.search(s):
        s = pat.sub(lambda m, k=k, v=v: f"{k}={v}", s, count=1)
    else:
        s += f"\n{k}={v}\n"
s += ("\n# MIC-743 (AGX Thor) search, fully local. .env defaults are multi-GPU; pin to GPU 0.\n"
      "# NGC keys are exported from ~/.ngc_api_key_advantech at deploy time, never stored here.\n"
      "RT_CV_DEVICE_ID=0\nRT_EMBED_DEVICE_ID=0\nRESERVED_DEVICE_IDS=''\nFIXED_SHARED_DEVICE_IDS='0'\n"
      "# skill search.md: NUM_STREAMS=8 on Thor/GB10 (stock .env 16)\nNUM_STREAMS=8\n")
open(f"{D}/developer-profiles/dev-profile-search/user-overrides.env", "w").write(s)
print("written", HOST_IP)
