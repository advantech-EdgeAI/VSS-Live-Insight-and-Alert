"""Write dev-profile-alerts/user-overrides.env for MIC-743: alert verification (2d_cv) on AGX Thor
with a fully local stack: Nemotron 3.5 Lightning NIM (LLM) + RT-VLM Cosmos3 Nano Reasoner NVFP4 (VLM).
"""
import re

D = "__VSS_HOME__/video-search-and-summarization/deploy/docker"
src = open(f"{D}/developer-profiles/dev-profile-alerts/overrides.env").read()
vlm_path = "ngc:nim/nvidia/cosmos3-nano-reasoner:modelopt-nvfp4-full-quantize-final_format_fix"
sets = {
    "MODE": "2d_cv", "HARDWARE_PROFILE": "AGX-THOR",
    "LLM_DEVICE_ID": "0", "VLM_DEVICE_ID": "0", "RT_VLM_DEVICE_ID": "0",
    # LLM: Thor-default local NIM (stock values from overrides.env, shared GPU)
    "LLM_MODE": "local_shared", "LLM_NAME": "nvidia/nemotron-3.5-lightning-30b-a3b",
    "LLM_NAME_SLUG": "nemotron-3.5-lightning-30b-a3b", "LLM_BASE_URL": "http://vss-llm-nim:8000",
    "LLM_MODEL_TYPE": "nim",
    # VLM: local RT-VLM serving Cosmos3 Nano Reasoner NVFP4 (doc table name/path)
    "VLM_MODE": "local_shared",
    "VLM_NAME": "nim_nvidia_cosmos3-nano-reasoner_modelopt-nvfp4-full-quantize-final_format_fix",
    "VLM_NAME_SLUG": "none", "VLM_BASE_URL": "http://rtvi-vlm:8000", "VLM_MODEL_TYPE": "rtvi",
    "RTVI_VLM_ENDPOINT": "http://rtvi-vlm:8000/v1", "RTVI_VLM_MODEL_TO_USE": "cosmos-reason3",
    "RTVI_VLM_MODEL_PATH": vlm_path,
    # Doc Thor value is 0.35 (BF16). NVFP4 weights are ~4x smaller; 0.25 keeps the edge 20% reserve
    # with the LLM NIM at 0.3 next to it.
    "RTVI_VLLM_GPU_MEMORY_UTILIZATION": "0.25",
    "VSS_APPS_DIR": D, "VSS_DATA_DIR": f"{D}/data-dir", "HOST_IP": "__HOST_IP__",
    "NGC_CLI_API_KEY": "", "NVIDIA_API_KEY": "",
    "PERCEPTION_DOCKERFILE_PREFIX": "EDGE-", "VLM_AS_VERIFIER_CONFIG_FILE_PREFIX": "EDGE-LOCAL-VLM-",
    "VLM_AS_VERIFIER_CONFIG_FILE": "__VSS_HOME__/vss-setup/alerts-verifier-config.yml",
    "ALERT_AGENT_ALWAYS_ON": "false", "COMPOSE_PROFILES": "${COMPOSE_PROFILES_CV}",
    # Show RT-CV bboxes on Alerts-tab clips (stock default false; Search tab already true)
    "NEXT_PUBLIC_ALERTS_TAB_MEDIA_WITH_OBJECTS_BBOX": "true",
}
s = src
for k, v in sets.items():
    pat = re.compile(r"^%s=.*$" % re.escape(k), re.M)
    if pat.search(s):
        s = pat.sub(lambda m, k=k, v=v: f"{k}={v}", s, count=1)
    else:
        s += f"\n{k}={v}\n"
s += ("\n# MIC-743: fully local LLM NIM + RT-VLM Cosmos NVFP4 (Omni vLLM stopped 2026-11-06).\n"
      "# NGC keys are exported from ~/.ngc_api_key at deploy time, never stored here.\n"
      "RT_CV_DEVICE_ID=0\n")
open(f"{D}/developer-profiles/dev-profile-alerts/user-overrides.env", "w").write(s)
print("written")
