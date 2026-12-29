# Storyteller v3 on the RK3588 NPU

Unofficial English QuartzNet acceleration for the Orange Pi 5 Plus, tested with Storyteller `v3.0.0-beta.72`. The NPU runs most of the model on full 38-second windows. The CPU handles the audio frontend, final layers, shorter windows, and fallback if the NPU fails.

On a 10h 09m English audiobook, emission generation took 8m 59s and the full read-aloud job took 10m 48s. There was no full-book CPU comparison. On a separate 91-second synthetic fixture, the hybrid path took 1.97s versus 3.48s on stock CPU on the same Pi.

## Try it on an existing Storyteller install

1. Place these Gist files in an `rknn/` directory beside your Storyteller `compose.yaml`. Include `.dockerignore`.
2. Use an ARM64 Linux host with a working Rockchip NPU driver, Docker BuildKit, `flock`, and FFmpeg with `flite`. The scripts expect `/dev/dri/by-path/platform-fdab0000.npu-card` on the host. Adjust the host device path in both `build.sh` and Compose if yours differs; keep `/dev/dri/card1` inside the container.
3. Run an English QuartzNet job on stock Storyteller first so it downloads the model package. The script expects the cached package at `data/ghost-story/models/quartznet15x5-en` relative to your Compose file; adjust `model` in `build.sh` if your host data directory differs.
4. From the directory containing `compose.yaml`, run `bash rknn/build.sh web-v3.0.0-beta.72`. Omit the tag to build from the latest `web-v3.0.0-beta`. The script starts a disposable server, checks its health and runs a real NPU inference test before tagging the result `storyteller-rk3588:current`.
5. Merge the following into your existing Storyteller web service. Keep its volumes, secrets, ports, and other settings. When the service is idle and backed up, redeploy it with Compose.

```yaml
image: storyteller-rk3588:current
pull_policy: never
devices:
  - /dev/dri/by-path/platform-fdab0000.npu-card:/dev/dri/card1:rw
```

In Storyteller, choose local CTC, English QuartzNet, CPU, FP32 and batch size 1. The UI may still say CPU; look for `[rk3588] QuartzNet: encoded 38 s on NPU` in the logs. Cached emissions do not rerun inference.

For upgrades, rerun the build script before redeploying. It leaves the working image in place if the build or check fails. When the running container is named `storyteller`, the script preserves its prior image as `storyteller-rk3588:previous`; adjust the container name in `build.sh` for other installs. Check database migration compatibility before rolling the image back.
