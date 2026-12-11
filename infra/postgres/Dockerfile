# PostgreSQL + PostGIS for staging on Azure Container Apps (same image as docker-compose.yml).
# Only the Keycloak database init; no test database on staging.
FROM postgis/postgis:18-3.7
COPY init/01-keycloak-db.sql /docker-entrypoint-initdb.d/
