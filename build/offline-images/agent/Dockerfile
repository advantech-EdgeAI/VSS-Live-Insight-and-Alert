# VSS agent with the proprietary codecs (opencv-python-headless) it downloads from PyPI at
# start when INSTALL_PROPRIETARY_CODECS=true. The image has no shell, so the installed
# directory (with its .installed marker) is copied from a container that already ran it:
#   docker build --build-arg CODECS_FROM=<image with /vss-agent/.codecs> ...
ARG CODECS_FROM=vss-agent-codecs-src
FROM ${CODECS_FROM} AS codecs
FROM nvcr.io/nvidia/vss-core/vss-agent:3.3.0
COPY --from=codecs --chown=1000:1000 /vss-agent/.codecs /vss-agent/.codecs
