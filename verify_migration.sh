#!/bin/bash

# Migration Verification Script
# Comprehensive verification of MSSQL to PostgreSQL migration

set -euo pipefail

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="$SCRIPT_DIR/logs"
REPORT_FILE="$LOG_DIR/verification_report_$(date +%Y%m%d_%H%M%S).txt"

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
BOLD='\033[1m'
NC='\033[0m' # No Color

# Create logs directory
mkdir -p "$LOG_DIR"

# Initialize report
echo "Migration Verification Report" > "$REPORT_FILE"
echo "Generated: $(date)" >> "$REPORT_FILE"
echo "==============================" >> "$REPORT_FILE"
echo "" >> "$REPORT_FILE"

# Logging functions
log() {
    echo -e "${BLUE}[$(date '+%H:%M:%S')]${NC} $1" | tee -a "$REPORT_FILE"
}

log_success() {
    echo -e "${GREEN}[$(date '+%H:%M:%S')] ✅ $1${NC}" | tee -a "$REPORT_FILE"
}

log_warning() {
    echo -e "${YELLOW}[$(date '+%H:%M:%S')] ⚠️  $1${NC}" | tee -a "$REPORT_FILE"
}

log_error() {
    echo -e "${RED}[$(date '+%H:%M:%S')] ❌ $1${NC}" | tee -a "$REPORT_FILE"
}

# Function to execute MSSQL query
execute_mssql_query() {
    local query="$1"
    docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "$query" 2>/dev/null | grep -v "^$" | head -1
}

# Function to execute PostgreSQL query
execute_postgres_query() {
    local query="$1"
    docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "$query" 2>/dev/null | xargs
}

# Function to check database connectivity
check_connectivity() {
    log "Checking database connectivity..."
    
    local mssql_connected=false
    local postgres_connected=false
    
    if docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -Q "SELECT 1" >/dev/null 2>&1; then
        mssql_connected=true
        log_success "MSSQL connection established"
    else
        log_error "Failed to connect to MSSQL"
    fi
    
    if docker exec postgres_sandbox pg_isready -h localhost -U $POSTGRES_USER >/dev/null 2>&1; then
        postgres_connected=true
        log_success "PostgreSQL connection established"
    else
        log_error "Failed to connect to PostgreSQL"
    fi
    
    if [ "$mssql_connected" = true ] && [ "$postgres_connected" = true ]; then
        return 0
    else
        return 1
    fi
}

# Function to verify table structures
verify_table_structures() {
    log "Verifying table structures..."
    
    local tables=("users" "products" "orders" "order_items" "product_reviews" "audit_logs" "inventory_movements" "user_sessions" "product_images")
    local structure_issues=0
    
    for table in "${tables[@]}"; do
        log "Checking table: $table"
        
        # Check if table exists in PostgreSQL
        local pg_table_exists=$(execute_postgres_query "SELECT COUNT(*) FROM information_schema.tables WHERE table_name = '$table' AND table_schema = 'public';")
        
        if [ "$pg_table_exists" = "1" ]; then
            log_success "Table $table exists in PostgreSQL"
            
            # Get column counts
            local mssql_columns=$(execute_mssql_query "SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = '$table'" 2>/dev/null || echo "0")
            local postgres_columns=$(execute_postgres_query "SELECT COUNT(*) FROM information_schema.columns WHERE table_name = '$table' AND table_schema = 'public';")
            
            if [ "$mssql_columns" = "$postgres_columns" ]; then
                log_success "Column count matches for $table ($mssql_columns columns)"
            else
                log_warning "Column count mismatch for $table: MSSQL=$mssql_columns, PostgreSQL=$postgres_columns"
                structure_issues=$((structure_issues + 1))
            fi
        else
            log_error "Table $table does not exist in PostgreSQL"
            structure_issues=$((structure_issues + 1))
        fi
    done
    
    echo "Structure verification completed with $structure_issues issues" >> "$REPORT_FILE"
    return $structure_issues
}

