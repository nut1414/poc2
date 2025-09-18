#!/bin/bash

# Migration Monitoring Script
# Provides real-time monitoring of the MSSQL to PostgreSQL migration

set -euo pipefail

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="$SCRIPT_DIR/logs"
MONITOR_INTERVAL=10  # seconds

# Database connection details
MSSQL_HOST="localhost"
MSSQL_PORT="1433"
MSSQL_USER="sa"
MSSQL_PASSWORD="testPassword123"
MSSQL_DATABASE="master"

POSTGRES_HOST="localhost"
POSTGRES_PORT="5432"
POSTGRES_USER="postgres"
POSTGRES_PASSWORD="testPassword123"
POSTGRES_DATABASE="postgres"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# Create logs directory
mkdir -p "$LOG_DIR"

# Function to log with timestamp
log() {
    echo -e "${BLUE}[$(date '+%Y-%m-%d %H:%M:%S')]${NC} $1" | tee -a "$LOG_DIR/monitor.log"
}

# Function to get MSSQL database size
get_mssql_size() {
    docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "
    SELECT 
        CAST(SUM(CAST(size as bigint)) * 8.0 / 1024 / 1024 AS DECIMAL(10,2)) AS SizeGB
    FROM sys.master_files 
    WHERE database_id = DB_ID('$MSSQL_DATABASE')
    " | tr -d ' ' | grep -E '^[0-9]+\.[0-9]+$' 2>/dev/null || echo "0.00"
}

# Function to get PostgreSQL database size
get_postgres_size() {
    docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "
    SELECT ROUND(pg_database_size('$POSTGRES_DATABASE')/1024.0/1024.0/1024.0, 2) AS size_gb;
    " 2>/dev/null | xargs || echo "0.00"
}

# Function to get table record counts from MSSQL
get_mssql_table_counts() {
    docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "
    SELECT 'users:' + CAST((SELECT COUNT(*) FROM users) AS NVARCHAR(20)) +
           ',products:' + CAST((SELECT COUNT(*) FROM products) AS NVARCHAR(20)) +
           ',orders:' + CAST((SELECT COUNT(*) FROM orders) AS NVARCHAR(20)) +
           ',order_items:' + CAST((SELECT COUNT(*) FROM order_items) AS NVARCHAR(20)) +
           ',reviews:' + CAST(ISNULL((SELECT COUNT(*) FROM product_reviews), 0) AS NVARCHAR(20)) +
           ',audit_logs:' + CAST(ISNULL((SELECT COUNT(*) FROM audit_logs), 0) AS NVARCHAR(20))
    " 2>/dev/null | grep -E "users:" | head -1 || echo "users:0,products:0,orders:0,order_items:0,reviews:0,audit_logs:0"
}

# Function to get table record counts from PostgreSQL
get_postgres_table_counts() {
    docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "
    SELECT 'users:' || COALESCE((SELECT COUNT(*) FROM users), 0) ||
           ',products:' || COALESCE((SELECT COUNT(*) FROM products), 0) ||
           ',orders:' || COALESCE((SELECT COUNT(*) FROM orders), 0) ||
           ',order_items:' || COALESCE((SELECT COUNT(*) FROM order_items), 0) ||
           ',reviews:' || COALESCE((SELECT COUNT(*) FROM product_reviews), 0) ||
           ',audit_logs:' || COALESCE((SELECT COUNT(*) FROM audit_logs), 0);
    " 2>/dev/null | xargs | head -1 || echo "users:0,products:0,orders:0,order_items:0,reviews:0,audit_logs:0"
}

# Function to parse table counts
parse_table_counts() {
    local counts="$1"
    echo "$counts" | tr ',' '\n' | while IFS=':' read -r table count; do
        printf "%-12s: %12s\n" "$table" "$count"
    done
}

# Function to get PostgreSQL connection count
get_postgres_connections() {
    docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "
    SELECT COUNT(*) FROM pg_stat_activity WHERE datname = '$POSTGRES_DATABASE';
    " 2>/dev/null | xargs || echo "0"
}

# Function to get PostgreSQL activity
get_postgres_activity() {
    docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "
    SELECT 
        COALESCE(state, 'unknown') as state,
        COUNT(*) as count
    FROM pg_stat_activity 
    WHERE datname = '$POSTGRES_DATABASE' 
    GROUP BY state
    ORDER BY count DESC;
    " 2>/dev/null || echo "No activity data available"
}

# Function to check if databases are accessible
check_database_access() {
    local mssql_status="❌"
    local postgres_status="❌"
    
    if docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -Q "SELECT 1" >/dev/null 2>&1; then
        mssql_status="✅"
    fi
    
    if docker exec postgres_sandbox pg_isready -h localhost -U $POSTGRES_USER >/dev/null 2>&1; then
        postgres_status="✅"
    fi
    
    echo "MSSQL: $mssql_status  PostgreSQL: $postgres_status"
}

