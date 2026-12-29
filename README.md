# Storyteller v3 on the RK3588 NPU

Unofficial NPU acceleration for English audiobook alignment in [Storyteller](https://gitlab.com/storyteller-platform/storyteller). The NPU runs most of QuartzNet on full 38-second windows; the CPU handles the audio frontend, final layers, shorter windows, and fallback.

Tested on an Orange Pi 5 Plus with Storyteller `v3.0.0-beta.72`.

## Getting started

You need an existing Storyteller Docker Compose installation on ARM64 Linux with a working Rockchip NPU driver.

1. Run an English QuartzNet job on stock Storyteller to download the original model.
2. Merge the following into your `web` service, keeping volumes, secrets, ports, and other settings:

   ```yaml
   image: ghcr.io/pricci1/storyteller-rk3588:latest
   pull_policy: always
   devices:
     - /dev/dri/by-path/platform-fdab0000.npu-card:/dev/dri/card1:rw
   ```

   Adjust the host NPU path if necessary; keep `/dev/dri/card1` inside the container.

3. With Storyteller idle and backed up, deploy or update:

   ```sh
   docker compose pull web
   docker compose up -d --wait web
   ```

4. In Storyteller, select **local CTC**, **English QuartzNet**, **CPU**, **FP32**, and **batch size 1**. Run a new read-aloud job and check the logs:

   ```text
   [rk3588] QuartzNet: encoded 38 s on NPU
   ```

   The UI may still show CPU. Cached emissions do not rerun inference.

The `latest` tag tracks the newest hardware-verified image. Pin a version (e.g. `v3.0.0-beta.72-rk3588`) for reproducibility. See [Releases](https://github.com/pricci1/storyteller-rk3588/releases).

## Build locally

Install Docker BuildKit, `flock`, and FFmpeg with `flite` support. From the directory containing your Storyteller `compose.yaml`:

```sh
git clone https://github.com/pricci1/storyteller-rk3588 rknn
bash rknn/build.sh
```

The script expects the downloaded model at `data/ghost-story/models/quartznet15x5-en`. Adjust `model` and the host NPU device path in `build.sh` if needed.

It builds from `web-v3.0.0-beta` by default (or pass a tag such as `web-v3.0.0-beta.72` or an ARM64 digest), checks server health, and tests NPU inference before tagging the verified image.

In the Compose snippet above, change `image` to `storyteller-rk3588:current` and `pull_policy` to `never`, then redeploy with `docker compose up -d --wait web`.

To upgrade:

```sh
git -C rknn switch main
git -C rknn pull
bash rknn/build.sh
```

Redeploy after a successful build. Failed builds leave the working image in place. The script saves the prior image as `storyteller-rk3588:previous` if the running container is named `storyteller`; adjust the name in `build.sh` otherwise. Check database migration compatibility before rolling back.

## Preliminary timings

Using a model converted on the Pi, a single 10h 09m English audiobook took 10m 48s to process in a read-aloud job, including 8m 59s for emission generation. No full-book CPU comparison was performed. A separate 91-second synthetic fixture took 1.97s on the hybrid path versus 3.48s on stock CPU.

These are isolated observations, not representative performance benchmarks.

## Candidate images

The daily/on-demand [Candidate workflow](.github/workflows/candidate.yml) checks model file hashes, converts the model on x86_64, builds against the exact upstream ARM64 digest, and tests server health, CPU fallback, and accuracy under emulation. Passing builds publish a `candidate-<digest>-<commit>` tag and open a digest-pinned **Verify candidate** issue. Use **force** to rebuild an existing candidate.

**Candidates are not hardware-verified.** Follow the issue's digest-pinned `bash rknn/build.sh --check ...` command on an RK3588. Once it prints `NPU check passed`, close the issue as completed.

The [Promote workflow](.github/workflows/promote.yml) tags the exact verified image as `<version>-rk3588` and, if newest, `latest`, and publishes a Release. Existing version tags cannot be overwritten with a different digest. If the event was missed, run promotion manually with the issue number.

Hardware verification is manual. Do not attach the board as a runner to this public repository.
