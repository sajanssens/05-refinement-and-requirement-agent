# ── build stage ────────────────────────────────────────────────────────────────
# Build context must be the solution root:
#   docker build -f Kantilever.MagazijnService.Initialization/Dockerfile -t kantilever-magazijnservice-init-i .
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY nuget.config ./
COPY _localFeed/ ./_localFeed/
COPY Kantilever.MagazijnService/Kantilever.MagazijnService.csproj ./Kantilever.MagazijnService/
COPY Kantilever.MagazijnService.Initialization/Kantilever.MagazijnService.Initialization.csproj ./Kantilever.MagazijnService.Initialization/
RUN dotnet restore ./Kantilever.MagazijnService.Initialization/Kantilever.MagazijnService.Initialization.csproj
COPY Kantilever.MagazijnService/ ./Kantilever.MagazijnService/
COPY Kantilever.MagazijnService.Initialization/ ./Kantilever.MagazijnService.Initialization/
RUN dotnet publish ./Kantilever.MagazijnService.Initialization/Kantilever.MagazijnService.Initialization.csproj \
    -c Release -o /app/publish --no-restore

# ── runtime stage ──────────────────────────────────────────────────────────────
FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app
COPY --from=build /app/publish .
ENTRYPOINT ["dotnet", "Kantilever.MagazijnService.Initialization.dll"]