#!/usr/bin/env bash
# =============================================================================
#  ServerSort Addon — Installation Script for Pterodactyl Panel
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
BACKUP_DIR=""
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIGRATION_DEST_NAME=""

success() { echo -e "${GREEN}  [✓]${NC} $1"; }
error()   { echo -e "${RED}  [✗]${NC} $1" >&2; }
warning() { echo -e "${YELLOW}  [!]${NC} $1"; }
info()    { echo -e "${BLUE}  [i]${NC} $1"; }
step()    { echo -e "\n${CYAN}${BOLD}══════════════════════════════════════════════${NC}"; \
            echo -e "${CYAN}${BOLD}  →  $1${NC}"; \
            echo -e "${CYAN}${BOLD}══════════════════════════════════════════════${NC}"; }
header()  { echo -e "\n${BOLD}$1${NC}"; }

rollback() {
    local exit_code=$?
    echo ""
    error "Error detected! Starting automatic rollback..."

    if [[ -z "$BACKUP_DIR" || ! -d "$BACKUP_DIR" ]]; then
        warning "No backup found. Cannot perform automatic rollback."
        error "Please restore the original panel files manually."
        exit $exit_code
    fi

    warning "Restoring original files from backup..."

    local restored=0
    while IFS= read -r -d '' backup_file; do
        local rel_path="${backup_file#$BACKUP_DIR/}"
        [[ "$rel_path" == "panel_dir.txt" ]] && continue
        [[ "$rel_path" == "migration_name.txt" ]] && continue

        local target="$PANEL_DIR/$rel_path"
        mkdir -p "$(dirname "$target")"
        cp "$backup_file" "$target"
        warning "  Restored: $rel_path"
        ((restored++)) || true
    done < <(find "$BACKUP_DIR" -type f -print0)

    local new_files=(
        "$PANEL_DIR/app/Models/ServerSortOrder.php"
        "$PANEL_DIR/app/Http/Controllers/Api/Client/ServerSortController.php"
    )
    if [[ -n "$MIGRATION_DEST_NAME" ]]; then
        new_files+=("$PANEL_DIR/database/migrations/$MIGRATION_DEST_NAME")
    fi

    for f in "${new_files[@]}"; do
        if [[ -f "$f" ]]; then
            rm -f "$f"
            warning "  Removed: ${f#$PANEL_DIR/}"
        fi
    done

    echo ""
    warning "Rollback complete. The panel has been restored to its previous state."
    warning "Check the error above and fix it before trying again."
    exit $exit_code
}

trap 'rollback' ERR

check_root() {
    step "Checking permissions"
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root or with sudo."
        error "Example: sudo bash install.sh"
        exit 1
    fi
    success "Running with root privileges."
}

find_panel_dir() {
    step "Locating Pterodactyl panel directory"

    local candidates=(
        "/var/www/pterodactyl"
        "/var/www/panel"
        "/var/www/html/pterodactyl"
        "/srv/pterodactyl"
        "/opt/pterodactyl"
    )

    for dir in "${candidates[@]}"; do
        if [[ -d "$dir" && -f "$dir/artisan" && -f "$dir/composer.json" ]]; then
            PANEL_DIR="$dir"
            success "Panel found automatically at: ${BOLD}$PANEL_DIR${NC}"
            return
        fi
    done

    warning "Panel not found in standard locations."
    echo -e "${YELLOW}  Searched paths:${NC}"
    for d in "${candidates[@]}"; do echo "    - $d"; done
    echo ""
    read -rp "  Enter the path to the panel directory: " PANEL_DIR

    if [[ -z "$PANEL_DIR" ]]; then
        error "No path provided."
        exit 1
    fi

    PANEL_DIR="${PANEL_DIR%/}"
}

verify_panel() {
    step "Verifying Pterodactyl installation"

    if [[ ! -f "$PANEL_DIR/artisan" ]]; then
        error "'artisan' not found in: $PANEL_DIR"
        exit 1
    fi

    if [[ ! -f "$PANEL_DIR/composer.json" ]]; then
        error "'composer.json' not found in: $PANEL_DIR"
        exit 1
    fi

    if ! grep -qi "pterodactyl" "$PANEL_DIR/composer.json" 2>/dev/null; then
        error "This directory does not appear to be a Pterodactyl panel ('pterodactyl' not found in composer.json)."
        exit 1
    fi

    local required_dirs=(
        "app/Http/Controllers/Api/Client"
        "app/Models"
        "database/migrations"
        "routes"
        "resources/scripts/components/dashboard"
    )

    for dir in "${required_dirs[@]}"; do
        if [[ ! -d "$PANEL_DIR/$dir" ]]; then
            error "Required directory not found: $PANEL_DIR/$dir"
            error "Is this really a Pterodactyl panel?"
            exit 1
        fi
    done

    if [[ ! -f "$PANEL_DIR/routes/api-client.php" ]]; then
        error "File not found: routes/api-client.php"
        exit 1
    fi

    if [[ ! -f "$PANEL_DIR/app/Http/Controllers/Api/Client/ClientController.php" ]]; then
        error "File not found: app/Http/Controllers/Api/Client/ClientController.php"
        exit 1
    fi

    if [[ ! -f "$PANEL_DIR/resources/scripts/components/dashboard/DashboardContainer.tsx" ]]; then
        error "File not found: resources/scripts/components/dashboard/DashboardContainer.tsx"
        exit 1
    fi

    success "Pterodactyl panel verified at: $PANEL_DIR"
}

