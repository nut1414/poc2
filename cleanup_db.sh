#!/bin/bash

# Database Cleanup Script
# Provides various levels of cleanup for the migration simulation environment

set -euo pipefail

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="$SCRIPT_DIR/logs"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# Logging functions
log() {
    echo -e "${BLUE}[$(date '+%Y-%m-%d %H:%M:%S')]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[$(date '+%Y-%m-%d %H:%M:%S')] ✅ $1${NC}"
}

log_warning() {
    echo -e "${YELLOW}[$(date '+%Y-%m-%d %H:%M:%S')] ⚠️  $1${NC}"
}

log_error() {
    echo -e "${RED}[$(date '+%Y-%m-%d %H:%M:%S')] ❌ $1${NC}"
}

# Function to check if command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Function to check if Docker is running
check_docker() {
    if ! command_exists docker; then
        log_error "Docker is not installed or not in PATH"
        return 1
    fi
    
    if ! docker info >/dev/null 2>&1; then
        log_error "Docker daemon is not running"
        return 1
    fi
    
    return 0
}

# Function to show current status
show_status() {
    log "Current system status:"
    echo ""
    
    # Check containers
    if check_docker; then
        echo -e "${BOLD}Containers:${NC}"
        if docker ps -a --format "table {{.Names}}\t{{.Image}}\t{{.Status}}" | grep -E "(mssql_sandbox|postgres_sandbox)" 2>/dev/null; then
            docker ps -a --format "table {{.Names}}\t{{.Image}}\t{{.Status}}" | grep -E "(mssql_sandbox|postgres_sandbox)"
        else
            echo "  No migration containers found"
        fi
        echo ""
        
        echo -e "${BOLD}Volumes:${NC}"
        if docker volume ls --format "table {{.Name}}\t{{.Driver}}" | grep -E "(poc2_|mssql_data|postgres_data)" 2>/dev/null; then
            docker volume ls --format "table {{.Name}}\t{{.Driver}}" | grep -E "(poc2_|mssql_data|postgres_data)"
        else
            echo "  No migration volumes found"
        fi
        echo ""
        
        echo -e "${BOLD}Networks:${NC}"
        if docker network ls --format "table {{.Name}}\t{{.Driver}}" | grep "poc2_default" 2>/dev/null; then
            docker network ls --format "table {{.Name}}\t{{.Driver}}" | grep "poc2_default"
        else
            echo "  No migration networks found"
        fi
        echo ""
    else
        log_warning "Docker not available - cannot check container status"
    fi
    
    # Check log files
    echo -e "${BOLD}Log Files:${NC}"
    if [ -d "$LOG_DIR" ] && [ "$(ls -A $LOG_DIR 2>/dev/null)" ]; then
        ls -lah "$LOG_DIR"
    else
        echo "  No log files found"
    fi
    echo ""
}

# Function to stop containers
stop_containers() {
    log "Stopping migration containers..."
    
    if ! check_docker; then
        return 1
    fi
    
    # Stop containers using docker-compose if available
    if [ -f "$SCRIPT_DIR/docker-compose.yml" ]; then
        if command_exists docker-compose; then
            docker-compose stop 2>/dev/null || true
            log_success "Containers stopped via docker-compose"
        else
            # Manually stop containers
            docker stop mssql_sandbox postgres_sandbox 2>/dev/null || true
            log_success "Containers stopped manually"
        fi
    else
        # Manually stop containers
        docker stop mssql_sandbox postgres_sandbox 2>/dev/null || true
        log_success "Containers stopped manually"
    fi
}

# Function to remove containers
remove_containers() {
    log "Removing migration containers..."
    
    if ! check_docker; then
        return 1
    fi
    
    # Remove containers
    docker rm -f mssql_sandbox postgres_sandbox 2>/dev/null || true
    log_success "Containers removed"
}

# Function to remove volumes
remove_volumes() {
    log "Removing migration volumes..."
    
    if ! check_docker; then
        return 1
    fi
    
    # Remove volumes using docker-compose if available
    if [ -f "$SCRIPT_DIR/docker-compose.yml" ]; then
        if command_exists docker-compose; then
            docker-compose down -v 2>/dev/null || true
        fi
    fi
    
    # Remove volumes manually (in case docker-compose didn't work)
    local volumes_to_remove="poc2_mssql_data poc2_postgres_data"
    for volume in $volumes_to_remove; do
        if docker volume inspect "$volume" >/dev/null 2>&1; then
            docker volume rm "$volume" 2>/dev/null || true
            log_success "Removed volume: $volume"
        fi
    done
    
    # Remove any orphaned volumes
    local orphaned_volumes=$(docker volume ls -q --filter "dangling=true" | grep -E "(poc2|mssql|postgres)" 2>/dev/null || echo "")
    if [ -n "$orphaned_volumes" ]; then
        echo "$orphaned_volumes" | xargs docker volume rm 2>/dev/null || true
        log_success "Removed orphaned volumes"
    fi
}

# Function to remove networks
remove_networks() {
    log "Removing migration networks..."
    
    if ! check_docker; then
        return 1
    fi
    
    # Remove network
    docker network rm poc2_default 2>/dev/null || true
    log_success "Networks removed"
}

