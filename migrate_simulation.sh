#!/bin/bash

# MSSQL to PostgreSQL Migration Simulation Script
# Simulates migration of 10-20GB of data using PGloader

set -e  # Exit on any error

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="$SCRIPT_DIR/logs"
DATA_SIZE_GB=${1:-15}  # Default 15GB, can be overridden
BATCH_SIZE=100000      # Records per batch for data generation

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
NC='\033[0m' # No Color

# Logging function
log() {
    echo -e "${BLUE}[$(date '+%Y-%m-%d %H:%M:%S')]${NC} $1" | tee -a "$LOG_DIR/migration.log"
}

log_success() {
    echo -e "${GREEN}[$(date '+%Y-%m-%d %H:%M:%S')] SUCCESS:${NC} $1" | tee -a "$LOG_DIR/migration.log"
}

log_warning() {
    echo -e "${YELLOW}[$(date '+%Y-%m-%d %H:%M:%S')] WARNING:${NC} $1" | tee -a "$LOG_DIR/migration.log"
}

log_error() {
    echo -e "${RED}[$(date '+%Y-%m-%d %H:%M:%S')] ERROR:${NC} $1" | tee -a "$LOG_DIR/migration.log"
}

# Create logs directory
mkdir -p "$LOG_DIR"

# Banner
echo -e "${BLUE}"
cat << "EOF"
╔═══════════════════════════════════════════════════════════════╗
║                 MSSQL → PostgreSQL Migration                 ║
║                     Simulation Script                        ║
╚═══════════════════════════════════════════════════════════════╝
EOF
echo -e "${NC}"

log "Starting migration simulation for ${DATA_SIZE_GB}GB of data"

# Function to check if command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Function to wait for database to be ready
wait_for_database() {
    local db_type=$1
    local max_attempts=60
    local attempt=0
    
    log "Waiting for $db_type database to be ready..."
    
    if [ "$db_type" = "mssql" ]; then
        while [ $attempt -lt $max_attempts ]; do
            if docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -Q "SELECT 1" >/dev/null 2>&1; then
                log_success "MSSQL database is ready!"
                return 0
            fi
            sleep 5
            ((attempt++))
        done
    elif [ "$db_type" = "postgres" ]; then
        while [ $attempt -lt $max_attempts ]; do
            if docker exec postgres_sandbox pg_isready -h localhost -U $POSTGRES_USER >/dev/null 2>&1; then
                log_success "PostgreSQL database is ready!"
                return 0
            fi
            sleep 5
            ((attempt++))
        done
    fi
    
    log_error "Database $db_type failed to start within expected time"
    exit 1
}

# Function to get database size
get_mssql_size() {
    docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "
    SELECT 
        CAST(SUM(size) * 8.0 / 1024 / 1024 AS DECIMAL(10,2)) AS SizeGB
    FROM sys.master_files 
    WHERE database_id = DB_ID('$MSSQL_DATABASE')
    " | tr -d ' ' | grep -E '^[0-9]+\.[0-9]+$'
}

get_postgres_size() {
    docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "
    SELECT ROUND(pg_database_size('$POSTGRES_DATABASE')/1024/1024/1024.0, 2) AS size_gb;
    " | xargs
}

# Function to check prerequisites
check_prerequisites() {
    log "Checking prerequisites..."
    
    if ! command_exists docker; then
        log_error "Docker is not installed or not in PATH"
        exit 1
    fi
    
    if ! command_exists docker-compose; then
        log_error "Docker Compose is not installed or not in PATH"
        exit 1
    fi
    
    # Check if PGloader is available (we'll use it in a container)
    log "Prerequisites check completed successfully"
}

# Function to start databases
start_databases() {
    log "Starting database containers..."
    
    # Stop any existing containers
    docker-compose down -v 2>/dev/null || true
    
    # Start containers
    docker-compose up -d
    
    # Wait for databases to be ready
    wait_for_database "mssql"
    wait_for_database "postgres"
    
    log_success "Database containers are running and ready"
}

