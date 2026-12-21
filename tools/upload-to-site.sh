#!/usr/bin/env bash
# Uploads the packager's zip to bugs.chrissiena.com as a draft for the Snag Companion app.
# Chris makes it live on the site. Run after tools/release-notes.sh and the packager.
#
#   bash tools/upload-to-site.sh <folder> <tag>      e.g. Snag v1.2.0
#
# The packager names the zip after the tag (.release/Snag-v1.2.0.zip); the site gets the
# version without the "v" (1.2.0), the same string as the TOC's "## Version:".
set -euo pipefail

folder="${1:?usage: upload-to-site.sh <folder> <tag>}"
tag="${2:?usage: upload-to-site.sh <folder> <tag>}"
version="${tag#v}"

if [ -z "${BUGS_UPLOAD_TOKEN:-}" ]; then
  echo "::error::BUGS_UPLOAD_TOKEN is not set"
  exit 1
fi
if [ ! -s RELEASE_NOTES.md ]; then
  echo "::error::RELEASE_NOTES.md is missing; run tools/release-notes.sh first"
  exit 1
fi
zip=".release/${folder}-${tag}.zip"
if [ ! -f "$zip" ]; then
  echo "::error::Expected $zip from the packager; found: $(find .release -maxdepth 1 -name '*.zip' 2>/dev/null | tr '\n' ' ')"
  exit 1
fi

code=$(curl -sS -o upload-reply.json -w '%{http_code}' \
  -H "Authorization: Bearer ${BUGS_UPLOAD_TOKEN}" \
  --form-string "version=${version}" \
  -F "notes=<RELEASE_NOTES.md" \
  -F "file=@${zip};type=application/zip" \
  "https://bugs.chrissiena.com/api/addons/${folder}/versions")

case "$code" in
  201) echo "Uploaded ${folder} ${version} as a draft. Make it live at https://bugs.chrissiena.com/admin/addons/${folder}/app" ;;
  409) echo "::error::${folder} ${version} is already on the site."; exit 1 ;;
  *) echo "::error::Upload failed with HTTP ${code}: $(cat upload-reply.json)"; exit 1 ;;
esac
