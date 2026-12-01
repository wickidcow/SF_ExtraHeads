#!/usr/bin/env bash
# Exact manual tag or explicit current-version marker; existing releases are immutable.
set -euo pipefail
: "${GITHUB_REPOSITORY:?}"
: "${GITHUB_SHA:?}"
: "${GITHUB_REF:?}"
: "${GITHUB_EVENT_NAME:?}"
: "${RELEASE_VERSION:?}"
: "${OUTPUT_NAME:?}"

tag="v$RELEASE_VERSION"
expected="SF_ExtraHeads$RELEASE_VERSION.jar"
marker=false
if [[ "$GITHUB_EVENT_NAME" == push && "$GITHUB_REF" == refs/heads/master && "$RELEASE_VERSION" == '1.0.6' ]]; then
  test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
  git log -1 --format=%B | grep -Fq '[release-extraheads-1.0.6]'
  marker=true
elif [[ "$GITHUB_EVENT_NAME" != "workflow_dispatch" || "$GITHUB_REF" != "refs/tags/$tag" ]]; then
  echo "Refusing publication: exact manual tag or explicit version marker required." >&2
  exit 1
fi
if [[ "$OUTPUT_NAME" != "$expected" ]]; then
  echo "Refusing publication: raw artifact name differs from version contract." >&2
  exit 1
fi
jar="dist/$OUTPUT_NAME"
if [[ ! -s "$jar" ]]; then
  echo "Refusing publication: required raw plugin JAR is missing." >&2
  exit 1
fi
unzip -tqq "$jar"
descriptor="$(unzip -p "$jar" plugin.yml)"
if ! grep -Fxq "name: ExtraHeads" <<< "$descriptor" || { ! grep -Fxq "version: $RELEASE_VERSION" <<< "$descriptor" && ! grep -Fxq "version: '$RELEASE_VERSION'" <<< "$descriptor"; }; then
  echo "Refusing publication: packaged plugin name/version do not match the expected artifact." >&2
  exit 1
fi

# Even a matching existing asset is immutable. If the lookup fails, GitHub's
# atomic release-create operation must reject an existing tag/release.
if gh release view "$tag" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
  echo "Refusing publication: release $tag already exists; prepare a distinct version." >&2
  exit 1
fi
if [[ "$marker" == true ]]; then
  test "$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/master" --jq '.object.sha')" = "$GITHUB_SHA"
  for endpoint in "releases/tags/$tag" "git/ref/tags/$tag"; do
    error_file="$(mktemp)"
    if gh api "repos/$GITHUB_REPOSITORY/$endpoint" >/dev/null 2>"$error_file"; then
      rm -f "$error_file"
      echo "Refusing to reuse existing tag or release" >&2
      exit 1
    elif ! grep -Fq 'HTTP 404' "$error_file"; then
      cat "$error_file" >&2
      rm -f "$error_file"
      exit 1
    fi
    rm -f "$error_file"
  done
  test "$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/master" --jq '.object.sha')" = "$GITHUB_SHA"
  gh api --method POST "repos/$GITHUB_REPOSITORY/git/refs" -f "ref=refs/tags/$tag" -f "sha=$GITHUB_SHA" >/dev/null
fi
digest="$(sha256sum "$jar" | awk '{print $1}')"
echo "Creating new $tag from $GITHUB_SHA with SHA256 $digest"
gh release create "$tag" "$jar" --repo "$GITHUB_REPOSITORY" --verify-tag \
  --target "$GITHUB_SHA" --title "SF_ExtraHeads $RELEASE_VERSION" \
  --notes "ExtraHeads $RELEASE_VERSION: Java 21 plugin; see exact-head CI for compatibility and native-test limits."
mkdir -p verified-release
gh release download "$tag" --repo "$GITHUB_REPOSITORY" --pattern "$OUTPUT_NAME" --dir verified-release
cmp "$jar" "verified-release/$OUTPUT_NAME"
