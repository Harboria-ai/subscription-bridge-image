#!/bin/sh
# Offline checks of a built image: the runtime layout of the upstream image,
# the version of this build, and a real start of the bridge with no network.
set -eu
image=$1
platform=$2

# The image release, and its rebuilds, come from VERSION.
version=$(cat "$(dirname "$0")/VERSION")
actual=$(docker image inspect "$image" --format '{{index .Config.Labels "org.opencontainers.image.version"}}')
case "$actual" in
  "$version"|"$version"-rebuild.*) ;;
  *) echo "Unexpected image version: $actual (expected $version or its rebuild)" >&2; exit 1 ;;
esac

# The configuration that the platform's compose files rely on, as upstream sets it.
[ "$(docker image inspect "$image" --format '{{.Architecture}}')" = "${platform##*/}" ]
[ "$(docker image inspect "$image" --format '{{json .Config.Cmd}}')" = '["./CLIProxyAPI"]' ]
[ "$(docker image inspect "$image" --format '{{json .Config.Entrypoint}}')" = null ]
[ "$(docker image inspect "$image" --format '{{.Config.User}}')" = '' ]
[ "$(docker image inspect "$image" --format '{{.Config.WorkingDir}}')" = /CLIProxyAPI ]
[ "$(docker image inspect "$image" --format '{{json .Config.ExposedPorts}}')" = '{"8317/tcp":{}}' ]
[ "$(docker image inspect "$image" --format '{{json .Config.Env}}')" = '["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","TZ=Asia/Shanghai"]' ]
[ "$(docker image inspect "$image" --format '{{index .Config.Labels "io.closytalk.subscription-bridge.upstream.revision"}}')" = 4bcc50d0f164888104a1b64a79bb95dd3a459965 ]

docker run --rm --platform "$platform" --network none --cap-drop ALL \
  --security-opt no-new-privileges --env "EXPECTED=v$actual" --entrypoint /bin/bash "$image" -ec '
    test "$(id -u)" = 0
    test "$(pwd)" = /CLIProxyAPI
    for file in /CLIProxyAPI/CLIProxyAPI /CLIProxyAPI/config.example.yaml /CLIProxyAPI/LICENSE; do
      test "$(stat -c %u:%g "$file")" = 0:0
    done
    test "$(stat -c %a /CLIProxyAPI/CLIProxyAPI)" = 755
    test "$(stat -c %a /CLIProxyAPI/config.example.yaml)" = 644
    test "$(stat -c %a /CLIProxyAPI/LICENSE)" = 644
    # The licence of the project that the image distributes, with its copyright lines.
    grep -F "MIT License" LICENSE > /dev/null
    grep -F "Router-For.ME" LICENSE > /dev/null
    test ! -e /CLIProxyAPI/config.yaml
    test ! -e /root/.cli-proxy-api
    test "$(cat /etc/timezone)" = Asia/Shanghai
    test -f /usr/share/zoneinfo/Asia/Shanghai
    test -s /etc/ssl/certs/ca-certificates.crt
    # The example configuration documents the patched license fields.
    grep -F "aicode_location" config.example.yaml > /dev/null
    ./CLIProxyAPI --help 2>&1 | grep -F "CLIProxyAPI Version: $EXPECTED, Commit: 4bcc50d, BuiltAt: "
  '

# Start the default command offline with a configuration in the format the
# platform mounts, then probe the port the way its healthcheck does, and the API.
config=$(mktemp -d)
container=
trap 'if [ -n "$container" ]; then docker rm -f "$container" >/dev/null; fi; rm -rf "$config"' EXIT HUP INT TERM
cat > "$config/config.yaml" <<'EOF'
port: 8317
auth-dir: ~/.cli-proxy-api
api-keys:
  - offline-check
EOF
chmod 644 "$config/config.yaml"
container=$(docker run -d --platform "$platform" --network none --cap-drop ALL \
  --security-opt no-new-privileges \
  --mount "type=bind,source=$config/config.yaml,target=/CLIProxyAPI/config.yaml,readonly" "$image")
docker exec "$container" /bin/bash -ec '
  i=0
  until (echo > /dev/tcp/127.0.0.1/8317) 2>/dev/null; do
    i=$((i + 1))
    test "$i" -lt 30
    sleep 1
  done
  exec 3<>/dev/tcp/127.0.0.1/8317
  printf "GET /v1/models HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer offline-check\r\nConnection: close\r\n\r\n" >&3
  status=$(head -n 1 <&3 | tr -d "\r")
  test "$status" = "HTTP/1.1 200 OK"
  echo "GET /v1/models: $status"
'
docker logs "$container" 2>&1 | grep -F "CLIProxyAPI Version: v$actual, Commit: 4bcc50d"