check_already_installed() {
    step "Checking if the addon is already installed"

    local already=false

    if grep -q "\[ServerSort Addon\]" "$PANEL_DIR/routes/api-client.php" 2>/dev/null; then
        already=true
    fi

    if [[ -f "$PANEL_DIR/app/Models/ServerSortOrder.php" ]]; then
        already=true
    fi

    if "$already"; then
        warning "The ServerSort addon appears to already be installed."
        echo ""
        read -rp "  Do you want to reinstall anyway? This may duplicate patches. [y/N]: " confirm
        if [[ ! "$confirm" =~ ^[yY]$ ]]; then
            info "Installation cancelled. The addon is already installed."
            exit 0
        fi
        warning "Proceeding with forced reinstall..."
    else
        success "Addon not installed. Proceeding with clean installation."
    fi
}

create_backup() {
    step "Creating backup of original files"

    BACKUP_DIR="$SCRIPT_DIR/backups/$TIMESTAMP"
    mkdir -p "$BACKUP_DIR"

    local files_to_backup=(
        "routes/api-client.php"
        "app/Http/Controllers/Api/Client/ClientController.php"
        "resources/scripts/components/dashboard/DashboardContainer.tsx"
        "package.json"
    )

    if [[ -f "$PANEL_DIR/yarn.lock" ]]; then
        files_to_backup+=("yarn.lock")
    fi

    local backed_up=0
    for rel_path in "${files_to_backup[@]}"; do
        local src="$PANEL_DIR/$rel_path"
        if [[ -f "$src" ]]; then
            local dest="$BACKUP_DIR/$rel_path"
            mkdir -p "$(dirname "$dest")"
            cp "$src" "$dest"
            success "  Backed up: $rel_path"
            ((backed_up++)) || true
        else
            warning "  Not found (skipped): $rel_path"
        fi
    done

    echo "$PANEL_DIR" > "$BACKUP_DIR/panel_dir.txt"

    success "Backup created at: $BACKUP_DIR  ($backed_up files)"
    info "This backup will be used for automatic rollback if anything fails."
}

install_php_files() {
    step "Installing PHP addon files"

    local migration_src="$SCRIPT_DIR/files/migration/create_server_sort_orders_table.php"
    if [[ ! -f "$migration_src" ]]; then
        error "Migration file not found at: $migration_src"
        exit 1
    fi

    if ls "$PANEL_DIR/database/migrations/"*"_create_server_sort_orders_table.php" &>/dev/null; then
        warning "Migration create_server_sort_orders_table already exists, skipping copy."
        MIGRATION_DEST_NAME=$(basename "$(ls "$PANEL_DIR/database/migrations/"*"_create_server_sort_orders_table.php" | head -1)")
    else
        MIGRATION_DEST_NAME="$(date +%Y_%m_%d_%H%M%S)_create_server_sort_orders_table.php"
        cp "$migration_src" "$PANEL_DIR/database/migrations/$MIGRATION_DEST_NAME"
        success "Migration installed: $MIGRATION_DEST_NAME"
    fi

    echo "$MIGRATION_DEST_NAME" > "$BACKUP_DIR/migration_name.txt"

    local model_dest="$PANEL_DIR/app/Models/ServerSortOrder.php"
    if [[ -f "$model_dest" ]]; then
        warning "ServerSortOrder.php already exists, overwriting."
    fi
    cp "$SCRIPT_DIR/files/models/ServerSortOrder.php" "$model_dest"
    success "Model installed: app/Models/ServerSortOrder.php"

    local ctrl_dest="$PANEL_DIR/app/Http/Controllers/Api/Client/ServerSortController.php"
    if [[ -f "$ctrl_dest" ]]; then
        warning "ServerSortController.php already exists, overwriting."
    fi
    cp "$SCRIPT_DIR/files/controllers/ServerSortController.php" "$ctrl_dest"
    success "Controller installed: app/Http/Controllers/Api/Client/ServerSortController.php"
}