# Function to generate test data
generate_test_data() {
    log "Generating ${DATA_SIZE_GB}GB of test data in MSSQL..."
    
    # Calculate approximate number of records needed
    # Assuming ~1KB per record on average
    local total_records=$((DATA_SIZE_GB * 1024 * 1024))
    local users_count=$((total_records / 100))      # 1% users
    local products_count=$((total_records / 50))    # 2% products  
    local orders_count=$((total_records / 10))      # 10% orders
    local order_items_count=$((total_records * 87 / 100))  # 87% order items
    
    log "Estimated records: Users=$users_count, Products=$products_count, Orders=$orders_count, OrderItems=$order_items_count"
    
    # Generate data in batches
    local current_batch=0
    local total_batches=$(((users_count + BATCH_SIZE - 1) / BATCH_SIZE))
    
    # Generate users
    log "Generating users data..."
    for ((batch = 0; batch < total_batches; batch++)); do
        local start_id=$((batch * BATCH_SIZE + 1))
        local end_id=$(((batch + 1) * BATCH_SIZE))
        if [ $end_id -gt $users_count ]; then
            end_id=$users_count
        fi
        
        docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -Q "
        DECLARE @i INT = $start_id;
        WHILE @i <= $end_id
        BEGIN
            INSERT INTO users (username, email) VALUES 
            (CONCAT('user_', @i), CONCAT('user_', @i, '@example.com'));
            SET @i = @i + 1;
        END
        " >/dev/null
        
        echo -ne "\rGenerating users: $((batch + 1))/$total_batches batches completed"
    done
    echo ""
    
    # Generate products with larger descriptions to increase size
    log "Generating products data..."
    total_batches=$(((products_count + BATCH_SIZE - 1) / BATCH_SIZE))
    for ((batch = 0; batch < total_batches; batch++)); do
        local start_id=$((batch * BATCH_SIZE + 1))
        local end_id=$(((batch + 1) * BATCH_SIZE))
        if [ $end_id -gt $products_count ]; then
            end_id=$products_count
        fi
        
        docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -Q "
        DECLARE @i INT = $start_id;
        WHILE @i <= $end_id
        BEGIN
            INSERT INTO products (name, description, price, stock) VALUES 
            (CONCAT('Product_', @i), 
             CONCAT('This is a detailed description for product ', @i, '. ', REPLICATE('Lorem ipsum dolor sit amet, consectetur adipiscing elit. ', 10)),
             ROUND(RAND() * 1000 + 10, 2),
             FLOOR(RAND() * 1000) + 1);
            SET @i = @i + 1;
        END
        " >/dev/null
        
        echo -ne "\rGenerating products: $((batch + 1))/$total_batches batches completed"
    done
    echo ""
    
    # Generate orders
    log "Generating orders data..."
    total_batches=$(((orders_count + BATCH_SIZE - 1) / BATCH_SIZE))
    for ((batch = 0; batch < total_batches; batch++)); do
        local start_id=$((batch * BATCH_SIZE + 1))
        local end_id=$(((batch + 1) * BATCH_SIZE))
        if [ $end_id -gt $orders_count ]; then
            end_id=$orders_count
        fi
        
        docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -Q "
        DECLARE @i INT = $start_id;
        WHILE @i <= $end_id
        BEGIN
            INSERT INTO orders (user_id, total_amount) VALUES 
            (FLOOR(RAND() * $users_count) + 1,
             ROUND(RAND() * 5000 + 100, 2));
            SET @i = @i + 1;
        END
        " >/dev/null
        
        echo -ne "\rGenerating orders: $((batch + 1))/$total_batches batches completed"
    done
    echo ""
    
    # Generate order items
    log "Generating order items data..."
    total_batches=$(((order_items_count + BATCH_SIZE - 1) / BATCH_SIZE))
    for ((batch = 0; batch < total_batches; batch++)); do
        local start_id=$((batch * BATCH_SIZE + 1))
        local end_id=$(((batch + 1) * BATCH_SIZE))
        if [ $end_id -gt $order_items_count ]; then
            end_id=$order_items_count
        fi
        
        docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -Q "
        DECLARE @i INT = $start_id;
        WHILE @i <= $end_id
        BEGIN
            INSERT INTO order_items (order_id, product_id, quantity, price) VALUES 
            (FLOOR(RAND() * $orders_count) + 1,
             FLOOR(RAND() * $products_count) + 1,
             FLOOR(RAND() * 10) + 1,
             ROUND(RAND() * 1000 + 10, 2));
            SET @i = @i + 1;
        END
        " >/dev/null
        
        echo -ne "\rGenerating order items: $((batch + 1))/$total_batches batches completed"
    done
    echo ""
    
    local actual_size=$(get_mssql_size)
    log_success "Test data generation completed. Actual database size: ${actual_size}GB"
}

