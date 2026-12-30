#!/bin/sh
# Write sbom/shellsniffer.cdx.json: the Python packages of the Docker image (CycloneDX).
# Resolves the dependencies like the image does (Python 3.12, linux/amd64), on any computer.
# Needs uv (https://docs.astral.sh/uv/). Run from the project folder:  sh scripts/sbom.sh
set -e
out=sbom/shellsniffer.cdx.json
env=$(mktemp -d)
trap 'rm -rf "$env"' EXIT

mkdir -p sbom
uv venv --quiet "$env/venv"
site=$("$env/venv/bin/python" -c 'import sysconfig; print(sysconfig.get_path("purelib"))')
uv pip install --quiet --target "$site" --only-binary :all: \
    --python-version 3.12 --python-platform x86_64-manylinux_2_28 \
    --requirements requirements.txt tzdata
uvx --quiet --from "cyclonedx-bom>=7" cyclonedx-py environment "$env/venv" \
    --output-reproducible --output-file "$out"
echo "$out written"
