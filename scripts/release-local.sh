#!/usr/bin/env bash
# Owner-operated Linux release entry point. Never run signing in CI.
set +x
set -euo pipefail
umask 077

usage() {
  echo 'usage: release-local.sh prepare TAG SOURCE_SHA RUN_ID WORK_DIR' >&2
  echo '       release-local.sh sign TAG SOURCE_SHA RUN_ID WORK_DIR PRIVATE_KEY_FILE' >&2
  echo '       release-local.sh publish TAG SOURCE_SHA RUN_ID WORK_DIR NOTES_FILE' >&2
  exit 2
}
fail() { echo "$*" >&2; exit 1; }
[[ $# -ge 5 && $# -le 6 ]] || usage
operation=$1 tag=$2 source_sha=$3 run_id=$4
work=$(realpath -m -- "$5")
extra=${6:-}
repo=AI4SAI/ssh-mountmate
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || fail 'Use an explicit SemVer tag'
[[ $source_sha =~ ^[0-9a-f]{40}$ && $run_id =~ ^[0-9]+$ ]] || fail 'Use a full source SHA and exact workflow run ID'
[[ -z ${CI:-} && -z ${GITHUB_ACTIONS:-} ]] || fail 'This entry point must run on the owner machine, outside CI'
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$root"
[[ $(git rev-parse HEAD) == "$source_sha" ]] || fail 'Check out the exact reviewed source SHA first'
git diff --quiet HEAD -- || fail 'Tracked source has local changes'
[[ $(sed -n 's/^version = "\([^"]*\)"/\1/p' Cargo.toml | head -n1) == "${tag#v}" ]] || fail 'Tag and source version differ'
[[ $work != "$root" && $work != "$root/"* ]] || fail 'Use a staging directory outside the source checkout'
keys="$root/distribution/update-public-keys.json"
key_id=$(jq -er '.keys[0].key_id' "$keys")
fingerprint=$(jq -er '.keys[0].public_key' "$keys" | openssl base64 -d -A | sha256sum | cut -d' ' -f1)
assets="$work/assets"
verifier="$work/verifier/update-signing"
manifest="$assets/SSHMountMate-update-manifest-v1.json"
signature="$assets/SSHMountMate-update-manifest-v1.sig"
channel=stable
[[ $tag != *-* ]] || channel=prerelease

check_run() {
  gh api "repos/$repo/actions/runs/$run_id" > "$work/run.json"
  jq -e --arg sha "$source_sha" --arg repo "$repo" '
    .head_sha == $sha and .repository.full_name == $repo and .head_repository.full_name == $repo
    and .path == ".github/workflows/release.yml" and .status == "completed" and .conclusion == "success"
    and (.event == "push" or .event == "workflow_dispatch")' "$work/run.json" >/dev/null
  gh api --paginate --slurp "repos/$repo/actions/runs/$run_id/jobs?per_page=100" > "$work/jobs.json"
  jq -e '[.[].jobs[]] as $jobs |
    ([$jobs[] | select(.name == "quality" and .conclusion == "success")] | length == 1) and
    ([$jobs[] | select(.name == "release-set" and .conclusion == "success")] | length == 1) and
    ([$jobs[] | select((.name | startswith("build (")) and .conclusion == "success")] | length == 4) and
    (["x64", "arm64"] as $arches |
      [($arches[] | "linux / Build Linux \(.) on Ubuntu 20.04"),
       (["20.04", "22.04", "24.04", "26.04"][] as $ubuntu | $arches[] |
         "linux / Ubuntu \($ubuntu) / \(.) runtime")] as $required |
      all($required[]; . as $name |
        ([$jobs[] | select(.name == $name and .conclusion == "success")] | length == 1)))
  ' "$work/jobs.json" >/dev/null
}

check_candidate() {
  check_run
  jq -e --arg repo "$repo" --arg sha "$source_sha" --arg version "${tag#v}" \
    --arg run "$run_id" --arg attempt "$(jq -r '.run_attempt' "$work/run.json")" \
    --arg key "$key_id" --arg fingerprint "$fingerprint" '
    .repository == $repo and .source_sha == $sha and .version == $version
    and .run_id == $run and .run_attempt == $attempt and .key_id == $key
    and .public_key_sha256 == $fingerprint' "$assets/candidate.json" >/dev/null
  (cd "$work/verifier" && sha256sum --check update-signing.sha256)
  (
    cd "$assets"
    [[ $(find . -maxdepth 1 -name 'SSHMountMate-*.zip' | wc -l) -eq 6 ]]
    sha256sum SSHMountMate-*.zip "SSHMountMate-$tag-amd64.exe" "SSHMountMate-$tag-arm64.exe" \
      | LC_ALL=C sort > "$work/recomputed-candidate-sums.txt"
    LC_ALL=C sort "$work/candidate-SHA256SUMS.txt" > "$work/expected-candidate-sums.txt"
    cmp "$work/recomputed-candidate-sums.txt" "$work/expected-candidate-sums.txt"
    for arch in x64 arm64; do
      suffix=$arch
      [[ $arch != x64 ]] || suffix=amd64
      zipped=$(unzip -p "SSHMountMate-windows-$arch.zip" SSHMountMate.exe | sha256sum | cut -d' ' -f1)
      direct=$(sha256sum "SSHMountMate-$tag-$suffix.exe" | cut -d' ' -f1)
      [[ $zipped == "$direct" ]] || fail 'Direct Windows download differs from the canonical signed ZIP'
    done
  )
}

download_artifact() {
  local name=$1 destination=$2 id digest archive entry
  [[ $(jq --arg name "$name" '[.[].artifacts[] | select(.name == $name and .expired == false)] | length' "$work/artifacts.json") == 1 ]]
  id=$(jq -r --arg name "$name" '.[].artifacts[] | select(.name == $name) | .id' "$work/artifacts.json")
  digest=$(jq -r --arg name "$name" '.[].artifacts[] | select(.name == $name) | .digest' "$work/artifacts.json")
  [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail 'Artifact has no GitHub SHA-256 digest'
  archive="$work/$name.artifact.zip"
  gh api "repos/$repo/actions/artifacts/$id/zip" > "$archive"
  [[ $(sha256sum "$archive" | cut -d' ' -f1) == "${digest#sha256:}" ]] || fail 'Artifact archive digest mismatch'
  # The uploaded artifacts have only flat, explicitly allowed filenames.
  while IFS= read -r entry; do
    case "$name:$entry" in
      SSHMountMate-release-verifier:update-signing|SSHMountMate-release-verifier:update-signing.sha256) ;;
      SSHMountMate-release-set:SHA256SUMS.txt|SSHMountMate-release-set:candidate.json) ;;
      SSHMountMate-release-set:SSHMountMate-linux-x64.zip|SSHMountMate-release-set:SSHMountMate-linux-arm64.zip) ;;
      SSHMountMate-release-set:SSHMountMate-macos-x64.zip|SSHMountMate-release-set:SSHMountMate-macos-arm64.zip) ;;
      SSHMountMate-release-set:SSHMountMate-windows-x64.zip|SSHMountMate-release-set:SSHMountMate-windows-arm64.zip) ;;
      "SSHMountMate-release-set:SSHMountMate-$tag-amd64.exe"|"SSHMountMate-release-set:SSHMountMate-$tag-arm64.exe") ;;
      *) fail "Unexpected artifact entry: $entry" ;;
    esac
  done < <(unzip -Z -1 "$archive")
  mkdir "$destination"
  unzip -q -n "$archive" -d "$destination"
}

