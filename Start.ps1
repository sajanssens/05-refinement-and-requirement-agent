#Requires -Version 5.1
<#
.SYNOPSIS
    One-shot bootstrap for Kantilever.WarehouseService.
    Pulls images, starts infrastructure, builds the solution,
    initialises the database, and launches the web service.
    If .NET 10 SDK is not installed, Docker is used to build and run instead.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── helpers ──────────────────────────────────────────────────────────────────

function Write-Step([string]$msg) {
    Write-Host ""
    Write-Host "==> $msg" -ForegroundColor Cyan
}

function Assert-Command([string]$cmd, [string]$hint) {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
        Write-Host "[ERROR] '$cmd' not found. $hint" -ForegroundColor Red
        exit 1
    }
}

function Container-IsRunning([string]$name) {
    try {
        $state = docker inspect --format '{{.State.Status}}' $name 2>&1
        return ($state -eq 'running')
    } catch {
        return $false
    }
}

function Container-Exists([string]$name) {
    try {
        docker inspect $name 2>&1 | Out-Null
        return $true
    } catch {
        return $false
    }
}

# ── prerequisites ─────────────────────────────────────────────────────────────

Write-Step "Checking prerequisites"
Assert-Command "docker"  "Install Docker Desktop from https://www.docker.com/products/docker-desktop"

# Verify Docker daemon is reachable
docker info > $null 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] Docker daemon is not running. Start Docker Desktop first." -ForegroundColor Red
    exit 1
}

Write-Host "  docker : $(docker --version)"

# Detect whether .NET 10 SDK is available
$USE_DOCKER = $false
if (Get-Command "dotnet" -ErrorAction SilentlyContinue) {
    $dotnetVersion = dotnet --version 2>&1
    if ($dotnetVersion -match '^10\.') {
        Write-Host "  dotnet : $dotnetVersion  --> native build"
    } else {
        Write-Host "  dotnet : $dotnetVersion  --> not .NET 10, switching to Docker build mode" -ForegroundColor Yellow
        $USE_DOCKER = $true
    }
} else {
    Write-Host "  dotnet : not found  --> using Docker build mode" -ForegroundColor Yellow
    $USE_DOCKER = $true
}

# ── configuration ─────────────────────────────────────────────────────────────

$POSTGRES_CONTAINER  = "warehouse-postgres"
$RABBITMQ_CONTAINER  = "warehouse-rabbitmq"
$SERVICE_CONTAINER   = "kantilever-warehouseservice-c"
$DOCKER_NETWORK      = "warehouse-net"
$POSTGRES_PASSWORD   = "Geheim_101"
$POSTGRES_USER       = "postgres"
$POSTGRES_DB         = "WarehouseDB"
$SERVICE_PORT        = 5254
# Connection string used by Docker containers (host = container name on the network)
$DB_CONN_DOCKER      = "Host=$POSTGRES_CONTAINER;Port=5432;Database=$POSTGRES_DB;Username=$POSTGRES_USER;Password=$POSTGRES_PASSWORD"

$ScriptDir = $PSScriptRoot

# ── pull images ───────────────────────────────────────────────────────────────

Write-Step "Pulling Docker images (postgres, rabbitmq:management)"
docker pull postgres:latest
docker pull rabbitmq:management

# ── Docker network ────────────────────────────────────────────────────────────

Write-Step "Ensuring Docker network ($DOCKER_NETWORK)"
$netExists = docker network ls --format '{{.Name}}' 2>&1 | Where-Object { $_ -eq $DOCKER_NETWORK }
if (-not $netExists) {
    docker network create $DOCKER_NETWORK | Out-Null
    Write-Host "  Created network $DOCKER_NETWORK."
} else {
    Write-Host "  Network $DOCKER_NETWORK already exists."
}

# ── start PostgreSQL ──────────────────────────────────────────────────────────

Write-Step "Starting PostgreSQL container ($POSTGRES_CONTAINER)"
if (Container-IsRunning $POSTGRES_CONTAINER) {
    Write-Host "  Already running – skipping."
} elseif (Container-Exists $POSTGRES_CONTAINER) {
    Write-Host "  Container exists but stopped – starting."
    docker start $POSTGRES_CONTAINER
} else {
    docker run -d `
        --name $POSTGRES_CONTAINER `
        --network $DOCKER_NETWORK `
        -e POSTGRES_PASSWORD=$POSTGRES_PASSWORD `
        -e POSTGRES_USER=$POSTGRES_USER `
        -e POSTGRES_DB=$POSTGRES_DB `
        -p 5432:5432 `
        postgres:latest
}

# ── start RabbitMQ ────────────────────────────────────────────────────────────

Write-Step "Starting RabbitMQ container ($RABBITMQ_CONTAINER)"
if (Container-IsRunning $RABBITMQ_CONTAINER) {
    Write-Host "  Already running – skipping."
} elseif (Container-Exists $RABBITMQ_CONTAINER) {
    Write-Host "  Container exists but stopped – starting."
    docker start $RABBITMQ_CONTAINER
} else {
    docker run -d `
        --name $RABBITMQ_CONTAINER `
        --network $DOCKER_NETWORK `
        -p 5672:5672 `
        -p 15672:15672 `
        rabbitmq:management
}

