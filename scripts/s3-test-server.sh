#!/bin/sh
set -eu
dir=$(mktemp -d)
printf '%s' '{"identities":[{"name":"scion","credentials":[{"accessKey":"scion","secretKey":"scion-secret"}],"actions":["Admin","Read","Write","List","Tagging"]}]}' > "$dir/s3.json"
docker rm -f scion-s3 >/dev/null 2>&1 || true
docker run -d --name scion-s3 -p 127.0.0.1:19000:8333 -v "$dir/s3.json:/s3.json:ro" chrislusf/seaweedfs:4.59 server -s3 -s3.config=/s3.json >/dev/null
for _ in $(seq 1 60); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:19000/)" = 403 ] && exit 0
    sleep 1
done
echo "S3 test server did not start" >&2
docker logs scion-s3 >&2
exit 1