case "$operation" in
  prepare)
    [[ $# -eq 5 && ! -e $work ]] || fail 'Prepare requires a new staging directory'
    mkdir -p "$work"
    check_run
    gh api --paginate --slurp "repos/$repo/actions/runs/$run_id/artifacts?per_page=100" > "$work/artifacts.json"
    download_artifact SSHMountMate-release-set "$assets"
    download_artifact SSHMountMate-release-verifier "$work/verifier"
    chmod 700 "$verifier"
    cp "$assets/SHA256SUMS.txt" "$work/candidate-SHA256SUMS.txt"
    check_candidate
    for package in "$assets"/*.zip; do unzip -tq "$package"; done
    echo "Prepared $tag from $source_sha, run $run_id; public key SHA-256 $fingerprint"
    ;;
  sign)
    [[ $# -eq 6 && -f $extra && ! -L $extra ]] || usage
    check_candidate
    private=$(realpath -- "$extra")
    private_directory=$(dirname -- "$private")
    [[ $(stat -c %a "$private") == 600 && $(stat -c %a "$private_directory") == 700 ]] || fail 'Require private file 0600 and directory 0700'
    [[ $(stat -c %u "$private") == "$(id -u)" && $(stat -c %u "$private_directory") == "$(id -u)" ]] || fail 'The local owner must own the signing identity'
    [[ $private != /tmp/* && $private != "$root/"* && $private != "$work/"* ]] || fail 'Private key must be in persistent owner storage'
    if env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$private_directory" rev-parse --git-dir >/dev/null 2>&1; then
      fail 'Private key must be outside every Git repository'
    fi
    actual=$(openssl base64 -d -A < "$private" | openssl pkey -inform DER -pubout -outform DER \
      | tail -c 32 | sha256sum | cut -d' ' -f1)
    [[ $actual == "$fingerprint" ]] || fail 'Private key does not match the reviewed public trust root'
    [[ ! -e $manifest && ! -e $signature ]] || fail 'Refusing to overwrite an existing local signed manifest'
    "$verifier" manifest "$assets" "${tag#v}" "$channel" "$key_id" "$manifest"
    # Only OpenSSL receives the key, via an anonymous pipe. The CI verifier never does.
    openssl base64 -d -A < "$private" \
      | openssl pkeyutl -sign -rawin -inkey /dev/stdin -keyform DER -in "$manifest" \
      | openssl base64 -A > "$signature"
    "$verifier" verify-local "$manifest" "$signature" "$keys" "$assets"
    cp "$keys" "$assets/update-public-keys.json"
    cp "$assets/candidate.json" "$assets/BUILD-PROVENANCE.json"
    (cd "$assets" && sha256sum SSHMountMate-*.zip SSHMountMate-v*.exe \
      SSHMountMate-update-manifest-v1.json SSHMountMate-update-manifest-v1.sig \
      update-public-keys.json BUILD-PROVENANCE.json > SHA256SUMS.txt)
    echo "Signed $tag locally; no key was sent to CI or GitHub"
    ;;
  publish)
    [[ $# -eq 6 && -s $extra ]] || usage
    notes=$(realpath -- "$extra")
    check_candidate
    "$verifier" verify-local "$manifest" "$signature" "$keys" "$assets"
    (cd "$assets" && sha256sum --check SHA256SUMS.txt)
    gh api --paginate --slurp "repos/$repo/releases?per_page=100" > "$work/releases-before.json"
    jq -e --arg tag "$tag" '[.[][] | select(.tag_name == $tag)] | length == 0' "$work/releases-before.json" >/dev/null \
      || fail 'Release already exists; inspect it without replacing assets'
    gh api "repos/$repo/git/matching-refs/tags/$tag" > "$work/tags-before.json"
    count=$(jq --arg ref "refs/tags/$tag" '[.[] | select(.ref == $ref)] | length' "$work/tags-before.json")
    if [[ $count == 0 ]]; then
      gh api -X POST "repos/$repo/git/refs" -f "ref=refs/tags/$tag" -f "sha=$source_sha" > "$work/tag-created.json"
    else
      # This entry point creates lightweight tags; inspect annotated/existing mismatches manually.
      jq -e --arg ref "refs/tags/$tag" --arg sha "$source_sha" \
        '[.[] | select(.ref == $ref)] | length == 1 and .[0].object.type == "commit" and .[0].object.sha == $sha' \
        "$work/tags-before.json" >/dev/null || fail 'Existing tag does not identify this exact source'
    fi
    release_files=("$assets"/*.zip "$assets"/*.exe "$manifest" "$signature" "$assets/SHA256SUMS.txt" \
      "$assets/update-public-keys.json" "$assets/BUILD-PROVENANCE.json")
    prerelease=false
    [[ $channel != prerelease ]] || prerelease=true
    gh release create "$tag" "${release_files[@]}" --repo "$repo" --verify-tag --draft \
      --prerelease="$prerelease" --title "AI4SAI SSH MountMate $tag" --notes-file "$notes"
    gh release view "$tag" --repo "$repo" --json apiUrl --jq '.apiUrl | split("/")[-1]' > "$work/release-id.txt"
    release_id=$(cat "$work/release-id.txt")
    published=false
    rollback() {
      if [[ $published == true ]]; then
        gh api -X PATCH "repos/$repo/releases/$release_id" -F draft=true >/dev/null || true
      fi
      echo 'Publication verification failed; inspect the retained draft and local evidence before recovery.' >&2
    }
    trap rollback ERR
    gh api "repos/$repo/releases/$release_id" > "$work/draft.json"
    jq --arg base "https://github.com/$repo/releases/download/$tag/" \
      '.assets |= map(.browser_download_url = ($base + .name))' "$work/draft.json" > "$work/expected-public.json"
    "$verifier" verify-published "$manifest" "$signature" "$keys" "$work/expected-public.json"
    published=true
    gh api -X PATCH "repos/$repo/releases/$release_id" -F draft=false -F prerelease="$prerelease" > "$work/published.json"
    verified=false
    for attempt in {1..10}; do
      gh api "repos/$repo/releases/$release_id" > "$work/published.json"
      if "$verifier" verify-published "$manifest" "$signature" "$keys" "$work/published.json"; then
        verified=true
        break
      fi
      sleep 2
    done
    [[ $verified == true ]]
    mkdir "$work/public-download"
    for file in "${release_files[@]}"; do
      name=$(basename -- "$file")
      curl --fail --location --retry 3 --silent --show-error \
        "https://github.com/$repo/releases/download/$tag/$name" -o "$work/public-download/$name"
      cmp "$file" "$work/public-download/$name"
    done
    (cd "$work/public-download" && sha256sum --check SHA256SUMS.txt)
    "$verifier" verify-local "$work/public-download/SSHMountMate-update-manifest-v1.json" \
      "$work/public-download/SSHMountMate-update-manifest-v1.sig" "$keys" "$work/public-download"
    env -u GITHUB_TOKEN -u GH_TOKEN "$verifier" check-update "${tag#v}"
    gh api "repos/$repo/git/ref/tags/$tag" --jq .object.sha | grep -Fx "$source_sha"
    trap - ERR
    echo "Published and anonymously verified https://github.com/$repo/releases/tag/$tag"
    ;;
  *) usage ;;
esac
