#!/usr/bin/env bash
# One-shot bootstrap for Kantilever.WarehouseService.
# Pulls images, starts infrastructure, builds the solution,
# initialises the database, and launches the web service.
# If .NET 10 SDK is not installed, Docker is used to build and run instead.
#
# Usage:
#   chmod +x Start.sh   (first time only)
#   ./Start.sh

set -euo pipefail

# ── helpers ───────────────────────────────────────────────────────────────────

step()  { echo ""; echo "==> $*"; }
info()  { echo "    $*"; }
error() { echo "[ERROR] $*" >&2; exit 1; }

container_is_running() {
    local state
    state=$(docker inspect --format '{{.State.Status}}' "$1" 2>/dev/null || true)
    [ "$state" = "running" ]
}

container_exists() {
    local id
    id=$(docker ps -aq --filter "name=^$1$" 2>/dev/null || true)
    [ -n "$id" ]
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── configuration ─────────────────────────────────────────────────────────────

POSTGRES_CONTAINER="warehouse-postgres"
RABBITMQ_CONTAINER="warehouse-rabbitmq"
SERVICE_CONTAINER="kantilever-warehouseservice-c"
DOCKER_NETWORK="warehouse-net"
POSTGRES_PASSWORD="Geheim_101"
POSTGRES_USER="postgres"
POSTGRES_DB="WarehouseDB"
SERVICE_PORT=5254
# Connection string used by Docker containers (host = container name on the network)
DB_CONN_DOCKER="Host=${POSTGRES_CONTAINER};Port=5432;Database=${POSTGRES_DB};Username=${POSTGRES_USER};Password=${POSTGRES_PASSWORD}"

# ── prerequisites ─────────────────────────────────────────────────────────────

step "Checking prerequisites"

command -v docker  >/dev/null 2>&1 || error "'docker' not found. Install Docker Desktop from https://www.docker.com/products/docker-desktop"

docker info >/dev/null 2>&1 || error "Docker daemon is not running. Start Docker Desktop first."

info "docker : $(docker --version)"

# Detect whether .NET 10 SDK is available
USE_DOCKER=false
if command -v dotnet >/dev/null 2>&1; then
    dotnet_version=$(dotnet --version 2>/dev/null || echo "")
    if [[ "$dotnet_version" == 10.* ]]; then
        info "dotnet : $dotnet_version  --> native build"
    else
        info "dotnet : $dotnet_version  --> not .NET 10, switching to Docker build mode"
        USE_DOCKER=true
    fi
else
    info "dotnet : not found  --> using Docker build mode"
    USE_DOCKER=true
fi

# ── pull images ───────────────────────────────────────────────────────────────

step "Pulling Docker images (postgres, rabbitmq:management)"
docker pull postgres:latest
docker pull rabbitmq:management
# ── Docker network ───────────────────────────────────────────────────

step "Ensuring Docker network ($DOCKER_NETWORK)"
docker network create "$DOCKER_NETWORK" 2>/dev/null || true
info "Network $DOCKER_NETWORK ready."
# ── start PostgreSQL ──────────────────────────────────────────────────────────

step "Starting PostgreSQL container ($POSTGRES_CONTAINER)"
if container_is_running "$POSTGRES_CONTAINER"; then
    info "Already running – skipping."
elif container_exists "$POSTGRES_CONTAINER"; then
    info "Container exists but stopped – starting."
    docker start "$POSTGRES_CONTAINER"
else
    docker run -d \
        --name "$POSTGRES_CONTAINER" \
        --network "$DOCKER_NETWORK" \
        -e POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
        -e POSTGRES_USER="$POSTGRES_USER" \
        -e POSTGRES_DB="$POSTGRES_DB" \
        -p 5432:5432 \
        postgres:latest
fi

# ── start RabbitMQ ────────────────────────────────────────────────────────────

step "Starting RabbitMQ container ($RABBITMQ_CONTAINER)"
if container_is_running "$RABBITMQ_CONTAINER"; then
    info "Already running – skipping."
elif container_exists "$RABBITMQ_CONTAINER"; then
    info "Container exists but stopped – starting."
    docker start "$RABBITMQ_CONTAINER"
else
    docker run -d \
        --name "$RABBITMQ_CONTAINER" \
        --network "$DOCKER_NETWORK" \
        -p 5672:5672 \
        -p 15672:15672 \
        rabbitmq:management
fi

# ── wait for PostgreSQL to be ready ──────────────────────────────────────────

step "Waiting for PostgreSQL to accept connections"
retries=20
for i in $(seq 1 $retries); do
    if docker exec "$POSTGRES_CONTAINER" pg_isready -U "$POSTGRES_USER" 2>/dev/null | grep -q "accepting connections"; then
        info "PostgreSQL is ready."
        break
    fi
    if [ "$i" -eq "$retries" ]; then
        error "PostgreSQL did not become ready in time."
    fi
    info "Waiting... ($i/$retries)"
    sleep 2
done

# ── check local NuGet feed ───────────────────────────────────────────────────

step "Checking local NuGet feed"
LOCAL_FEED="$SCRIPT_DIR/../_localFeed"
THUMPER_PKG="$LOCAL_FEED/Thumper.Core.1.1.1.nupkg"
if [ ! -f "$THUMPER_PKG" ]; then
    echo "[ERROR] Missing required package: _localFeed/Thumper.Core.1.1.1.nupkg" >&2
    echo "        Obtain this file from the course facilitator and place it in the '_localFeed' folder next to this solution." >&2
    exit 1
fi
info "Thumper.Core.1.1.1.nupkg found."

# ── build ─────────────────────────────────────────────────────────────────────

if [ "$USE_DOCKER" = true ]; then
    step "Building Docker images (no .NET 10 SDK detected)"
    cd "$SCRIPT_DIR"
    docker build -f Kantilever.WarehouseService/Dockerfile \
        -t kantilever-warehouseservice-i .
    docker build -f Kantilever.WarehouseService.Initialization/Dockerfile \
        -t kantilever-warehouseservice-init-i .
else
    step "Restoring & building solution"
    cd "$SCRIPT_DIR"
    dotnet build Kantilever.WarehouseService.sln -c Debug --nologo || error "Build failed."
fi

# ── initialise database ───────────────────────────────────────────────────────

if [ "$USE_DOCKER" = true ]; then
    step "Initialising database (Docker)"
    docker run --rm \
        --network "$DOCKER_NETWORK" \
        -e "WarehouseDB=$DB_CONN_DOCKER" \
        kantilever-warehouseservice-init-i || error "Database initialisation failed."
else
    step "Initialising database (schema + seed data)"
    cd "$SCRIPT_DIR"
    dotnet run --project Kantilever.WarehouseService.Initialization/Kantilever.WarehouseService.Initialization.csproj --no-build \
        || error "Database initialisation failed."
fi

# ── start web service ─────────────────────────────────────────────────────────

step "Starting WarehouseService on http://localhost:$SERVICE_PORT"
info "Swagger UI : http://localhost:$SERVICE_PORT/swagger"
info "RabbitMQ   : http://localhost:15672  (guest / guest)"
echo ""

if [ "$USE_DOCKER" = true ]; then
    docker rm -f "$SERVICE_CONTAINER" 2>/dev/null || true
    docker run -d \
        --name "$SERVICE_CONTAINER" \
        --network "$DOCKER_NETWORK" \
        -e "WarehouseDB=$DB_CONN_DOCKER" \
        -e "ASPNETCORE_ENVIRONMENT=Development" \
        -p "${SERVICE_PORT}:8080" \
        kantilever-warehouseservice-i
    info "Service running in background (Docker container: $SERVICE_CONTAINER)"
    echo "    To stop: docker stop $SERVICE_CONTAINER"
else
    echo "    Press Ctrl+C to stop."
    echo ""
    cd "$SCRIPT_DIR"
    dotnet run --project Kantilever.WarehouseService/Kantilever.WarehouseService.csproj --no-build
fi