patch_routes() {
    step "Patching routes/api-client.php"

    local routes_file="$PANEL_DIR/routes/api-client.php"

    if grep -q "\[ServerSort Addon\]" "$routes_file"; then
        warning "Addon routes already present in api-client.php, skipping."
        return
    fi

    cat > /tmp/_serversort_patch_routes.py << 'PYEOF'
import sys

routes_file = sys.argv[1]

with open(routes_file, 'r') as f:
    content = f.read()

if '[ServerSort Addon]' in content:
    sys.exit(0)

old = "Route::get('/permissions', [Client\\ClientController::class, 'permissions']);"
new = (
    "Route::get('/permissions', [Client\\ClientController::class, 'permissions']);\n"
    "\n"
    "// [ServerSort Addon]\n"
    "Route::patch('/servers/sort', [Client\\ServerSortController::class, 'update'])->name('api:client.servers.sort');\n"
    "// [ServerSort Addon End]"
)

if old not in content:
    print(f"ERROR: Pattern not found in {routes_file}", file=sys.stderr)
    sys.exit(1)

content = content.replace(old, new, 1)

with open(routes_file, 'w') as f:
    f.write(content)

print("OK")
PYEOF

    local result
    result=$(python3 /tmp/_serversort_patch_routes.py "$routes_file" 2>&1)
    rm -f /tmp/_serversort_patch_routes.py

    if [[ "$result" == *"ERROR"* ]]; then
        error "Failed to patch routes/api-client.php: $result"
        exit 1
    fi

    if grep -q "\[ServerSort Addon\]" "$routes_file"; then
        success "Sort route added to routes/api-client.php"
    else
        error "Could not verify patch in routes/api-client.php"
        exit 1
    fi
}

patch_client_controller() {
    step "Patching ClientController.php (database sort order)"

    local ctrl_file="$PANEL_DIR/app/Http/Controllers/Api/Client/ClientController.php"

    if grep -q "\[ServerSort Addon\]" "$ctrl_file"; then
        warning "ClientController.php is already patched, skipping."
        return
    fi

    cat > /tmp/_serversort_patch_ctrl.py << 'PYEOF'
import sys

ctrl_file = sys.argv[1]

with open(ctrl_file, 'r') as f:
    content = f.read()

if '[ServerSort Addon]' in content:
    sys.exit(0)

old = "Server::query()->with($this->getIncludesForTransformer($transformer, ['node']))"
new = (
    "Server::query()->with($this->getIncludesForTransformer($transformer, ['node']))\n"
    "            // [ServerSort Addon]\n"
    "            ->leftJoin('server_sort_orders', function ($join) use ($user) {\n"
    "                $join->on('servers.id', '=', 'server_sort_orders.server_id')\n"
    "                     ->where('server_sort_orders.user_id', '=', $user->id);\n"
    "            })\n"
    "            ->orderByRaw('ISNULL(server_sort_orders.sort_order) ASC')\n"
    "            ->orderBy('server_sort_orders.sort_order', 'asc')\n"
    "            ->orderBy('servers.id', 'asc')\n"
    "            ->select('servers.*')\n"
    "            // [ServerSort Addon End]"
)

if old not in content:
    print("ERROR: Pattern not found. The file may be from a different panel version.", file=sys.stderr)
    sys.exit(1)

content = content.replace(old, new, 1)

with open(ctrl_file, 'w') as f:
    f.write(content)

print("OK")
PYEOF

    local result
    result=$(python3 /tmp/_serversort_patch_ctrl.py "$ctrl_file" 2>&1)
    rm -f /tmp/_serversort_patch_ctrl.py

    if [[ "$result" == *"ERROR"* ]]; then
        error "Failed to patch ClientController.php:"
        error "$result"
        error ""
        error "Manual fix: add the LEFT JOIN by hand in:"
        error "  $ctrl_file"
        error "See README.md for detailed instructions."
        exit 1
    fi

    if grep -q "\[ServerSort Addon\]" "$ctrl_file"; then
        success "LEFT JOIN with sort_order added to ClientController.php"
    else
        error "Could not verify patch in ClientController.php"
        exit 1
    fi
}

patch_dashboard() {
    step "Installing DashboardContainer.tsx with drag & drop"

    local tsx_src="$SCRIPT_DIR/files/frontend/DashboardContainer.tsx"
    local tsx_dest="$PANEL_DIR/resources/scripts/components/dashboard/DashboardContainer.tsx"

    if [[ ! -f "$tsx_src" ]]; then
        error "Source file not found: $tsx_src"
        exit 1
    fi

    if grep -q "\[ServerSort Addon\]" "$tsx_dest" 2>/dev/null; then
        warning "DashboardContainer.tsx already contains the addon, overwriting."
    fi

    cp "$tsx_src" "$tsx_dest"
    success "DashboardContainer.tsx installed with drag & drop support (@dnd-kit)"
}