# ── wait for PostgreSQL to be ready ──────────────────────────────────────────

Write-Step "Waiting for PostgreSQL to accept connections"
$retries = 20
for ($i = 1; $i -le $retries; $i++) {
    $result = docker exec $POSTGRES_CONTAINER pg_isready -U $POSTGRES_USER 2>&1
    if ($result -match "accepting connections") {
        Write-Host "  PostgreSQL is ready."
        break
    }
    if ($i -eq $retries) {
        Write-Host "[ERROR] PostgreSQL did not become ready in time." -ForegroundColor Red
        exit 1
    }
    Write-Host "  Waiting... ($i/$retries)"
    Start-Sleep -Seconds 2
}

# ── check local NuGet feed ───────────────────────────────────────────────────

Write-Step "Checking local NuGet feed"
$LocalFeed = Join-Path $ScriptDir '..\_localFeed'
$ThumperPkg = Join-Path $LocalFeed 'Thumper.Core.1.1.1.nupkg'
if (-not (Test-Path $ThumperPkg)) {
    Write-Host "[ERROR] Missing required package: _localFeed\Thumper.Core.1.1.1.nupkg" -ForegroundColor Red
    Write-Host "        Obtain this file from the course facilitator and place it in the '_localFeed' folder next to this solution." -ForegroundColor Yellow
    exit 1
}
Write-Host "  Thumper.Core.1.1.1.nupkg found."

# ── build ─────────────────────────────────────────────────────────────────────

if ($USE_DOCKER) {
    Write-Step "Building Docker images (no .NET 10 SDK detected)"
    Push-Location $ScriptDir
    docker build -f Kantilever.WarehouseService/Dockerfile `
        -t kantilever-warehouseservice-i .
    docker build -f Kantilever.WarehouseService.Initialization/Dockerfile `
        -t kantilever-warehouseservice-init-i .
    Pop-Location
} else {
    Write-Step "Restoring & building solution"
    Push-Location $ScriptDir
    dotnet build Kantilever.WarehouseService.sln -c Debug --nologo
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[ERROR] Build failed." -ForegroundColor Red
        exit 1
    }
    Pop-Location
}

# ── initialise database ───────────────────────────────────────────────────────

if ($USE_DOCKER) {
    Write-Step "Initialising database (Docker)"
    docker run --rm `
        --network $DOCKER_NETWORK `
        -e "WarehouseDB=$DB_CONN_DOCKER" `
        kantilever-warehouseservice-init-i
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[ERROR] Database initialisation failed." -ForegroundColor Red
        exit 1
    }
} else {
    Write-Step "Initialising database (schema + seed data)"
    Push-Location $ScriptDir
    dotnet run --project Kantilever.WarehouseService.Initialization/Kantilever.WarehouseService.Initialization.csproj --no-build
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[ERROR] Database initialisation failed." -ForegroundColor Red
        exit 1
    }
    Pop-Location
}

# ── start web service ─────────────────────────────────────────────────────────

Write-Step "Starting WarehouseService on http://localhost:$SERVICE_PORT"
Write-Host "  Swagger UI : http://localhost:$SERVICE_PORT/swagger"
Write-Host "  RabbitMQ   : http://localhost:15672  (guest / guest)"
Write-Host ""

if ($USE_DOCKER) {
    if (Container-Exists $SERVICE_CONTAINER) {
        Write-Host "  Removing stale service container..."
        docker rm -f $SERVICE_CONTAINER | Out-Null
    }
    docker run -d `
        --name $SERVICE_CONTAINER `
        --network $DOCKER_NETWORK `
        -e "WarehouseDB=$DB_CONN_DOCKER" `
        -e "ASPNETCORE_ENVIRONMENT=Development" `
        -p "${SERVICE_PORT}:8080" `
        kantilever-warehouseservice-i
    Write-Host "  Service running in background (Docker container: $SERVICE_CONTAINER)"
    Write-Host "  To stop: docker stop $SERVICE_CONTAINER" -ForegroundColor Yellow
} else {
    Write-Host "  Press Ctrl+C to stop." -ForegroundColor Yellow
    Write-Host ""
    Push-Location $ScriptDir
    dotnet run --project Kantilever.WarehouseService/Kantilever.WarehouseService.csproj --no-build
    Pop-Location
}
