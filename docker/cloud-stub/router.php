<?php
/**
 * ユニットテスト用のダミーサーバー（クラウド専用）
 * 通信が制限されているクラウドで、テストが参照する外部サイトの代わりに応答する。
 */
$host = preg_replace('/:\d+$/', '', $_SERVER['HTTP_HOST'] ?? '');
$path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
$version = trim((string)getenv('COMPOSER_STUB_VERSION'));

switch ($host . $path) {
    case 'getcomposer.org/installer':
        // 本物の Composer（コンテナに同梱されているもの）を、実行した場所に置く
        header('Content-Type: text/plain');
        echo <<<'PHP'
<?php
echo "All settings correct for using Composer\n";
if (!@copy('/usr/local/bin/composer', getcwd() . '/composer.phar')) {
    exit(1);
}
echo "Composer successfully installed to: " . getcwd() . "/composer.phar\n";
PHP;
        break;
    case 'getcomposer.org/versions':
        header('Content-Type: application/json');
        $v = [['path' => "/download/$version/composer.phar", 'version' => $version, 'min-php' => 70205]];
        echo json_encode(['stable' => $v, 'preview' => $v, 'snapshot' => $v, '2' => $v, '2.2' => $v, '1' => $v]);
        break;
    case 'basercms.net/special_thanks/special_thanks/ajax_users':
        header('Content-Type: application/json');
        $p = fn($name) => [['name' => $name]];
        echo json_encode(['designers' => $p('中村 美鈴'), 'developers' => $p('滝下 真玄'), 'supporters' => $p('本間 忍'), 'publishers' => $p('オガワ')]);
        break;
    case 'basercms.net/img/basercms_logo.png':
        header('Content-Type: image/png');
        $im = imagecreatetruecolor(200, 60);
        imagefill($im, 0, 0, imagecolorallocate($im, 120, 170, 60));
        imagepng($im);
        break;
    default:
        http_response_code(404);
        echo "stub: not found: $host$path";
}
