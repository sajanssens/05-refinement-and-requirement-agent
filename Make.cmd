rem "=======   Build application   ======="
dotnet build Kantilever.WarehouseService/Kantilever.WarehouseService.csproj -c Release
dotnet build Kantilever.WarehouseService.Initialization/Kantilever.WarehouseService.Initialization.csproj -c Release

rem "=======   publish application   ======="
dotnet publish --no-build -c Release -o ./Kantilever.WarehouseService/bin/Publish ./Kantilever.WarehouseService/Kantilever.WarehouseService.csproj
dotnet publish --no-build -c Release -o ./Kantilever.WarehouseService.Initialization/bin/Publish ./Kantilever.WarehouseService.Initialization/Kantilever.WarehouseService.Initialization.csproj

rem "=======   build Docker image   ======="
docker build -t kantilever-warehouseservice-i .\Kantilever.WarehouseService
docker build -t kantilever-warehouseservice-init-i .\Kantilever.WarehouseService.Initialization