# Function to perform migration using PGloader
perform_migration() {
    log "Starting migration using PGloader..."
    
    local start_time=$(date +%s)
    
    # Create PGloader configuration
    cat > "$LOG_DIR/pgloader_config.load" << EOF
LOAD DATABASE
    FROM mssql://sa:testPassword123@mssql_sandbox:1433/master
    INTO postgresql://postgres:testPassword123@postgres_sandbox:5432/postgres
    
WITH 
    include drop,
    create tables,
    create indexes,
    reset sequences,
    batch rows = 25000,
    batch size = 100MB,
    prefetch rows = 100000

SET
    work_mem to '256MB',
    maintenance_work_mem to '512MB'

CAST 
    type int identity to serial,
    type nvarchar to varchar,
    type datetimeoffset to timestamptz

BEFORE LOAD DO
    \$\$ DROP SCHEMA IF EXISTS public CASCADE; \$\$,
    \$\$ CREATE SCHEMA public; \$\$;
EOF
    
    # Run PGloader in Docker container with network access to databases
    log "Running PGloader migration..."
    docker run --rm -it \
        --network poc2_default \
        -v "$LOG_DIR:/logs" \
        dimitri/pgloader:latest \
        pgloader /logs/pgloader_config.load > "$LOG_DIR/pgloader_output.log" 2>&1 &
    
    local pgloader_pid=$!
    
    # Monitor migration progress
    while kill -0 $pgloader_pid 2>/dev/null; do
        sleep 10
        local current_size=$(get_postgres_size 2>/dev/null || echo "0.00")
        local elapsed=$(($(date +%s) - start_time))
        log "Migration in progress... PostgreSQL size: ${current_size}GB, Elapsed: ${elapsed}s"
    done
    
    wait $pgloader_pid
    local exit_code=$?
    
    local end_time=$(date +%s)
    local total_time=$((end_time - start_time))
    
    if [ $exit_code -eq 0 ]; then
        log_success "Migration completed successfully in ${total_time} seconds"
    else
        log_error "Migration failed with exit code $exit_code"
        cat "$LOG_DIR/pgloader_output.log"
        exit 1
    fi
}

