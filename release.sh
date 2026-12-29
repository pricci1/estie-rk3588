#!/usr/bin/env bash
# Publishes the GitHub Release for a verified candidate using your gh login.
# Usage: bash release.sh <closed-verification-issue-number>
# Requires gh (authenticated with repo and workflow scopes), curl and jq.
set -euo pipefail

repo=pricci1/storyteller-rk3588
issue=${1:?Usage: $0 <closed verification issue number>}

if ! gh auth status >/dev/null 2>&1; then
  echo "Run 'gh auth login' first, or set GH_TOKEN." >&2
  exit 1
fi

data=$(gh api "repos/$repo/issues/$issue")
state=$(jq -r .state <<<"$data")
reason=$(jq -r '.state_reason // empty' <<<"$data")
author=$(jq -r .user.login <<<"$data")
author_type=$(jq -r .user.type <<<"$data")
title=$(jq -r .title <<<"$data")
body=$(jq -r .body <<<"$data")
if [[ $state != closed || $reason != completed || $author != 'github-actions[bot]' || $author_type != Bot ||
      $title != 'Verify candidate for upstream '* ]]; then
  echo "Issue #$issue is not a closed completed verification issue." >&2
  exit 1
fi
short=${title#Verify candidate for upstream }
upstream=$(grep -oE 'sha256:[0-9a-f]{64}' <<<"$body" | head -1 || true)
candidate=$(grep -oE "ghcr\.io/[^ ]+:candidate-[0-9a-f]{12}-[0-9a-f]{7}" <<<"$body" | head -1 || true)
commit=$(grep -oE 'Integration commit: [0-9a-f]{40}' <<<"$body" | awk '{print $3}' || true)
if [[ ! $short =~ ^[0-9a-f]{12}$ || -z $upstream || -z $candidate || -z $commit ||
      ${upstream:7:12} != "$short" || $candidate != *":candidate-${upstream:7:12}-${commit:0:7}" ]]; then
  echo "Could not read a matching digest, candidate image and commit from issue #$issue." >&2
  exit 1
fi

# Find the upstream version tag whose ARM64 manifest is the verified digest.
gitlab_repo=storyteller-platform/storyteller
token=$(curl -fsS "https://gitlab.com/jwt/auth?service=container_registry&scope=repository:$gitlab_repo:pull" | jq -r .token)
url="https://registry.gitlab.com/v2/$gitlab_repo/tags/list?n=1000"
tags=()
while [[ -n $url ]]; do
  headers=$(mktemp)
  page=$(mktemp)
  curl -fsS -D "$headers" -H "Authorization: Bearer $token" "$url" -o "$page"
  while IFS= read -r tag; do tags+=("$tag"); done < <(jq -r '.tags[]?' "$page" | grep -E '^web-v3\.0\.0-beta\.[0-9]+$' || true)
  next=$(grep -i '^link:' "$headers" | grep -oE '<[^>]+>' | tr -d '<>' || true)
  rm -f "$headers" "$page"
  if [[ -n $next ]]; then url="https://registry.gitlab.com$next"; else url=; fi
done
upstream_tag=
for tag in $(printf '%s\n' "${tags[@]}" | sort -Vr); do
  digest=$(curl -fsS -H "Authorization: Bearer $token" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
    "https://registry.gitlab.com/v2/$gitlab_repo/manifests/$tag" |
    jq -r '.manifests[]? | select(.platform.os == "linux" and .platform.architecture == "arm64") | .digest' | head -1)
  if [[ $digest == "$upstream" ]]; then upstream_tag=$tag; break; fi
done
if [[ -z $upstream_tag ]]; then
  echo "No upstream web-v3.0.0-beta tag has ARM64 digest $upstream." >&2
  exit 1
fi
version=${upstream_tag#web-}
release="$version-rk3588"
image="ghcr.io/$repo"
candidate_tag=${candidate##*:}
echo "Verified candidate: $candidate (upstream $upstream_tag, commit $commit)"

tag_digest() {
  local token
  token=$(curl -fsS "https://ghcr.io/token?scope=repository:$repo:pull" | jq -r .token)
  curl -fsS -o /dev/null -D - -H "Authorization: Bearer $token" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
    "https://ghcr.io/v2/$repo/manifests/$1" | tr -d '\r' |
    awk -F': ' 'tolower($1) == "docker-content-digest" { print $2 }'
}
expected=$(tag_digest "$candidate_tag")
release_digest=$(tag_digest "$release" || true)
latest_digest=$(tag_digest latest || true)
if [[ -z $expected || $release_digest != "$expected" || $latest_digest != "$expected" ]]; then
  echo "GHCR tags are not pointing at the verified digest $expected ($release: ${release_digest:-missing}, latest: ${latest_digest:-missing})." >&2
  echo "Run the Promote verified candidate workflow for issue #$issue first." >&2
  exit 1
fi

release_url=$(gh release view "$release" --repo "$repo" --json url --jq .url 2>/dev/null || true)
if [[ -z $release_url ]]; then
  release_url=$(gh release create "$release" --repo "$repo" --target main \
    --title "Storyteller $version on RK3588" --notes-file - <<EOF
Verified RK3588 NPU image for Storyteller \`$upstream_tag\`.

- Pull: \`docker pull $image:$release\`
- Rolling tag: \`$image:latest\` moves to the newest verified image
- Image digest: \`$expected\`
- Upstream Storyteller ARM64 digest: \`$upstream\`
- Integration commit: \`$commit\`
- Verification: #$issue

Use it in Compose in place of building locally:

\`\`\`yaml
image: $image:latest
pull_policy: always
devices:
  - /dev/dri/by-path/platform-fdab0000.npu-card:/dev/dri/card1:rw
\`\`\`

See the README for setup, model settings and licensing notes.
EOF
)
fi
echo "Release: $release_url"

comments=$(gh api --paginate "repos/$repo/issues/$issue/comments" --jq '.[].body')
if ! grep -Fq "$release_url" <<<"$comments"; then
  gh issue comment "$issue" --repo "$repo" \
    --body "Promoted to verified release [$release]($release_url): \`$image:$release\` and \`$image:latest\` now point to digest \`$expected\`."
fi
