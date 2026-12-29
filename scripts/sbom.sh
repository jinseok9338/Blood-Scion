#!/bin/sh
set -eu
version=${1:-0.0.0-dev}
blood_sha=$(sed -n 's/^sha=//p' scripts/install-blood.sh)
blood_version=$(sed -n 's/^version=//p' scripts/install-blood.sh)
python3 -I - "$version" "$blood_version" "$blood_sha" package.lock <<'PY'
import json, re, sys
version, blood_version, blood_sha, lock = sys.argv[1:5]
text = open(lock).read()
components = [{
    "type": "application", "name": "blood", "version": blood_version,
    "purl": f"pkg:github/anomalyco/blood@v{blood_version}",
    "hashes": [{"alg": "SHA-256", "content": blood_sha}],
    "description": "Blood toolchain the release is built with (linux-x86_64 archive)",
}]
for block in re.findall(r"LockedDep \{(.*?)\n    \}", text, re.S):
    field = lambda k: (re.search(rf'\b{k}: "([^"]*)"', block) or [None, ""])[1]
    url = field("url")
    m = re.match(r"https://github.com/([^/]+/[^/.]+)", url)
    purl = f"pkg:github/{m.group(1)}@{field('commit')}#{field('path')}" if m else ""
    algo, _, digest = field("hash").partition(":")
    components.append({
        "type": "library", "name": field("name"), "version": field("version"), "purl": purl,
        "hashes": [{"alg": algo.upper(), "content": digest}],
        "externalReferences": [{"type": "vcs", "url": url}],
    })
print(json.dumps({
    "bomFormat": "CycloneDX", "specVersion": "1.6", "version": 1,
    "metadata": {"component": {"type": "application", "name": "blood-scion", "version": version,
                               "purl": f"pkg:github/jinseok9338/Blood-Scion@v{version}"}},
    "components": components,
}, indent=2))
PY