# Function to verify record counts
verify_record_counts() {
    log "Verifying record counts..."
    
    local tables=("users" "products" "orders" "order_items")
    local count_issues=0
    local total_mssql=0
    local total_postgres=0
    
    echo "" >> "$REPORT_FILE"
    echo "Record Count Verification:" >> "$REPORT_FILE"
    printf "%-15s | %-12s | %-12s | %s\n" "Table" "MSSQL" "PostgreSQL" "Status" >> "$REPORT_FILE"
    printf "%-15s-+-%-12s-+-%-12s-+-%s\n" "---------------" "------------" "------------" "--------" >> "$REPORT_FILE"
    
    for table in "${tables[@]}"; do
        local mssql_count=$(execute_mssql_query "SELECT COUNT(*) FROM $table" 2>/dev/null || echo "0")
        local postgres_count=$(execute_postgres_query "SELECT COUNT(*) FROM $table;" 2>/dev/null || echo "0")
        
        total_mssql=$((total_mssql + mssql_count))
        total_postgres=$((total_postgres + postgres_count))
        
        local status="MATCH"
        if [ "$mssql_count" != "$postgres_count" ]; then
            status="MISMATCH"
            count_issues=$((count_issues + 1))
            log_warning "Record count mismatch in $table: MSSQL=$mssql_count, PostgreSQL=$postgres_count"
        else
            log_success "Record count matches for $table: $mssql_count records"
        fi
        
        printf "%-15s | %12s | %12s | %s\n" "$table" "$mssql_count" "$postgres_count" "$status" >> "$REPORT_FILE"
    done
    
    # Check additional tables that might exist
    local additional_tables=("product_reviews" "audit_logs" "inventory_movements" "user_sessions" "product_images")
    
    for table in "${additional_tables[@]}"; do
        local mssql_count=$(execute_mssql_query "SELECT COUNT(*) FROM $table" 2>/dev/null || echo "0")
        local postgres_count=$(execute_postgres_query "SELECT COUNT(*) FROM $table;" 2>/dev/null || echo "0")
        
        if [ "$mssql_count" != "0" ] || [ "$postgres_count" != "0" ]; then
            total_mssql=$((total_mssql + mssql_count))
            total_postgres=$((total_postgres + postgres_count))
            
            local status="MATCH"
            if [ "$mssql_count" != "$postgres_count" ]; then
                status="MISMATCH"
                count_issues=$((count_issues + 1))
                log_warning "Record count mismatch in $table: MSSQL=$mssql_count, PostgreSQL=$postgres_count"
            else
                log_success "Record count matches for $table: $mssql_count records"
            fi
            
            printf "%-15s | %12s | %12s | %s\n" "$table" "$mssql_count" "$postgres_count" "$status" >> "$REPORT_FILE"
        fi
    done
    
    printf "%-15s-+-%-12s-+-%-12s-+-%s\n" "---------------" "------------" "------------" "--------" >> "$REPORT_FILE"
    printf "%-15s | %12s | %12s | %s\n" "TOTAL" "$total_mssql" "$total_postgres" "$([ $count_issues -eq 0 ] && echo "MATCH" || echo "ISSUES")" >> "$REPORT_FILE"
    
    echo "" >> "$REPORT_FILE"
    echo "Record count verification completed with $count_issues issues" >> "$REPORT_FILE"
    return $count_issues
}

