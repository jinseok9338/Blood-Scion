#!/bin/sh
set -eu
dir=$(mktemp -d)
printf '%s' '{"identities":[{"name":"scion","credentials":[{"accessKey":"scion","secretKey":"scion-secret"}],"actions":["Admin","Read","Write","List","Tagging"]}]}' > "$dir/s3.json"
docker rm -f scion-s3 scion-pg >/dev/null 2>&1 || true
docker run -d --name scion-s3 -p 127.0.0.1:19000:8333 -v "$dir/s3.json:/s3.json:ro" chrislusf/seaweedfs:4.59@sha256:99e4fa17c0e5e449e75faa67957a6216b4c342f9c5ab868474c25d5f028c3aef server -s3 -s3.config=/s3.json >/dev/null
docker run -d --name scion-pg -p 127.0.0.1:15432:5432 -e POSTGRES_USER=scion -e POSTGRES_PASSWORD=scion-pg -e POSTGRES_DB=scion postgres:17.6@sha256:00bc86618629af00d2937fdc5a5d63db3ff8450acf52f0636ec813c7f4902929 >/dev/null
for _ in $(seq 1 60); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:19000/)" = 403 ] && docker exec scion-pg pg_isready -U scion -h 127.0.0.1 >/dev/null 2>&1; then exit 0; fi
    sleep 1
done
echo "test services did not start" >&2
docker logs scion-s3 >&2
docker logs scion-pg >&2
exit 1
