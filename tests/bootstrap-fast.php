<?php
declare(strict_types=1);

/**
 * ユニットテストを速く実行するための bootstrap（phpunit-fast.xml 用）
 * 通常の tests/bootstrap.php に、テストのときだけ効く次の2つを足す。
 */
namespace Authentication\PasswordHasher {
    // PHP 8.4 以降は password_hash() の計算量が上がったため、テスト中だけ下げる
    function password_hash(string $password, $algo, array $options = []): string
    {
        return \password_hash($password, $algo, $options + ['cost' => 4]);
    }
}

namespace {
    require __DIR__ . '/bootstrap.php';
    require __DIR__ . '/FastMysqlTableSniffer.php';

    use Cake\Database\Driver\Mysql;
    use Cake\Datasource\ConnectionManager;

    $config = ConnectionManager::getConfig('test');
    if (is_a($config['driver'], Mysql::class, true)) {
        ConnectionManager::drop('test');
        ConnectionManager::setConfig('test', ['tableSniffer' => \BaserCore\Test\Fast\FastMysqlTableSniffer::class] + $config);
    }
}