# Function to verify data integrity
verify_data_integrity() {
    log "Verifying data integrity..."
    
    local integrity_issues=0
    
    echo "" >> "$REPORT_FILE"
    echo "Data Integrity Verification:" >> "$REPORT_FILE"
    
    # Check primary key constraints
    log "Checking primary key values..."
    
    # Verify user data samples
    local mssql_sample_user=$(execute_mssql_query "SELECT TOP 1 username FROM users ORDER BY user_id" 2>/dev/null || echo "")
    local postgres_sample_user=$(execute_postgres_query "SELECT username FROM users ORDER BY user_id LIMIT 1;" 2>/dev/null || echo "")
    
    if [ "$mssql_sample_user" = "$postgres_sample_user" ] && [ -n "$mssql_sample_user" ]; then
        log_success "Sample user data matches: $mssql_sample_user"
        echo "✅ Sample user data verified" >> "$REPORT_FILE"
    else
        log_warning "Sample user data mismatch or empty: MSSQL='$mssql_sample_user', PostgreSQL='$postgres_sample_user'"
        echo "⚠️ Sample user data mismatch" >> "$REPORT_FILE"
        integrity_issues=$((integrity_issues + 1))
    fi
    
    # Verify product data samples
    local mssql_sample_product=$(execute_mssql_query "SELECT TOP 1 name FROM products ORDER BY product_id" 2>/dev/null || echo "")
    local postgres_sample_product=$(execute_postgres_query "SELECT name FROM products ORDER BY product_id LIMIT 1;" 2>/dev/null || echo "")
    
    if [ "$mssql_sample_product" = "$postgres_sample_product" ] && [ -n "$mssql_sample_product" ]; then
        log_success "Sample product data matches: $mssql_sample_product"
        echo "✅ Sample product data verified" >> "$REPORT_FILE"
    else
        log_warning "Sample product data mismatch or empty: MSSQL='$mssql_sample_product', PostgreSQL='$postgres_sample_product'"
        echo "⚠️ Sample product data mismatch" >> "$REPORT_FILE"
        integrity_issues=$((integrity_issues + 1))
    fi
    
    # Check foreign key relationships
    log "Checking foreign key relationships..."
    
    local mssql_fk_orders=$(execute_mssql_query "SELECT COUNT(*) FROM orders o JOIN users u ON o.user_id = u.user_id" 2>/dev/null || echo "0")
    local postgres_fk_orders=$(execute_postgres_query "SELECT COUNT(*) FROM orders o JOIN users u ON o.user_id = u.user_id;" 2>/dev/null || echo "0")
    
    if [ "$mssql_fk_orders" = "$postgres_fk_orders" ]; then
        log_success "Foreign key relationship orders->users verified: $mssql_fk_orders matches"
        echo "✅ Orders-Users relationship verified" >> "$REPORT_FILE"
    else
        log_warning "Foreign key relationship mismatch orders->users: MSSQL=$mssql_fk_orders, PostgreSQL=$postgres_fk_orders"
        echo "⚠️ Orders-Users relationship mismatch" >> "$REPORT_FILE"
        integrity_issues=$((integrity_issues + 1))
    fi
    
    # Check data types and constraints
    log "Checking data constraints..."
    
    local mssql_null_emails=$(execute_mssql_query "SELECT COUNT(*) FROM users WHERE email IS NULL" 2>/dev/null || echo "0")
    local postgres_null_emails=$(execute_postgres_query "SELECT COUNT(*) FROM users WHERE email IS NULL;" 2>/dev/null || echo "0")
    
    if [ "$mssql_null_emails" = "0" ] && [ "$postgres_null_emails" = "0" ]; then
        log_success "Email NOT NULL constraint verified"
        echo "✅ Email constraints verified" >> "$REPORT_FILE"
    else
        log_warning "NULL email values found: MSSQL=$mssql_null_emails, PostgreSQL=$postgres_null_emails"
        echo "⚠️ Email constraint violations detected" >> "$REPORT_FILE"
        integrity_issues=$((integrity_issues + 1))
    fi
    
    echo "" >> "$REPORT_FILE"
    echo "Data integrity verification completed with $integrity_issues issues" >> "$REPORT_FILE"
    return $integrity_issues
}