install_yarn_deps() {
    step "Installing frontend dependencies (@dnd-kit)"

    if ! command -v yarn &>/dev/null; then
        error "yarn is not installed."
        error "Install Node.js and yarn before continuing:"
        error "  npm install -g yarn"
        exit 1
    fi

    local yarn_version
    yarn_version=$(yarn --version 2>/dev/null || echo "unknown")
    info "yarn version: $yarn_version"

    if [[ -d "$PANEL_DIR/node_modules/@dnd-kit/core" ]]; then
        warning "@dnd-kit/core is already in node_modules, skipping yarn add."
        warning "If you encounter issues, run manually:"
        warning "  cd $PANEL_DIR && yarn add @dnd-kit/core @dnd-kit/sortable @dnd-kit/utilities"
        return
    fi

    info "Installing @dnd-kit/core @dnd-kit/sortable @dnd-kit/utilities..."
    (
        cd "$PANEL_DIR"
        yarn add @dnd-kit/core @dnd-kit/sortable @dnd-kit/utilities --silent 2>&1 | \
            while IFS= read -r line; do info "  yarn: $line"; done
    )

    if [[ -d "$PANEL_DIR/node_modules/@dnd-kit/core" ]]; then
        success "@dnd-kit dependencies installed successfully."
    else
        error "Could not verify installation of @dnd-kit/core."
        exit 1
    fi
}

build_frontend() {
    step "Building frontend (yarn build:production)"
    info "This may take several minutes..."

    (
        cd "$PANEL_DIR"
        yarn build:production 2>&1 | tail -20 | \
            while IFS= read -r line; do info "  $line"; done
    )

    success "Frontend built successfully."
}

run_migration() {
    step "Running database migration"

    (
        cd "$PANEL_DIR"
        php artisan migrate --force 2>&1 | \
            while IFS= read -r line; do info "  $line"; done
    )

    success "Migration complete: server_sort_orders table created."
}

optimize_panel() {
    step "Optimizing panel (php artisan optimize)"

    (
        cd "$PANEL_DIR"
        php artisan optimize 2>&1 | \
            while IFS= read -r line; do info "  $line"; done
    )

    success "Panel cache cleared and optimized."
}

print_summary() {
    echo ""
    echo -e "${GREEN}${BOLD}"
    echo "  ╔══════════════════════════════════════════════════════╗"
    echo "  ║       ✓  ServerSort Addon installed successfully      ║"
    echo "  ╚══════════════════════════════════════════════════════╝"
    echo -e "${NC}"

    echo -e "${BOLD}  Summary of changes applied:${NC}"
    echo ""
    echo -e "  ${GREEN}✓${NC} Migration created:      database/migrations/$MIGRATION_DEST_NAME"
    echo -e "  ${GREEN}✓${NC} Model installed:        app/Models/ServerSortOrder.php"
    echo -e "  ${GREEN}✓${NC} Controller installed:   app/Http/Controllers/Api/Client/ServerSortController.php"
    echo -e "  ${GREEN}✓${NC} Route added:            PATCH /api/client/servers/sort"
    echo -e "  ${GREEN}✓${NC} ClientController:       LEFT JOIN with sort_order added"
    echo -e "  ${GREEN}✓${NC} DashboardContainer.tsx: Drag & drop integrated via @dnd-kit"
    echo -e "  ${GREEN}✓${NC} Dependencies:           @dnd-kit/core @dnd-kit/sortable @dnd-kit/utilities"
    echo -e "  ${GREEN}✓${NC} Frontend built"
    echo -e "  ${GREEN}✓${NC} Panel optimized"
    echo ""
    echo -e "  ${BLUE}Backup saved at:${NC} $BACKUP_DIR"
    echo ""
    echo -e "  ${BOLD}The addon is ready. Users can now drag and drop their"
    echo -e "  servers on the dashboard to reorder them.${NC}"
    echo ""
    echo -e "  To uninstall: ${CYAN}sudo bash $SCRIPT_DIR/uninstall.sh${NC}"
    echo ""
}

main() {
    echo ""
    echo -e "${CYAN}${BOLD}"
    echo "  ╔══════════════════════════════════════════════════════╗"
    echo "  ║       ServerSort Addon — Installation v1.0.0         ║"
    echo "  ║       Drag & drop server reordering for Pterodactyl  ║"
    echo "  ╚══════════════════════════════════════════════════════╝"
    echo -e "${NC}"

    check_root
    find_panel_dir
    verify_panel
    check_already_installed
    create_backup
    install_php_files
    patch_routes
    patch_client_controller
    patch_dashboard
    install_yarn_deps
    build_frontend
    run_migration
    optimize_panel
    print_summary
}

main "$@"
