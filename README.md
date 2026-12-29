# Storyteller v3 on the RK3588 NPU

Unofficial English QuartzNet acceleration for [Storyteller](https://gitlab.com/storyteller-platform/storyteller) on the Orange Pi 5 Plus, tested with `v3.0.0-beta.72`. The NPU runs most of the model on full 38-second windows. The CPU handles the audio frontend, final layers, shorter windows, and fallback if the NPU fails.

On a 10h 09m English audiobook, emission generation took 8m 59s and the full read-aloud job took 10m 48s. There was no full-book CPU comparison. On a separate 91-second synthetic fixture, the hybrid path took 1.97s versus 3.48s on stock CPU on the same Pi.

## Pull a verified image

Verified images are published to GitHub Container Registry as `ghcr.io/pricci1/storyteller-rk3588:<version>-rk3588`, for example `v3.0.0-beta.72-rk3588`. The `:latest` tag moves to the newest verified image whenever a candidate passes hardware verification. See [Releases](https://github.com/pricci1/storyteller-rk3588/releases) for the version list and verification notes.

```sh
docker pull ghcr.io/pricci1/storyteller-rk3588:latest
```

Use it in your Storyteller web service in place of building locally, keeping your volumes, secrets, ports and other settings:

```yaml
image: ghcr.io/pricci1/storyteller-rk3588:latest
pull_policy: always
devices:
  - /dev/dri/by-path/platform-fdab0000.npu-card:/dev/dri/card1:rw
```

To update when a new release is verified, run `docker compose pull web && docker compose up -d --wait web` (or let `pull_policy: always` check on the next Compose start). Pin a version tag such as `v3.0.0-beta.72-rk3588` for reproducibility. The model still has to be downloaded once by a stock Storyteller run, as described below; the image contains the converted model, not your books or database.

## Build it on the board

1. In the directory that holds your Storyteller `compose.yaml`, run `git clone https://github.com/pricci1/storyteller-rk3588 rknn`.
2. Use an ARM64 Linux host with a working Rockchip NPU driver, Docker BuildKit, `flock`, and FFmpeg with `flite`. The script expects `/dev/dri/by-path/platform-fdab0000.npu-card` on the host. Adjust the host device path in both `build.sh` and Compose if yours differs; keep `/dev/dri/card1` inside the container.
3. Run an English QuartzNet job on stock Storyteller first so it downloads the model package. The script expects it at `data/ghost-story/models/quartznet15x5-en` relative to your Compose file; adjust `model` in `build.sh` if your data directory differs.
4. Run `bash rknn/build.sh`. It builds from the latest `web-v3.0.0-beta`; pass a tag (`web-v3.0.0-beta.72`) or an ARM64 digest (`sha256:...`) to pin it. The script starts a disposable server, checks its health, and runs a real NPU inference test before tagging the result `storyteller-rk3588:current`.
5. Merge this into your Storyteller web service, keeping its volumes, secrets, ports and other settings. When the service is idle and backed up, redeploy it with Compose.

```yaml
image: storyteller-rk3588:current
pull_policy: never
devices:
  - /dev/dri/by-path/platform-fdab0000.npu-card:/dev/dri/card1:rw
```

In Storyteller, choose local CTC, English QuartzNet, CPU, FP32 and batch size 1. The UI may still say CPU; look for `[rk3588] QuartzNet: encoded 38 s on NPU` in the logs. Cached emissions do not rerun inference.

For upgrades, run `git -C rknn switch main && git -C rknn pull` and the build script again before redeploying. It leaves the working image in place if the build or check fails. When the running container is named `storyteller`, the script keeps its prior image as `storyteller-rk3588:previous`; adjust the name in `build.sh` for other installs. Check database migration compatibility before rolling the image back.

## Hosted candidates

The [Candidate workflow](.github/workflows/candidate.yml) runs daily and on demand (**Actions → Candidate → Run workflow**). When the ARM64 digest behind `web-v3.0.0-beta` has no candidate yet, `ci.sh`:

1. Downloads the model package and checks each file's SHA-256.
2. Converts it on x86_64, where Rockchip's compiler needs no NPU.
3. Builds the ARM64 image from that exact digest.
4. Boots it under emulation, checks its health, and confirms that the patched worker tries the NPU, falls back to CPU, and passes the accuracy check.

A passing run pushes `ghcr.io/pricci1/storyteller-rk3588:candidate-<digest>-<commit>` and opens a "Verify candidate" issue pinned to the pushed image digest. Run the workflow with **force** to rebuild a digest after changing this repository.

**A candidate is not verified.** Hosted runners have no NPU, and the `body.rknn` converted on x86_64 has not yet run on real hardware. The beta.72 results above used a model converted on the Pi. `front.onnx` and `tail.onnx` convert to identical bytes each time; `body.rknn` does not, so it is rebuilt rather than pinned by checksum.

To verify, follow the commands in the issue on an RK3588 and close it as completed once they print `NPU check passed`. Closing it triggers the [Promote workflow](.github/workflows/promote.yml), which retags that exact verified image digest as `<version>-rk3588` and, when it is the newest verified version, `latest`, and publishes a GitHub Release. It refuses to overwrite an existing version tag with a different digest. If an issue was closed before promotion existed or the event was missed, run **Actions → Promote verified candidate → Run workflow** with the issue number. Hardware checks are manual on purpose: do not attach the board to this public repository as a runner.

GitHub turns off scheduled workflows in public repositories after 60 days without repository activity. Re-enable it on the Actions tab if that happens.

## Publishing

Each candidate is pushed to `ghcr.io/pricci1/storyteller-rk3588:candidate-<digest>-<commit>`, and the verification issue pins the exact image digest for `--check` and promotion. The owner chose to publish despite the unresolved terms below. Set the repository variable `PUBLISH_CANDIDATES` to `false` to stop publishing. A new GHCR package inherits access from this public repository. Verify a published image on the board with the digest-pinned `bash rknn/build.sh --check ghcr.io/pricci1/storyteller-rk3588@sha256:...` from the issue.

The right to redistribute parts of the image is not established:

| In the image | Terms found | Open question |
| --- | --- | --- |
| Model files in `/opt/rknn` | Converted from NVIDIA's QuartzNet 15x5. The [NGC model card](https://catalog.ngc.nvidia.com/orgs/nvidia/nemo/models/stt_en_quartznet15x5/-) applies the NGC terms, and [NVIDIA's terms](https://developer.nvidia.com/legal/terms) bar distribution unless a product agreement allows it. | NVIDIA staff [have said](https://github.com/NVIDIA-NeMo/Speech/issues/5037) most NeMo speech models are CC-BY-4.0, but the card does not. Storyteller's copy states no model license. |
| `librknnrt.so` | [RKNN SDK License](https://github.com/airockchip/rknn-toolkit2/blob/master/LICENSE): allows redistributing your own modifications and derivative works, for Rockchip products. | No clause covers redistributing the unmodified library. |
| Storyteller base image | MIT, with GPL-3.0 parts such as `ghost-story`. | Publishing it carries the GPL's source obligations. |

This is not legal advice.
