# VIOS stream processing with its runtime media packages pre-installed. Same as running the
# container once (VST_INSTALL_ADDITIONAL_PACKAGES=true) and committing it, but built from the
# stock image so no runtime environment leaks into the image. The installer writes its marker
# (/var/lib/vios/additional-packages-installed-*), so the container skips APT at start.
FROM nvcr.io/nvidia/vss-core/vss-vios-streamprocessing:3.3.0
RUN /home/vst/vst_release/tools/user_additional_install.sh && rm -rf /var/lib/apt/lists/* /opt/apt-cache/*
