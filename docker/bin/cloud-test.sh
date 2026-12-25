#!/bin/bash
#
# cloud-test.sh
# クラウドで、ユニットテストを4つに分けて同時に流す（クラウド専用）
#
# 使い方:
#   docker/bin/cloud-test.sh                 # 全件
#   docker/bin/cloud-test.sh BcBlog BcMail   # スイートを指定
#
# 組ごとに、ソースのコピー・MySQL・PHP コンテナを用意するため、互いに影響しない。
# 作業中のソースと、起動中の baserCMS の DB は変更しない。
# ログ: tmp/cloud-test/<組の番号>.log
#
set -u

if [ -z "${CLAUDE_CODE_REMOTE_SESSION_ID:-}" ] && [ "${CLOUD_FORCE:-0}" != "1" ]; then
    echo "クラウド専用のため、何もしません。"
    exit 0
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOG_DIR="${ROOT_DIR}/tmp/cloud-test"
CA_BUNDLE="/root/.ccr/ca-bundle.crt"
START=$(date +%s)

# 時間が均等に近くなるように分けた組。ここに無いスイートは、最後の組に自動で入る。
# BaserCoreComposer は、時間のかかる Composer 関連を BaserCore から切り出したもの（make_config で作る）。
GROUPS_DEF=(
    "BaserCore"
    "BcMcp BcInstaller BcMail BcSearchIndex"
    "BaserCoreComposer BcBlog BcContentLink BcSeo BcFavorite BcEditorTemplate"
    "BcCustomContent BcThemeConfig BcThemeFile BcUploader BcWidgetArea BcBurgerEditor"
)

# phpunit.xml.dist から設定を作る。元の設定にテストが追加されても漏れないよう、毎回作り直す。
make_config() {
    local core='plugins/baser-core/tests/TestCase'
    sed -e 's#bootstrap="tests/bootstrap.php"#bootstrap="tests/bootstrap-fast.php"#' \
        -e "s#<directory>${core}</directory>#&<exclude>${core}/Command</exclude><exclude>${core}/Utility/BcComposerTest.php</exclude>#" \
        -e "s#</testsuites>#<testsuite name=\"BaserCoreComposer\"><directory>${core}/Command</directory><file>${core}/Utility/BcComposerTest.php</file></testsuite></testsuites>#" \
        "${ROOT_DIR}/phpunit.xml.dist"
}

ALL_SUITES="$(make_config | grep -o '<testsuite name="[^"]*"' | cut -d'"' -f2)"
if [ $# -gt 0 ]; then
    TARGETS=""
    for s in "$@"; do
        grep -qx "$s" <<<"$ALL_SUITES" || { echo "スイートがありません: $s"; echo "指定できる名前:" $ALL_SUITES; exit 1; }
        TARGETS="$TARGETS $s"
        [ "$s" = "BaserCore" ] && TARGETS="$TARGETS BaserCoreComposer"
    done
else
    TARGETS="$ALL_SUITES"
fi

# 対象のスイートを組に振り分ける
PLAN=("" "" "" "")
for s in $(printf '%s\n' $TARGETS | sort -u); do
    g=3
    for i in 0 1 2 3; do
        [[ " ${GROUPS_DEF[$i]} " == *" $s "* ]] && g=$i
    done
    PLAN[$g]="${PLAN[$g]:+${PLAN[$g]},}$s"
done

cleanup() {
    for i in 0 1 2 3; do
        docker network disconnect "bc-test-$i" bc-smtp >/dev/null 2>&1
        docker rm -f "bc-test-php-$i" "bc-test-db-$i" >/dev/null 2>&1
        docker network rm "bc-test-$i" >/dev/null 2>&1
    done
    [ -n "${WORK:-}" ] && rm -rf "$WORK"
}

if [ -n "$(docker ps -aq --filter name='^bc-test-')" ]; then
    echo "別の cloud-test.sh が実行中か、前回の後片付けが終わっていません（bc-test-* のコンテナがあります）。"
    echo "実行中でなければ、次で片付けてください: docker rm -f \$(docker ps -aq --filter name='^bc-test-')"
    exit 1
fi

bash "${ROOT_DIR}/docker/bin/cloud-status.sh" | tail -1 | grep -q 'READY' || { echo "baserCMS が起動していません。docker/bin/cloud-status.sh を確認してください。"; exit 1; }
MOUNTED="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/var/www/html"}}{{.Source}}{{end}}{{end}}' bc-php)"
[ "$MOUNTED" = "$ROOT_DIR" ] || { echo "起動中の bc-php は、別の場所（${MOUNTED}）のソースを使っています。"; exit 1; }