# Function to monitor system resources
monitor_system_resources() {
    echo -e "${CYAN}System Resources:${NC}"
    
    # Docker stats for database containers
    local stats=$(docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}" mssql_sandbox postgres_sandbox 2>/dev/null || echo "Container stats unavailable")
    echo "$stats"
    
    # Disk usage
    local disk_usage=$(df -h "$SCRIPT_DIR" | tail -1 | awk '{print "Disk Usage: " $3 " / " $2 " (" $5 " used)"}')
    echo "$disk_usage"
}

# Function to display migration progress
display_progress() {
    clear
    echo -e "${BOLD}${BLUE}╔═══════════════════════════════════════════════════════════════╗"
    echo -e "║                 Migration Monitor Dashboard                  ║"
    echo -e "╚═══════════════════════════════════════════════════════════════╝${NC}"
    echo ""
    
    # Database status
    echo -e "${BOLD}Database Status:${NC} $(check_database_access)"
    echo ""
    
    # Database sizes
    local mssql_size=$(get_mssql_size)
    local postgres_size=$(get_postgres_size)
    local transfer_percentage=0
    
    if (( $(echo "$mssql_size > 0" | bc -l) )); then
        transfer_percentage=$(echo "scale=1; ($postgres_size / $mssql_size) * 100" | bc -l)
    fi
    
    echo -e "${BOLD}Database Sizes:${NC}"
    printf "  Source (MSSQL):      %8.2f GB\n" "$mssql_size"
    printf "  Target (PostgreSQL): %8.2f GB\n" "$postgres_size"
    printf "  Transfer Progress:   %8.1f%%\n" "$transfer_percentage"
    echo ""
    
    # Progress bar
    local progress_chars=$(echo "$transfer_percentage / 2" | bc -l | cut -d'.' -f1)
    local progress_bar=""
    for ((i=0; i<50; i++)); do
        if [ $i -lt $progress_chars ]; then
            progress_bar="${progress_bar}█"
        else
            progress_bar="${progress_bar}░"
        fi
    done
    echo -e "${BOLD}Progress:${NC} [${GREEN}${progress_bar}${NC}] ${transfer_percentage}%"
    echo ""
    
    # Table record counts comparison
    echo -e "${BOLD}Record Counts Comparison:${NC}"
    local mssql_counts=$(get_mssql_table_counts)
    local postgres_counts=$(get_postgres_table_counts)
    
    echo "┌─────────────┬─────────────┬─────────────┬─────────────┐"
    echo "│ Table       │ MSSQL       │ PostgreSQL  │ Status      │"
    echo "├─────────────┼─────────────┼─────────────┼─────────────┤"
    
    # Parse and compare counts (compatible with older bash versions)
    local mssql_users=$(echo "$mssql_counts" | grep -o 'users:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local mssql_products=$(echo "$mssql_counts" | grep -o 'products:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local mssql_orders=$(echo "$mssql_counts" | grep -o 'orders:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local mssql_order_items=$(echo "$mssql_counts" | grep -o 'order_items:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local mssql_reviews=$(echo "$mssql_counts" | grep -o 'reviews:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local mssql_audit_logs=$(echo "$mssql_counts" | grep -o 'audit_logs:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    
    local postgres_users=$(echo "$postgres_counts" | grep -o 'users:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local postgres_products=$(echo "$postgres_counts" | grep -o 'products:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local postgres_orders=$(echo "$postgres_counts" | grep -o 'orders:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local postgres_order_items=$(echo "$postgres_counts" | grep -o 'order_items:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local postgres_reviews=$(echo "$postgres_counts" | grep -o 'reviews:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    local postgres_audit_logs=$(echo "$postgres_counts" | grep -o 'audit_logs:[0-9]*' | cut -d: -f2 | head -1 || echo "0")
    
    # Display each table comparison
    local tables="users:$mssql_users:$postgres_users products:$mssql_products:$postgres_products orders:$mssql_orders:$postgres_orders order_items:$mssql_order_items:$postgres_order_items reviews:$mssql_reviews:$postgres_reviews audit_logs:$mssql_audit_logs:$postgres_audit_logs"
    
    for table_data in $tables; do
        IFS=':' read -r table mssql_count postgres_count <<< "$table_data"
        local status="⏳"
        
        if [ "$mssql_count" -eq "$postgres_count" ] && [ "$mssql_count" -gt 0 ]; then
            status="✅"
        elif [ "$postgres_count" -gt 0 ] && [ "$postgres_count" -lt "$mssql_count" ]; then
            status="🔄"
        elif [ "$mssql_count" -eq 0 ] && [ "$postgres_count" -eq 0 ]; then
            status="⚪"
        elif [ "$postgres_count" -gt "$mssql_count" ]; then
            status="⚠️"
        fi
        
        printf "│ %-11s │ %11s │ %11s │ %-11s │\n" "$table" "$mssql_count" "$postgres_count" "$status"
    done
    
    echo "└─────────────┴─────────────┴─────────────┴─────────────┘"
    echo ""
    echo -e "${YELLOW}Legend: ✅ Complete  🔄 In Progress  ⏳ Pending  ⚪ Empty  ⚠️ Warning${NC}"
    echo ""
    
    # PostgreSQL connections and activity
    local pg_connections=$(get_postgres_connections)
    echo -e "${BOLD}PostgreSQL Activity:${NC}"
    echo "  Active Connections: $pg_connections"
    
    local pg_activity=$(get_postgres_activity)
    if [ "$pg_activity" != "No activity data available" ]; then
        echo "  Connection States:"
        echo "$pg_activity" | while IFS=$'\t' read -r state count; do
            printf "    %-12s: %s\n" "$state" "$count"
        done
    fi
    echo ""
    
    # System resources
    monitor_system_resources
    echo ""
    
    # Show recent log entries if available
    if [ -f "$LOG_DIR/pgloader_output.log" ]; then
        echo -e "${BOLD}Recent PGLoader Activity:${NC}"
        tail -3 "$LOG_DIR/pgloader_output.log" 2>/dev/null | sed 's/^/  /' || echo "  No recent activity"
        echo ""
    fi
    
    # Timestamp and next update
    echo -e "${BOLD}Last Update:${NC} $(date '+%Y-%m-%d %H:%M:%S')"
    echo -e "${BOLD}Next Update:${NC} in $MONITOR_INTERVAL seconds (Press Ctrl+C to exit)"
}

# Function for continuous monitoring
continuous_monitoring() {
    log "Starting continuous migration monitoring..."
    echo "Press Ctrl+C to stop monitoring"
    
    trap 'echo -e "\n${YELLOW}Monitoring stopped.${NC}"; exit 0' SIGINT SIGTERM
    
    while true; do
        display_progress
        sleep $MONITOR_INTERVAL
    done
}

# Function for one-time status check
single_status_check() {
    display_progress
    echo ""
    log "Status check completed at $(date '+%Y-%m-%d %H:%M:%S')"
}

# Function to show migration summary
show_migration_summary() {
    echo -e "${BOLD}${GREEN}Migration Summary Report${NC}"
    echo "=========================="
    echo ""
    
    local mssql_size=$(get_mssql_size)
    local postgres_size=$(get_postgres_size)
    local mssql_counts=$(get_mssql_table_counts)
    local postgres_counts=$(get_postgres_table_counts)
    
    echo "Source Database (MSSQL):"
    echo "  Size: ${mssql_size} GB"
    echo "  Records: $(echo "$mssql_counts" | tr ',' '\n' | cut -d':' -f2 | paste -sd+ | bc)"
    echo ""
    
    echo "Target Database (PostgreSQL):"
    echo "  Size: ${postgres_size} GB"
    echo "  Records: $(echo "$postgres_counts" | tr ',' '\n' | cut -d':' -f2 | paste -sd+ | bc)"
    echo ""
    
    echo "Migration Efficiency:"
    if (( $(echo "$mssql_size > 0" | bc -l) )); then
        local efficiency=$(echo "scale=2; ($postgres_size / $mssql_size) * 100" | bc -l)
        echo "  Data Transfer: ${efficiency}%"
    else
        echo "  Data Transfer: N/A (source empty)"
    fi
    
    echo ""
    echo "Table-wise Verification:"
    parse_table_counts "$mssql_counts" | while read -r line; do
        echo "  MSSQL  $line"
    done
    echo ""
    parse_table_counts "$postgres_counts" | while read -r line; do
        echo "  PostgreSQL $line"
    done
}

# Main function
main() {
    case "${1:-monitor}" in
        "monitor" | "--monitor" | "-m")
            continuous_monitoring
            ;;
        "status" | "--status" | "-s")
            single_status_check
            ;;
        "summary" | "--summary" | "-r")
            show_migration_summary
            ;;
        "--help" | "-h")
            echo "Usage: $0 [OPTION]"
            echo ""
            echo "Migration monitoring and status tool"
            echo ""
            echo "Options:"
            echo "  monitor, -m     Start continuous monitoring (default)"
            echo "  status, -s      Show current status once"
            echo "  summary, -r     Show migration summary report"
            echo "  --help, -h      Show this help message"
            echo ""
            echo "Examples:"
            echo "  $0              # Start continuous monitoring"
            echo "  $0 status       # Show current status"
            echo "  $0 summary      # Show summary report"
            ;;
        *)
            echo "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
}

# Check prerequisites
if ! command -v bc >/dev/null 2>&1; then
    echo -e "${RED}Error: 'bc' command is required but not installed${NC}"
    echo "Please install bc: brew install bc (macOS) or apt-get install bc (Linux)"
    exit 1
fi

# Run main function
main "$@"
