#!/bin/bash
# cloud-init.sh
# クラウド専用のコンテナ初期化。init.sh から DB の待機とテーブル削除を除いたもの。
# クラウドの DB は毎回空で、DB の待機とインストールは cloud-up.sh が行うため不要。
if [ ! -e '/var/www/html/docker_inited' ]; then
    cp /var/www/html/config/.env.example /var/www/html/config/.env
    cp /var/www/html/docker/msmtp/msmtprc /etc/msmtprc
    echo "export PATH=$PATH:/var/www/html/bin:/var/www/html/vendor/bin" >> ~/.bashrc
    touch /var/www/html/docker_inited
fi
echo "[$(date +"%Y/%m/%d %H:%M:%S")] Cloud container setup is complete."
