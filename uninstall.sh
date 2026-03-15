#!/usr/bin/env bash
# =============================================================================
#  ServerSort Addon — Uninstall Script for Pterodactyl Panel
#  Version: 1.0.0
# =============================================================================

set -eE

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

PANEL_DIR=""
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR=""

success() { echo -e "${GREEN}  [✓]${NC} $1"; }
error()   { echo -e "${RED}  [✗]${NC} $1" >&2; }
warning() { echo -e "${YELLOW}  [!]${NC} $1"; }
info()    { echo -e "${BLUE}  [i]${NC} $1"; }
step()    { echo -e "\n${CYAN}${BOLD}══════════════════════════════════════════════${NC}"; \
            echo -e "${CYAN}${BOLD}  →  $1${NC}"; \
            echo -e "${CYAN}${BOLD}══════════════════════════════════════════════${NC}"; }

check_root() {
    step "Checking permissions"
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root or with sudo."
        exit 1
    fi
    success "Running with root privileges."
}

find_panel_dir() {
    step "Locating panel directory"

    local latest_backup
    latest_backup=$(ls -t "$SCRIPT_DIR/backups/" 2>/dev/null | head -1 || true)

    if [[ -n "$latest_backup" && -f "$SCRIPT_DIR/backups/$latest_backup/panel_dir.txt" ]]; then
        PANEL_DIR=$(cat "$SCRIPT_DIR/backups/$latest_backup/panel_dir.txt")
        BACKUP_DIR="$SCRIPT_DIR/backups/$latest_backup"
        info "Panel directory read from backup: $PANEL_DIR"
        info "Backup to use for restoration: $BACKUP_DIR"
    fi

    if [[ -z "$PANEL_DIR" || ! -f "$PANEL_DIR/artisan" ]]; then
        warning "Could not determine the panel directory automatically."
        read -rp "  Enter the path to the panel directory: " PANEL_DIR
        PANEL_DIR="${PANEL_DIR%/}"
    fi

    if [[ ! -f "$PANEL_DIR/artisan" ]]; then
        error "Invalid directory: $PANEL_DIR"
        exit 1
    fi

    success "Panel located at: $PANEL_DIR"
}

check_installed() {
    step "Checking addon installation"

    local found=false

    if grep -q "\[ServerSort Addon\]" "$PANEL_DIR/routes/api-client.php" 2>/dev/null; then
        found=true
    fi
    if [[ -f "$PANEL_DIR/app/Models/ServerSortOrder.php" ]]; then
        found=true
    fi
    if [[ -f "$PANEL_DIR/app/Http/Controllers/Api/Client/ServerSortController.php" ]]; then
        found=true
    fi

    if ! "$found"; then
        warning "No ServerSort addon components detected."
        read -rp "  Do you want to proceed with uninstall anyway? [y/N]: " confirm
        if [[ ! "$confirm" =~ ^[yY]$ ]]; then
            info "Uninstall cancelled."
            exit 0
        fi
    else
        success "ServerSort addon detected. Proceeding with uninstall."
    fi
}

restore_files() {
    step "Restoring original files"

    if [[ -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]]; then
        info "Restoring from backup: $BACKUP_DIR"

        local files_to_restore=(
            "routes/api-client.php"
            "app/Http/Controllers/Api/Client/ClientController.php"
            "resources/scripts/components/dashboard/DashboardContainer.tsx"
            "package.json"
        )

        if [[ -f "$BACKUP_DIR/yarn.lock" ]]; then
            files_to_restore+=("yarn.lock")
        fi

        for rel_path in "${files_to_restore[@]}"; do
            local backup_file="$BACKUP_DIR/$rel_path"
            local target="$PANEL_DIR/$rel_path"
            if [[ -f "$backup_file" ]]; then
                cp "$backup_file" "$target"
                success "  Restored: $rel_path"
            else
                warning "  No backup for: $rel_path — reverting by markers instead"
                revert_by_markers "$target"
            fi
        done

    else
        warning "No backup found. Reverting changes using [ServerSort Addon] markers..."

        revert_by_markers "$PANEL_DIR/routes/api-client.php"
        revert_by_markers "$PANEL_DIR/app/Http/Controllers/Api/Client/ClientController.php"
        revert_by_markers "$PANEL_DIR/resources/scripts/components/dashboard/DashboardContainer.tsx"
    fi
}

revert_by_markers() {
    local target_file="$1"
    if [[ ! -f "$target_file" ]]; then
        warning "  File not found, skipping: $target_file"
        return
    fi

    if ! grep -q "\[ServerSort Addon\]" "$target_file" 2>/dev/null; then
        info "  No markers found in: ${target_file#$PANEL_DIR/}"
        return
    fi

    cat > /tmp/_serversort_unpatch.py << 'PYEOF'
import sys
import re

target_file = sys.argv[1]

with open(target_file, 'r') as f:
    content = f.read()

if '[ServerSort Addon]' not in content:
    sys.exit(0)

# Remove blocks between // [ServerSort Addon] ... // [ServerSort Addon End]
# Works for both PHP and TypeScript (both use // comments)
content = re.sub(
    r'[ \t]*// \[ServerSort Addon\].*?// \[ServerSort Addon End\]\n?',
    '',
    content,
    flags=re.DOTALL
)

# Clean up any extra blank lines left behind
content = re.sub(r'\n{3,}', '\n\n', content)

with open(target_file, 'w') as f:
    f.write(content)

print("OK")
PYEOF

    local result
    result=$(python3 /tmp/_serversort_unpatch.py "$target_file" 2>&1)
    rm -f /tmp/_serversort_unpatch.py

    if [[ "$result" == "OK" ]]; then
        success "  Markers removed from: ${target_file#$PANEL_DIR/}"
    else
        warning "  Could not auto-revert: ${target_file#$PANEL_DIR/}"
        warning "  Please remove [ServerSort Addon] blocks from this file manually."
    fi
}

