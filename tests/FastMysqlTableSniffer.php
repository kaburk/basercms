<?php
declare(strict_types=1);

namespace BaserCore\Test\Fast;

use Cake\Datasource\ConnectionInterface;
use CakephpTestSuiteLight\Sniffer\MysqlTriggerBasedTableSniffer;

/**
 * テストごとの後片付け（使ったテーブルを空にする処理）を速くしたもの
 *
 * 元のクラスは information_schema を DB 名で絞らないため、同じサーバーに同じ名前のテーブルを持つ
 * DB があると、その数だけ同じテーブルを空にする。接続中の DB だけに絞る。
 */
class FastMysqlTableSniffer extends MysqlTriggerBasedTableSniffer
{
    public function __construct(ConnectionInterface $connection)
    {
        parent::__construct($connection);
        // 前回の実行で作られた手続きが残っていても、必ずこのクラスのものを使う
        $this->createTruncateDirtyTablesProcedure();
    }

    public function createTruncateDirtyTablesProcedure(): void
    {
        $c = $this->collectorName();
        $this->getConnection()->execute("
            DROP PROCEDURE IF EXISTS TruncateDirtyTables;
            CREATE PROCEDURE TruncateDirtyTables()
            BEGIN
                DECLARE t VARCHAR(128);
                DECLARE ai BIGINT UNSIGNED;
                DECLARE finished INTEGER DEFAULT 0;
                DECLARE cur CURSOR FOR
                    SELECT d.table_name, (SELECT 1 FROM information_schema.columns c
                        WHERE c.table_schema = DATABASE() AND c.table_name = d.table_name AND c.extra LIKE '%auto_increment%' LIMIT 1)
                    FROM (SELECT table_name FROM {$c} UNION SELECT '{$c}') d
                    INNER JOIN information_schema.tables i ON i.table_schema = DATABASE() AND i.table_name = d.table_name;
                DECLARE CONTINUE HANDLER FOR NOT FOUND SET finished = 1;
                SET FOREIGN_KEY_CHECKS = 0;
                OPEN cur;
                tables_loop: LOOP
                    FETCH cur INTO t, ai;
                    IF finished = 1 THEN LEAVE tables_loop; END IF;
                    SET @q = CONCAT('DELETE FROM `', t, '`'); PREPARE s FROM @q; EXECUTE s; DEALLOCATE PREPARE s;
                    IF ai IS NOT NULL THEN
                        SET @q = CONCAT('ALTER TABLE `', t, '` AUTO_INCREMENT = 1'); PREPARE s FROM @q; EXECUTE s; DEALLOCATE PREPARE s;
                    END IF;
                END LOOP tables_loop;
                CLOSE cur;
                SET FOREIGN_KEY_CHECKS = 1;
            END
        ");
    }
}
