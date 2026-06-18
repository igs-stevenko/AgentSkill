#!/bin/bash
# RK3576 Android14 自動編譯腳本範例
# 
# 使用方式：
# 1. 根據需求修改下方的編譯選項（板底、遊戲、國家、版本）
# 2. 上傳到遠端伺服器：
#    scp -i /home/stevenko/.ssh/id_rsa_sdm845 script.sh igsrd@10.2.96.103:/tmp/
# 3. 執行：
#    ssh -i /home/stevenko/.ssh/id_rsa_sdm845 igsrd@10.2.96.103 "bash /tmp/script.sh"

set -e

# ============ 編譯選項設定 ============
# 根據實際需求修改這些變數
BOARD_OPTION="1"      # 板底選項編號（1=pb, 2=pg）
GAME_OPTION="3"       # 遊戲選項編號（1=A38JIG, 2=FortuneZombieGun, 3=StreetFighter6）
COUNTRY_OPTION="1"    # 國家選項編號（1=CN）
VERSION_OPTION="2"    # 版本選項編號（1=dev, 2=rel, 3=rel-Sdcard）
BURN_OPTION="n"       # 燒斷選項（y=是, n=否）

# ======================================

echo "=== RK3576 Android14 自動編譯 ==="
echo "板底選項: $BOARD_OPTION"
echo "遊戲選項: $GAME_OPTION"
echo "國家選項: $COUNTRY_OPTION"
echo "版本選項: $VERSION_OPTION"
echo "燒斷選項: $BURN_OPTION"
echo "========================================"

cd ~/bestlab_project_igs_m01p
echo "[1/5] 已進入專案目錄: $(pwd)"

echo "[2/5] 啟動 Docker 環境並執行編譯..."
echo "注意: 完整編譯預計需要 1-2 小時"

# 重要：使用 -i（僅 stdin）而非 -it（互動式終端）
# 原始的 docker_run.sh 使用 -it，在自動化時會失敗
docker run --rm -i \
  -v $(pwd):/work \
  -u $(id -u):$(id -u) \
  -e USER=appuser \
  android14:rk3576-avbtool-ready \
  /bin/bash << EOF_DOCKER

echo "[3/5] Docker 內部 - 執行編譯腳本..."
cd /work

# 執行 IGSbuild.sh 並自動回應所有互動提示
# 
# 互動提示順序（共 5 個）：
#   1. 板底名稱 (Board Name)
#   2. 遊戲類型 (Game Type)
#   3. 國家 (Country)
#   4. 版本類型 (Version)
#   5. 是否燒斷 (Burn) - 容易被遺漏！
#
# 如果遺漏第 5 個提示，腳本會在幾秒內就結束，不會真正開始編譯
./IGSbuild.sh << EOF_BUILD
$BOARD_OPTION
$GAME_OPTION
$COUNTRY_OPTION
$VERSION_OPTION
$BURN_OPTION
EOF_BUILD

echo "[5/5] 編譯流程完成！"
exit 0

EOF_DOCKER

echo "========================================"
echo "編譯成功完成！"
echo "輸出檔案位於: ~/bestlab_project_igs_m01p/output/"
ls -lh ~/bestlab_project_igs_m01p/output/ 2>/dev/null || echo "輸出目錄尚未生成"