# Function to clean log files
clean_logs() {
    log "Cleaning log files..."
    
    if [ -d "$LOG_DIR" ]; then
        local log_count=$(find "$LOG_DIR" -name "*.log" -o -name "*.txt" -o -name "*.load" 2>/dev/null | wc -l)
        
        if [ "$log_count" -gt 0 ]; then
            # Archive logs if requested
            if [ "${ARCHIVE_LOGS:-false}" = "true" ]; then
                local archive_name="logs_backup_$(date +%Y%m%d_%H%M%S).tar.gz"
                tar -czf "$SCRIPT_DIR/$archive_name" -C "$LOG_DIR" . 2>/dev/null || true
                log_success "Logs archived to: $archive_name"
            fi
            
            # Remove log files
            find "$LOG_DIR" -name "*.log" -delete 2>/dev/null || true
            find "$LOG_DIR" -name "*.txt" -delete 2>/dev/null || true
            find "$LOG_DIR" -name "*.load" -delete 2>/dev/null || true
            
            log_success "Log files cleaned ($log_count files removed)"
        else
            log_success "No log files to clean"
        fi
    else
        log_success "No log directory found"
    fi
}

# Function to clean Docker system
clean_docker_system() {
    log "Cleaning Docker system..."
    
    if ! check_docker; then
        return 1
    fi
    
    # Clean unused containers, networks, images, and optionally volumes
    if [ "${DEEP_CLEAN:-false}" = "true" ]; then
        docker system prune -a --volumes -f 2>/dev/null || true
        log_success "Deep Docker system clean completed"
    else
        docker system prune -f 2>/dev/null || true
        log_success "Docker system clean completed"
    fi
}

# Function to perform quick cleanup
quick_cleanup() {
    log "Performing quick cleanup..."
    echo ""
    
    stop_containers
    remove_containers
    remove_networks
    
    log_success "Quick cleanup completed"
}

# Function to perform full cleanup
full_cleanup() {
    log "Performing full cleanup..."
    echo ""
    
    stop_containers
    remove_containers
    remove_volumes
    remove_networks
    clean_logs
    
    log_success "Full cleanup completed"
}

# Function to perform deep cleanup
deep_cleanup() {
    log "Performing deep cleanup..."
    echo ""
    
    stop_containers
    remove_containers
    remove_volumes
    remove_networks
    clean_logs
    clean_docker_system
    
    log_success "Deep cleanup completed"
}

# Function to show help
show_help() {
    echo -e "${BOLD}Database Cleanup Script${NC}"
    echo "Cleanup tool for the MSSQL to PostgreSQL migration simulation"
    echo ""
    echo -e "${BOLD}Usage:${NC}"
    echo "  $0 [OPTION]"
    echo ""
    echo -e "${BOLD}Options:${NC}"
    echo "  status, -s           Show current system status"
    echo "  quick, -q           Quick cleanup (stop containers, remove containers and networks)"
    echo "  full, -f            Full cleanup (containers, volumes, networks, logs)"
    echo "  deep, -d            Deep cleanup (full + Docker system cleanup)"
    echo "  stop                Stop containers only"
    echo "  logs                Clean log files only"
    echo "  --help, -h          Show this help message"
    echo ""
    echo -e "${BOLD}Environment Variables:${NC}"
    echo "  ARCHIVE_LOGS=true   Archive logs before deletion"
    echo "  DEEP_CLEAN=true     Include Docker system cleanup (for deep option)"
    echo ""
    echo -e "${BOLD}Examples:${NC}"
    echo "  $0 status           # Show current status"
    echo "  $0 quick            # Quick cleanup"
    echo "  $0 full             # Full cleanup"
    echo "  ARCHIVE_LOGS=true $0 full  # Full cleanup with log archiving"
    echo "  DEEP_CLEAN=true $0 deep    # Deep cleanup including Docker system"
    echo ""
    echo -e "${BOLD}Cleanup Levels:${NC}"
    echo "  • ${YELLOW}Quick${NC}: Stops and removes containers/networks (keeps data)"
    echo "  • ${YELLOW}Full${NC}:  Removes everything including data volumes and logs"
    echo "  • ${YELLOW}Deep${NC}:  Full cleanup + Docker system cleanup (frees all Docker space)"
}

# Function to confirm destructive operations
confirm_action() {
    local action="$1"
    
    if [ "${FORCE:-false}" = "true" ]; then
        return 0
    fi
    
    echo -e "${YELLOW}Warning: This will $action${NC}"
    echo -e "${YELLOW}This action cannot be undone!${NC}"
    echo ""
    read -p "Are you sure you want to continue? (y/N): " -n 1 -r
    echo ""
    
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        log "Operation cancelled by user"
        exit 0
    fi
}

# Main function
main() {
    # Banner
    echo -e "${BOLD}${BLUE}╔═══════════════════════════════════════════════════════════════╗"
    echo -e "║                    Database Cleanup Tool                     ║"
    echo -e "╚═══════════════════════════════════════════════════════════════╝${NC}"
    echo ""
    
    case "${1:-help}" in
        "status" | "-s" | "--status")
            show_status
            ;;
        "quick" | "-q" | "--quick")
            confirm_action "stop and remove containers and networks"
            quick_cleanup
            ;;
        "full" | "-f" | "--full")
            confirm_action "remove ALL migration data including volumes and logs"
            full_cleanup
            ;;
        "deep" | "-d" | "--deep")
            confirm_action "remove ALL migration data AND clean Docker system"
            DEEP_CLEAN=true deep_cleanup
            ;;
        "stop" | "--stop")
            stop_containers
            ;;
        "logs" | "--logs")
            clean_logs
            ;;
        "help" | "--help" | "-h")
            show_help
            ;;
        *)
            log_error "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
    
    echo ""
    log_success "Cleanup operation completed successfully!"
}

# Handle interruption
trap 'echo -e "\n${YELLOW}Cleanup interrupted by user${NC}"; exit 1' SIGINT SIGTERM

# Run main function
main "$@"