remove_addon_files() {
    step "Removing addon files"

    # Model
    local model_file="$PANEL_DIR/app/Models/ServerSortOrder.php"
    if [[ -f "$model_file" ]]; then
        rm -f "$model_file"
        success "Removed: app/Models/ServerSortOrder.php"
    else
        warning "Not found (already removed?): app/Models/ServerSortOrder.php"
    fi

    local ctrl_file="$PANEL_DIR/app/Http/Controllers/Api/Client/ServerSortController.php"
    if [[ -f "$ctrl_file" ]]; then
        rm -f "$ctrl_file"
        success "Removed: app/Http/Controllers/Api/Client/ServerSortController.php"
    else
        warning "Not found (already removed?): ServerSortController.php"
    fi
}

rollback_migration() {
    step "Rolling back database migration"

    local migration_file=""

    if [[ -n "$BACKUP_DIR" && -f "$BACKUP_DIR/migration_name.txt" ]]; then
        local migration_name
        migration_name=$(cat "$BACKUP_DIR/migration_name.txt")
        migration_file="$PANEL_DIR/database/migrations/$migration_name"
    fi

    if [[ -z "$migration_file" || ! -f "$migration_file" ]]; then
        migration_file=$(ls "$PANEL_DIR/database/migrations/"*"_create_server_sort_orders_table.php" 2>/dev/null | head -1 || true)
    fi

    if [[ -z "$migration_file" || ! -f "$migration_file" ]]; then
        warning "Migration file for server_sort_orders not found."
        warning "If the table still exists in the database, remove it manually:"
        warning "  DROP TABLE server_sort_orders;"
        return
    fi

    local migration_basename
    migration_basename=$(basename "$migration_file")
    info "Rolling back migration: $migration_basename"

    (
        cd "$PANEL_DIR"
        php artisan migrate:rollback \
            --path="database/migrations/$migration_basename" \
            --force 2>&1 | \
            while IFS= read -r line; do info "  $line"; done
    )

    rm -f "$migration_file"
    success "Migration rolled back and file removed: $migration_basename"
}

build_frontend() {
    step "Rebuilding frontend (yarn build:production)"
    info "This may take several minutes..."

    if ! command -v yarn &>/dev/null; then
        warning "yarn not found. Build manually with:"
        warning "  cd $PANEL_DIR && yarn build:production"
        return
    fi

    (
        cd "$PANEL_DIR"
        yarn build:production 2>&1 | tail -20 | \
            while IFS= read -r line; do info "  $line"; done
    )

    success "Frontend rebuilt."
}

optimize_panel() {
    step "Optimizing panel (php artisan optimize)"

    (
        cd "$PANEL_DIR"
        php artisan optimize 2>&1 | \
            while IFS= read -r line; do info "  $line"; done
    )

    success "Panel cache cleared."
}

print_summary() {
    echo ""
    echo -e "${GREEN}${BOLD}"
    echo "  ╔══════════════════════════════════════════════════════╗"
    echo "  ║      ✓  ServerSort Addon uninstalled successfully     ║"
    echo "  ╚══════════════════════════════════════════════════════╝"
    echo -e "${NC}"

    echo -e "${BOLD}  Actions performed:${NC}"
    echo ""
    echo -e "  ${GREEN}✓${NC} Original files restored (routes, controller, dashboard)"
    echo -e "  ${GREEN}✓${NC} ServerSortOrder.php model removed"
    echo -e "  ${GREEN}✓${NC} ServerSortController.php controller removed"
    echo -e "  ${GREEN}✓${NC} Migration rolled back and file deleted"
    echo -e "  ${GREEN}✓${NC} Frontend rebuilt"
    echo -e "  ${GREEN}✓${NC} Panel optimized"
    echo ""
    echo -e "  ${YELLOW}Note:${NC} The 'server_sort_orders' table has been dropped from the database."
    echo -e "  ${YELLOW}Note:${NC} Backup folders in $SCRIPT_DIR/backups/ were NOT deleted."
    echo ""
    echo -e "  The ServerSort addon has been completely uninstalled."
    echo ""
}

main() {
    echo ""
    echo -e "${CYAN}${BOLD}"
    echo "  ╔══════════════════════════════════════════════════════╗"
    echo "  ║       ServerSort Addon — Uninstall v1.0.0             ║"
    echo "  ╚══════════════════════════════════════════════════════╝"
    echo -e "${NC}"

    echo -e "  ${RED}${BOLD}WARNING: This will remove the addon and all its data.${NC}"
    echo ""
    read -rp "  Are you sure you want to uninstall ServerSort? [y/N]: " confirm
    if [[ ! "$confirm" =~ ^[yY]$ ]]; then
        info "Uninstall cancelled by user."
        exit 0
    fi

    check_root
    find_panel_dir
    check_installed
    restore_files
    remove_addon_files
    rollback_migration
    build_frontend
    optimize_panel
    print_summary
}

main "$@"
