#!/bin/bash
# Hermes Agent 即時監控工具
# 用法: ./hermes-monitor.sh [agent2|default]

PROFILE=${1:-agent2}

if [ "$PROFILE" = "default" ]; then
    LOG_PATH="/home/stevenko/.hermes/logs/agent.log"
else
    LOG_PATH="/home/stevenko/.hermes/profiles/$PROFILE/logs/agent.log"
fi

# 顏色定義
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
NC='\033[0m' # No Color

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${CYAN}  🤖 Hermes Agent 即時監控 - Profile: $PROFILE${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${YELLOW}📂 日誌路徑: $LOG_PATH${NC}"
echo -e "${YELLOW}⏰ 開始時間: $(date '+%Y-%m-%d %H:%M:%S')${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""

# 即時監控，加上顏色和格式化
tail -f "$LOG_PATH" | while read -r line; do
    # 時間戳記（藍色）
    TIMESTAMP=$(echo "$line" | grep -oP '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}')
    
    if echo "$line" | grep -q "msg="; then
        # 使用者訊息（綠色高亮）
        MSG=$(echo "$line" | grep -oP "msg='[^']*'" | sed "s/msg='//" | sed "s/'$//")
        echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
        echo -e "${GREEN}💬 使用者訊息: ${NC}$MSG"
        echo -e "${GREEN}⏰ $TIMESTAMP${NC}"
        echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    elif echo "$line" | grep -q "API call"; then
        # API 呼叫（黃色）
        API_INFO=$(echo "$line" | grep -oP 'API call #\d+.*')
        echo -e "${YELLOW}📡 $API_INFO${NC}"
    elif echo "$line" | grep -q "tool.*completed"; then
        # 工具執行完成（青色）
        TOOL_INFO=$(echo "$line" | grep -oP 'tool \w+ completed.*')
        echo -e "${CYAN}🔧 $TOOL_INFO${NC}"
    elif echo "$line" | grep -q "ERROR\|error"; then
        # 錯誤（紅色）
        echo -e "${RED}❌ $line${NC}"
    elif echo "$line" | grep -q "WARNING\|warning"; then
        # 警告（橙色）
        echo -e "${MAGENTA}⚠️  $line${NC}"
    elif echo "$line" | grep -q "Turn ended"; then
        # 回合結束（藍色）
        TURN_INFO=$(echo "$line" | grep -oP 'Turn ended:.*')
        echo -e "${BLUE}✅ $TURN_INFO${NC}"
        echo ""
    else
        # 其他訊息（灰色淡化）
        echo -e "\033[0;37m$line${NC}"
    fi
done
