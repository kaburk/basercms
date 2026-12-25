#!/bin/bash
# up.sh [テストを実行するコンテナ名]  ダミーサーバーを起動し、指定したコンテナだけをそこへ向ける
set -e
TARGET="${1:-bc-php}"
if [ -z "${CLAUDE_CODE_REMOTE_SESSION_ID:-}" ] && [ "${CLOUD_FORCE:-0}" != "1" ]; then
    echo "クラウド専用のため、何もしません。"; exit 0
fi
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IP=203.0.113.10   # 文書用に予約されたアドレス（RFC 5737）。実在のサーバーには繋がらない
IMAGE="$(docker inspect -f '{{.Config.Image}}' "$TARGET")"
docker network inspect bc-stub >/dev/null 2>&1 || docker network create --internal --subnet 203.0.113.0/24 bc-stub >/dev/null
if [ "$(docker container inspect -f '{{.State.Running}}' bc-stub 2>/dev/null)" != "true" ]; then
    docker rm -f bc-stub >/dev/null 2>&1 || true   # VM の再開後などに止まったまま残っているもの
    TLS="$(mktemp -d)"; chmod 755 "$TLS"
    openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=baserCMS test stub" \
        -addext "subjectAltName=DNS:getcomposer.org,DNS:basercms.net" \
        -keyout "$TLS/server.key" -out "$TLS/server.crt" 2>/dev/null
    VER="$(docker exec "$TARGET" composer --version --no-ansi 2>/dev/null | sed -n 's/^Composer version \([0-9.]*\).*/\1/p')"
    docker run -d --name bc-stub --network bc-stub --ip "$IP" -e COMPOSER_STUB_VERSION="$VER" \
        -v "$HERE/router.php:/stub/router.php:ro" -v "$TLS:/tls:ro" \
        -v "$HERE/vhost.conf:/etc/apache2/sites-enabled/default-ssl.conf:ro" \
        --entrypoint apache2-foreground "$IMAGE" >/dev/null
fi
docker network connect bc-stub "$TARGET" 2>/dev/null || true
docker exec bc-stub cat /tls/server.crt | docker exec -i "$TARGET" sh -c 'cat > /usr/local/share/ca-certificates/bc-stub.crt && update-ca-certificates >/dev/null 2>&1'
docker exec "$TARGET" sh -c "grep -q getcomposer.org /etc/hosts || echo '$IP getcomposer.org basercms.net' >> /etc/hosts"
for _ in $(seq 20); do docker exec "$TARGET" curl -sf https://getcomposer.org/versions >/dev/null && { echo "STUB_READY"; exit 0; }; sleep 1; done
echo "STUB_FAILED"; docker logs bc-stub 2>&1 | tail -5; exit 1