# Function to verify migration
verify_migration() {
    log "Verifying migration results..."
    
    # Get record counts from MSSQL
    log "Getting MSSQL record counts..."
    local mssql_users=$(docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "SELECT COUNT(*) FROM users" | tr -d ' ' | grep -E '^[0-9]+$')
    local mssql_products=$(docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "SELECT COUNT(*) FROM products" | tr -d ' ' | grep -E '^[0-9]+$')
    local mssql_orders=$(docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "SELECT COUNT(*) FROM orders" | tr -d ' ' | grep -E '^[0-9]+$')
    local mssql_order_items=$(docker exec mssql_sandbox /opt/mssql-tools18/bin/sqlcmd -S localhost -U $MSSQL_USER -P $MSSQL_PASSWORD -C -d $MSSQL_DATABASE -h -1 -Q "SELECT COUNT(*) FROM order_items" | tr -d ' ' | grep -E '^[0-9]+$')
    
    # Get record counts from PostgreSQL
    log "Getting PostgreSQL record counts..."
    local pg_users=$(docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "SELECT COUNT(*) FROM users;" | xargs)
    local pg_products=$(docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "SELECT COUNT(*) FROM products;" | xargs)
    local pg_orders=$(docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "SELECT COUNT(*) FROM orders;" | xargs)
    local pg_order_items=$(docker exec postgres_sandbox psql -U $POSTGRES_USER -d $POSTGRES_DATABASE -t -c "SELECT COUNT(*) FROM order_items;" | xargs)
    
    # Compare counts
    log "Migration verification results:"
    echo "┌─────────────────┬─────────────┬─────────────┬──────────────┐"
    echo "│ Table           │ MSSQL       │ PostgreSQL  │ Status       │"
    echo "├─────────────────┼─────────────┼─────────────┼──────────────┤"
    printf "│ %-15s │ %-11s │ %-11s │ %-12s │\n" "users" "$mssql_users" "$pg_users" "$([ "$mssql_users" = "$pg_users" ] && echo "✓ MATCH" || echo "✗ MISMATCH")"
    printf "│ %-15s │ %-11s │ %-11s │ %-12s │\n" "products" "$mssql_products" "$pg_products" "$([ "$mssql_products" = "$pg_products" ] && echo "✓ MATCH" || echo "✗ MISMATCH")"
    printf "│ %-15s │ %-11s │ %-11s │ %-12s │\n" "orders" "$mssql_orders" "$pg_orders" "$([ "$mssql_orders" = "$pg_orders" ] && echo "✓ MATCH" || echo "✗ MISMATCH")"
    printf "│ %-15s │ %-11s │ %-11s │ %-12s │\n" "order_items" "$mssql_order_items" "$pg_order_items" "$([ "$mssql_order_items" = "$pg_order_items" ] && echo "✓ MATCH" || echo "✗ MISMATCH")"
    echo "└─────────────────┴─────────────┴─────────────┴──────────────┘"
    
    # Check if all counts match
    if [ "$mssql_users" = "$pg_users" ] && [ "$mssql_products" = "$pg_products" ] && [ "$mssql_orders" = "$pg_orders" ] && [ "$mssql_order_items" = "$pg_order_items" ]; then
        log_success "Data verification passed - all record counts match!"
    else
        log_warning "Data verification found mismatches in record counts"
    fi
    
    # Get final database sizes
    local mssql_size=$(get_mssql_size)
    local pg_size=$(get_postgres_size)
    
    log "Final database sizes:"
    log "  MSSQL: ${mssql_size}GB"
    log "  PostgreSQL: ${pg_size}GB"
}

# Function to cleanup
cleanup() {
    log "Cleaning up..."
    if [ "${KEEP_CONTAINERS:-false}" != "true" ]; then
        docker-compose down -v
        log "Database containers stopped and volumes removed"
    else
        log "Keeping containers running (KEEP_CONTAINERS=true)"
    fi
}

# Main execution
main() {
    local start_time=$(date +%s)
    
    # Trap to ensure cleanup on exit
    trap cleanup EXIT
    
    check_prerequisites
    start_databases
    generate_test_data
    perform_migration
    verify_migration
    
    local end_time=$(date +%s)
    local total_time=$((end_time - start_time))
    
    log_success "Migration simulation completed successfully!"
    log "Total execution time: $((total_time / 60)) minutes and $((total_time % 60)) seconds"
    log "Logs are available in: $LOG_DIR"
    
    echo -e "${GREEN}"
    cat << "EOF"
╔═══════════════════════════════════════════════════════════════╗
║                    MIGRATION COMPLETED!                      ║
╚═══════════════════════════════════════════════════════════════╝
EOF
    echo -e "${NC}"
}

# Show usage if help is requested
if [ "$1" = "--help" ] || [ "$1" = "-h" ]; then
    echo "Usage: $0 [DATA_SIZE_GB]"
    echo ""
    echo "MSSQL to PostgreSQL Migration Simulation Script"
    echo ""
    echo "Arguments:"
    echo "  DATA_SIZE_GB    Target size of test data in GB (default: 15)"
    echo ""
    echo "Environment Variables:"
    echo "  KEEP_CONTAINERS Set to 'true' to keep containers running after migration"
    echo ""
    echo "Examples:"
    echo "  $0              # Migrate 15GB of data"
    echo "  $0 20           # Migrate 20GB of data"
    echo "  KEEP_CONTAINERS=true $0 10    # Migrate 10GB and keep containers"
    exit 0
fi

# Run main function
main "$@"
