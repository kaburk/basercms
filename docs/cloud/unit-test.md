# クラウドでユニットテストを速く流す

クラウド（Claude Code on the web）で、ユニットテストの全件を短い時間で流すための手順です。
クラウド専用で、CI と手元の Docker の動きは変わりません。

## 使い方

```bash
# 1. 起動を待つ（READY が出るまで）
docker/bin/cloud-status.sh

# 2. 全件を4つに分けて同時に流す
docker/bin/cloud-test.sh

# スイートを指定して流す
docker/bin/cloud-test.sh BcBlog BcMail
```

最後に `RESULT: OK` が出れば、失敗は0件です。失敗したテストは名前が一覧で出ます。
詳しい内容は `tmp/cloud-test/` のログを見てください。

- 作業中のソースをコピーして流すため、コミットしていない変更もテストの対象になります。
- テストの途中でソースを直しても、実行中のテストには反映されません。
- 起動中の baserCMS の DB は変更しません。テスト用のコンテナは、終わると自動で消えます。
- 同時に2つは流せません。

## 1ファイルだけ流す

```bash
docker exec -w /var/www/html bc-php vendor/bin/phpunit --no-coverage -c phpunit-fast.xml plugins/baser-core/tests/TestCase/Service/UsersServiceTest.php
```

`getcomposer.org` か `basercms.net` を使うテストは、先にダミーサーバーを起動します。

```bash
docker/cloud-stub/up.sh
```

## 速くしている方法

| 対象 | 内容 | ファイル |
| --- | --- | --- |
| パスワードの暗号化 | PHP 8.4 から計算量が増えたため、テスト中だけ下げる | `tests/bootstrap-fast.php` |
| テストごとの後片付け | 接続中の DB のテーブルだけを空にする（MySQL のみ） | `tests/FastMysqlTableSniffer.php` |
| 並列実行 | 組ごとに MySQL とソースのコピーを用意し、4つ同時に流す | `docker/bin/cloud-test.sh` |

テストには実行する順番に頼るものがあるため、ファイル単位では分けず、スイート単位で分けています。
例外は、時間のかかる Composer 関連（`Command` と `BcComposerTest`）で、`BaserCoreComposer` として別に流します。

## ダミーサーバー

クラウドの通信制限でつながらないサイトの代わりに応答します。
向き先が変わるのは、`docker/cloud-stub/up.sh` で指定したコンテナだけです。

| 通信先 | 返すもの |
| --- | --- |
| `getcomposer.org` | コンテナに入っている Composer |
| `basercms.net` の協力者名簿 | テストが確かめる名前だけの名簿 |
| `basercms.net` のロゴ画像 | 単色の画像 |

本物のサイトの変化には気づけません。それは、本物につなぐ CI で確かめます。
テストが新しい URL を使うようになったら、`docker/cloud-stub/router.php` に応答を足してください。

`bc-php` でダミーを使うのをやめるときは、向き先の設定を消します。

```bash
docker exec bc-php sh -c 'sed "/getcomposer.org/d" /etc/hosts > /tmp/hosts && cat /tmp/hosts > /etc/hosts'
```

## 注意点

- `phpunit-fast.xml` は `phpunit.xml.dist` のコピーです。`phpunit.xml.dist` を変えたら、次で作り直してください。
  `cloud-test.sh` は毎回 `phpunit.xml.dist` から設定を作るため、影響を受けません。

  ```bash
  sed 's#bootstrap="tests/bootstrap.php"#bootstrap="tests/bootstrap-fast.php"#' phpunit.xml.dist > phpunit-fast.xml
  ```

- PostgreSQL と SQLite には対応していません（`cloud-test.sh` は MySQL だけで流します）。

## うまくいかないとき

| 症状 | 対処 |
| --- | --- |
| `bc-test-*` のコンテナがあります、と出る | 前回が途中で止まっています。表示されるコマンドで片付けてから、流し直します |
| `ダミーサーバーに接続できません` と出る | `docker logs bc-stub` を確認し、`docker rm -f bc-stub` のあとに流し直します |
| `結果がありません` と出る | テストが途中で止まっています。表示されるログの末尾を確認します |