# Function to verify database sizes
verify_database_sizes() {
    log "Verifying database sizes..."
    
    local mssql_size=$(docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "
    SELECT CAST(SUM(CAST(size as bigint)) * 8.0 / 1024 / 1024 AS DECIMAL(10,2)) AS SizeGB
    FROM sys.master_files 
    WHERE database_id = DB_ID('$MSSQL_DATABASE')
    " | tr -d ' ' | grep -E '^[0-9]+\.[0-9]+$' 2>/dev/null || echo "0.00")
    
    local postgres_size=$(docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "
    SELECT ROUND(pg_database_size('$POSTGRES_DATABASE')/1024.0/1024.0/1024.0, 2) AS size_gb;
    " 2>/dev/null | xargs || echo "0.00")
    
    local size_difference=0
    if (( $(echo "$mssql_size > 0" | bc -l) )); then
        size_difference=$(echo "scale=2; (($postgres_size - $mssql_size) / $mssql_size) * 100" | bc -l)
    fi
    
    echo "" >> "$REPORT_FILE"
    echo "Database Size Comparison:" >> "$REPORT_FILE"
    printf "Source (MSSQL):      %8.2f GB\n" "$mssql_size" >> "$REPORT_FILE"
    printf "Target (PostgreSQL): %8.2f GB\n" "$postgres_size" >> "$REPORT_FILE"
    printf "Size Difference:     %8.1f%%\n" "$size_difference" >> "$REPORT_FILE"
    
    if (( $(echo "$size_difference >= -10 && $size_difference <= 10" | bc -l) )); then
        log_success "Database sizes are within acceptable range (±10%): ${size_difference}%"
        echo "✅ Database sizes verified" >> "$REPORT_FILE"
        return 0
    else
        log_warning "Significant database size difference: ${size_difference}%"
        echo "⚠️ Significant size difference detected" >> "$REPORT_FILE"
        return 1
    fi
}

# Function to check indexes and constraints
verify_indexes_and_constraints() {
    log "Verifying indexes and constraints..."
    
    local index_issues=0
    
    echo "" >> "$REPORT_FILE"
    echo "Index and Constraint Verification:" >> "$REPORT_FILE"
    
    # Check if primary key indexes exist
    local tables=("users" "products" "orders" "order_items")
    
    for table in "${tables[@]}"; do
        local pg_pk_constraint=$(execute_postgres_query "
        SELECT COUNT(*) FROM information_schema.table_constraints 
        WHERE table_name = '$table' AND constraint_type = 'PRIMARY KEY' AND table_schema = 'public';
        " 2>/dev/null || echo "0")
        
        if [ "$pg_pk_constraint" = "1" ]; then
            log_success "Primary key constraint exists for $table"
            echo "✅ $table primary key verified" >> "$REPORT_FILE"
        else
            log_error "Primary key constraint missing for $table"
            echo "❌ $table primary key missing" >> "$REPORT_FILE"
            index_issues=$((index_issues + 1))
        fi
    done
    
    # Check foreign key constraints
    local fk_tables=("orders" "order_items")
    
    for table in "${fk_tables[@]}"; do
        local pg_fk_count=$(execute_postgres_query "
        SELECT COUNT(*) FROM information_schema.table_constraints 
        WHERE table_name = '$table' AND constraint_type = 'FOREIGN KEY' AND table_schema = 'public';
        " 2>/dev/null || echo "0")
        
        if [ "$pg_fk_count" -gt "0" ]; then
            log_success "Foreign key constraints exist for $table ($pg_fk_count constraints)"
            echo "✅ $table foreign keys verified ($pg_fk_count)" >> "$REPORT_FILE"
        else
            log_warning "No foreign key constraints found for $table"
            echo "⚠️ $table foreign keys missing" >> "$REPORT_FILE"
            index_issues=$((index_issues + 1))
        fi
    done
    
    echo "" >> "$REPORT_FILE"
    echo "Index and constraint verification completed with $index_issues issues" >> "$REPORT_FILE"
    return $index_issues
}

# Function to perform performance tests
perform_performance_tests() {
    log "Performing performance tests..."
    
    echo "" >> "$REPORT_FILE"
    echo "Performance Test Results:" >> "$REPORT_FILE"
    
    # Test simple SELECT query performance
    log "Testing SELECT query performance..."
    
    local postgres_start=$(date +%s%N)
    local postgres_result=$(execute_postgres_query "SELECT COUNT(*) FROM users;" 2>/dev/null || echo "0")
    local postgres_end=$(date +%s%N)
    local postgres_time=$(( (postgres_end - postgres_start) / 1000000 )) # Convert to milliseconds
    
    local mssql_start=$(date +%s%N)
    local mssql_result=$(execute_mssql_query "SELECT COUNT(*) FROM users" 2>/dev/null || echo "0")
    local mssql_end=$(date +%s%N)
    local mssql_time=$(( (mssql_end - mssql_start) / 1000000 )) # Convert to milliseconds
    
    echo "SELECT COUNT(*) FROM users:" >> "$REPORT_FILE"
    printf "  MSSQL:      %6d ms (result: %s)\n" "$mssql_time" "$mssql_result" >> "$REPORT_FILE"
    printf "  PostgreSQL: %6d ms (result: %s)\n" "$postgres_time" "$postgres_result" >> "$REPORT_FILE"
    
    log_success "Performance test completed - PostgreSQL: ${postgres_time}ms, MSSQL: ${mssql_time}ms"
    
    # Test JOIN query performance
    log "Testing JOIN query performance..."
    
    postgres_start=$(date +%s%N)
    postgres_result=$(execute_postgres_query "SELECT COUNT(*) FROM orders o JOIN users u ON o.user_id = u.user_id;" 2>/dev/null || echo "0")
    postgres_end=$(date +%s%N)
    postgres_time=$(( (postgres_end - postgres_start) / 1000000 ))
    
    mssql_start=$(date +%s%N)
    mssql_result=$(execute_mssql_query "SELECT COUNT(*) FROM orders o JOIN users u ON o.user_id = u.user_id" 2>/dev/null || echo "0")
    mssql_end=$(date +%s%N)
    mssql_time=$(( (mssql_end - mssql_start) / 1000000 ))
    
    echo "" >> "$REPORT_FILE"
    echo "SELECT COUNT(*) FROM orders JOIN users:" >> "$REPORT_FILE"
    printf "  MSSQL:      %6d ms (result: %s)\n" "$mssql_time" "$mssql_result" >> "$REPORT_FILE"
    printf "  PostgreSQL: %6d ms (result: %s)\n" "$postgres_time" "$postgres_result" >> "$REPORT_FILE"
    
    log_success "JOIN performance test completed"
    
    return 0
}

# Function to generate final verification summary
generate_summary() {
    local total_issues=$1
    
    echo "" >> "$REPORT_FILE"
    echo "VERIFICATION SUMMARY" >> "$REPORT_FILE"
    echo "===================" >> "$REPORT_FILE"
    
    if [ $total_issues -eq 0 ]; then
        echo "🎉 MIGRATION VERIFICATION PASSED" >> "$REPORT_FILE"
        echo "All checks completed successfully with no issues detected." >> "$REPORT_FILE"
        log_success "Migration verification PASSED - no issues detected"
    elif [ $total_issues -le 3 ]; then
        echo "⚠️ MIGRATION VERIFICATION PASSED WITH WARNINGS" >> "$REPORT_FILE"
        echo "Migration completed successfully with $total_issues minor issues." >> "$REPORT_FILE"
        log_warning "Migration verification PASSED with $total_issues warnings"
    else
        echo "❌ MIGRATION VERIFICATION FAILED" >> "$REPORT_FILE"
        echo "Migration completed with $total_issues issues that require attention." >> "$REPORT_FILE"
        log_error "Migration verification FAILED with $total_issues issues"
    fi
    
    echo "" >> "$REPORT_FILE"
    echo "Verification completed at: $(date)" >> "$REPORT_FILE"
    echo "Report saved to: $REPORT_FILE" >> "$REPORT_FILE"
    
    return $total_issues
}

# Main verification function
main() {
    echo -e "${BOLD}${BLUE}╔═══════════════════════════════════════════════════════════════╗"
    echo -e "║                  Migration Verification                      ║"
    echo -e "╚═══════════════════════════════════════════════════════════════╝${NC}"
    echo ""
    
    local total_issues=0
    
    # Check connectivity first
    if ! check_connectivity; then
        log_error "Database connectivity issues detected. Cannot proceed with verification."
        exit 1
    fi
    
    # Run verification tests
    verify_table_structures
    total_issues=$((total_issues + $?))
    
    verify_record_counts
    total_issues=$((total_issues + $?))
    
    verify_data_integrity
    total_issues=$((total_issues + $?))
    
    verify_database_sizes
    total_issues=$((total_issues + $?))
    
    verify_indexes_and_constraints
    total_issues=$((total_issues + $?))
    
    if [ "${SKIP_PERFORMANCE:-false}" != "true" ]; then
        perform_performance_tests
    fi
    
    # Generate summary
    generate_summary $total_issues
    
    echo ""
    log "Verification report saved to: $REPORT_FILE"
    
    if [ "${SHOW_REPORT:-false}" = "true" ]; then
        echo ""
        echo -e "${BOLD}Detailed Report:${NC}"
        cat "$REPORT_FILE"
    fi
    
    exit $total_issues
}

# Check prerequisites
if ! command -v bc >/dev/null 2>&1; then
    echo -e "${RED}Error: 'bc' command is required but not installed${NC}"
    echo "Please install bc: brew install bc (macOS) or apt-get install bc (Linux)"
    exit 1
fi

# Show usage if help is requested
if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Migration verification script for MSSQL to PostgreSQL migration"
    echo ""
    echo "Environment Variables:"
    echo "  SKIP_PERFORMANCE=true     Skip performance tests"
    echo "  SHOW_REPORT=true          Display full report at the end"
    echo ""
    echo "Examples:"
    echo "  $0                        # Run full verification"
    echo "  SKIP_PERFORMANCE=true $0  # Skip performance tests"
    echo "  SHOW_REPORT=true $0       # Show detailed report"
    exit 0
fi

# Run main function
main "$@"
