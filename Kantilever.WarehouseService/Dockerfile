# ── build stage ────────────────────────────────────────────────────────────────
# Build context must be the solution root:
#   docker build -f Kantilever.MagazijnService/Dockerfile -t kantilever-magazijnservice-i .
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY nuget.config ./
COPY _localFeed/ ./_localFeed/
COPY Kantilever.MagazijnService/Kantilever.MagazijnService.csproj ./Kantilever.MagazijnService/
RUN dotnet restore ./Kantilever.MagazijnService/Kantilever.MagazijnService.csproj
COPY Kantilever.MagazijnService/ ./Kantilever.MagazijnService/
RUN dotnet publish ./Kantilever.MagazijnService/Kantilever.MagazijnService.csproj \
    -c Release -o /app/publish --no-restore

# ── runtime stage ──────────────────────────────────────────────────────────────
FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app
EXPOSE 8080
COPY --from=build /app/publish .
ENTRYPOINT ["dotnet", "Kantilever.MagazijnService.dll"]