cleanup   # 前回が途中で止まったときに残ったネットワークを消す
WORK="$(mktemp -d)"
trap cleanup EXIT
trap 'exit 130' INT TERM
mkdir -p "$LOG_DIR"
rm -f "$LOG_DIR"/*.log
IMAGE_PHP="$(docker inspect -f '{{.Config.Image}}' bc-php)"
IMAGE_DB="$(docker inspect -f '{{.Config.Image}}' bc-db)"
docker exec bc-db sh -c 'exec mysqldump -uroot -proot basercms 2>/dev/null' >"${WORK}/basercms.sql" || { echo "DB の複製に失敗しました。"; exit 1; }

# 組ごとの環境を作る
prepare() {
    local i=$1 src="${WORK}/$1"
    # シンボリックリンクを保つため cp -a を使う。.git と DB の実体、過去のログは不要
    mkdir -p "$src/docker" "$src/tmp"
    (
        cd "$ROOT_DIR" || exit 1
        for f in $(ls -A | grep -vxE '\.git|docker|tmp'); do cp -a "$f" "$src/" || exit 1; done
        for f in $(ls -A docker | grep -vx 'volumes'); do cp -a "docker/$f" "$src/docker/" || exit 1; done
        for f in $(ls -A tmp | grep -vx 'cloud-test'); do cp -a "tmp/$f" "$src/tmp/" || exit 1; done
    ) || return 1
    make_config >"${src}/phpunit-cloud.xml"
    docker network create "bc-test-$i" >/dev/null || return 1
    docker run -d --name "bc-test-db-$i" --network "bc-test-$i" --network-alias bc-db \
        -e MYSQL_ROOT_PASSWORD=root -e MYSQL_DATABASE=basercms "$IMAGE_DB" \
        mysqld --character-set-server=utf8mb4 --collation-server=utf8mb4_general_ci \
        --innodb-use-native-aio=0 --default_authentication_plugin=mysql_native_password >/dev/null || return 1
    docker run -d --name "bc-test-php-$i" --network "bc-test-$i" -e XDEBUG_MODE=off -e COMPOSER_ALLOW_SUPERUSER=1 \
        -v "${src}:/var/www/html" --entrypoint sleep "$IMAGE_PHP" infinity >/dev/null || return 1
    docker network connect "bc-test-$i" bc-smtp || return 1
    if [ -e "$CA_BUNDLE" ]; then
        docker cp -q "$CA_BUNDLE" "bc-test-php-$i:/usr/local/share/ca-certificates/ccr-proxy.crt"
    fi
    docker exec "bc-test-php-$i" sh -c 'cp /var/www/html/docker/msmtp/msmtprc /etc/msmtprc; update-ca-certificates >/dev/null 2>&1
        php -r "exit(gethostbynamel(\"example.com.\") ? 0 : 1);" || echo "192.0.2.1 example.com example.com." >> /etc/hosts'
    # 初回起動中の一時的なサーバーに反応しないよう、TCP で確認する
    local ok=0
    for _ in $(seq 90); do
        docker exec "bc-test-db-$i" mysql -h127.0.0.1 -uroot -proot -e 'select 1' >/dev/null 2>&1 && { ok=1; break; }
        sleep 1
    done
    [ "$ok" = 1 ] || return 1
    docker exec -i "bc-test-db-$i" mysql -uroot -proot basercms <"${WORK}/basercms.sql" 2>/dev/null || return 1
    docker exec "bc-test-db-$i" mysql -uroot -proot -e 'CREATE DATABASE IF NOT EXISTS test_basercms CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci' 2>/dev/null
}

echo "テスト環境を準備しています..."
PIDS=()
for i in 0 1 2 3; do
    [ -n "${PLAN[$i]}" ] || continue
    prepare "$i" & PIDS[$i]=$!
done
for i in "${!PIDS[@]}"; do
    wait "${PIDS[$i]}" || { echo "組 $i の準備に失敗しました。"; exit 1; }
done
for i in "${!PIDS[@]}"; do
    bash "${ROOT_DIR}/docker/cloud-stub/up.sh" "bc-test-php-$i" >/dev/null || { echo "ダミーサーバーに接続できません（組 $i）。"; exit 1; }
done

echo "テストを開始します（準備 $(( $(date +%s) - START )) 秒）。"
PIDS=()
for i in 0 1 2 3; do
    [ -n "${PLAN[$i]}" ] || continue
    (
        s=$(date +%s)
        docker exec -w /var/www/html "bc-test-php-$i" vendor/bin/phpunit --no-coverage -c phpunit-cloud.xml --testsuite "${PLAN[$i]}" >"${LOG_DIR}/$i.log" 2>&1
        code=$?
        echo "[$i] $([ $code -eq 0 ] && echo 成功 || echo "失敗（終了コード $code）") $(( $(date +%s) - s ))秒 ${PLAN[$i]}"
        exit $code
    ) & PIDS[$i]=$!
done
FAILED=0
for i in "${!PIDS[@]}"; do
    wait "${PIDS[$i]}" || FAILED=1
done

# 集計。結果の行が無い組は、途中で止まったとみなして失敗にする。
TOTAL=0
for i in "${!PIDS[@]}"; do
    log="${LOG_DIR}/$i.log"
    n="$(sed -n -e 's/^Tests: \([0-9]*\),.*/\1/p' -e 's/^OK (\([0-9]*\) test.*/\1/p' "$log" | tail -1)"
    [ -n "$n" ] || { echo "[$i] 結果がありません。途中で止まった可能性があります: $log"; FAILED=1; n=0; }
    TOTAL=$((TOTAL + n))
    grep -hE '^[0-9]+\) .*::' "$log" | sed "s/^[0-9]*) /  失敗など: /"
done
echo
echo "合計 ${TOTAL} 件 / $(( $(date +%s) - START )) 秒 / ログ: tmp/cloud-test/"
if [ "$FAILED" -eq 0 ]; then echo "RESULT: OK"; else echo "RESULT: FAILED"; fi
exit "$FAILED"
