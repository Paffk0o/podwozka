// All Podwózka staging resources, deployed into rg-podwozka-<env> by main.bicep.
// Cheapest sensible sizes: Postgres PostGIS as a container (or Flexible Server B1ms), Container Apps Consumption, ACR Basic,
// Storage Standard_LRS, Log Analytics with 30-day retention and a daily ingestion cap.

param location string
param tags object
param githubOidcSubjectPrefix string
param apiMinReplicas int
param apiExists bool
param workerExists bool
param keycloakExists bool
param postgresExists bool
param adminExists bool

@description('container = PostGIS container in Container Apps (default); flexible = Azure Database for PostgreSQL Flexible Server')
@allowed(['container', 'flexible'])
param postgresMode string

@secure()
param postgresAdminPassword string
@secure()
param redisPassword string
@secure()
param keycloakAdminPassword string
@secure()
param keycloakBackendClientSecret string
@secure()
param demoPassengerPassword string
@secure()
param demoDriverPassword string
@secure()
param demoAdminPassword string
param stripePublishableKey string
@secure()
param stripeSecretKey string
@secure()
param stripeWebhookSecret string
@secure()
param firebaseCredentialsJsonBase64 string

var token = uniqueString(subscription().id, resourceGroup().id)
var placeholderImage = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'
var postgresAdmin = 'podwozka'
var apiName = 'ca-api'
var workerName = 'ca-worker'
var keycloakName = 'ca-keycloak'
var redisName = 'ca-redis'
var postgresName = 'ca-postgres'
var adminName = 'ca-admin'
var postgresIsFlexible = postgresMode == 'flexible'
var migrationJobName = 'job-migrate'

// --- monitoring ---

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-podwozka-${token}'
  location: location
  tags: tags
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
    workspaceCapping: { dailyQuotaGb: json('0.2') }
  }
}

// --- identities ---

// Used by the container apps and the migration job to pull images from ACR.
resource appsIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-podwozka-apps'
  location: location
  tags: tags
}

// GitHub Actions (push to main) logs in as this identity with OIDC: no passwords anywhere.
// A user-assigned identity instead of an Entra app registration (the university tenant may
// forbid app registrations).
resource deployIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-podwozka-github'
  location: location
  tags: tags
}

resource githubCredential 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  parent: deployIdentity
  name: 'github-main'
  properties: {
    issuer: 'https://token.actions.githubusercontent.com'
    subject: '${githubOidcSubjectPrefix}:ref:refs/heads/main'
    audiences: ['api://AzureADTokenExchange']
  }
}

var roles = {
  contributor: 'b24988ac-6180-42a0-ab88-20f7382dd24c'
  acrPull: '7f951dda-4ed3-4680-a7ca-43fe172d538d'
  acrPush: '8311e382-0749-4cb8-b61a-304f252e45ec'
}

// Contributor on this resource group only: update container apps, start the migration job.
resource deployContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, deployIdentity.id, roles.contributor)
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.contributor)
  }
}

// --- container registry ---

resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: 'crpodwozka${token}'
  location: location
  tags: tags
  sku: { name: 'Basic' }
  properties: { adminUserEnabled: false }
}

resource appsAcrPull 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(registry.id, appsIdentity.id, roles.acrPull)
  scope: registry
  properties: {
    principalId: appsIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.acrPull)
  }
}

resource deployAcrPush 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(registry.id, deployIdentity.id, roles.acrPush)
  scope: registry
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.acrPush)
  }
}

// --- PostgreSQL (PostGIS) ---
// Default: PostGIS container `ca-postgres` (see below). Flexible Server is the migration plan
// (POSTGRES_MODE=flexible) for subscriptions that have B1ms capacity; see README.

@description('Region of the PostgreSQL server (may differ from the apps: B1ms capacity of the subscription differs per region).')
param postgresLocation string

resource postgres 'Microsoft.DBforPostgreSQL/flexibleServers@2025-08-01' = if (postgresIsFlexible) {
  name: 'psql-podwozka-${token}'
  location: postgresLocation
  tags: tags
  sku: { name: 'Standard_B1ms', tier: 'Burstable' }
  properties: {
    version: '18'
    administratorLogin: postgresAdmin
    administratorLoginPassword: postgresAdminPassword
    authConfig: { passwordAuth: 'Enabled', activeDirectoryAuth: 'Disabled' }
    storage: { storageSizeGB: 32, autoGrow: 'Disabled' }
    backup: { backupRetentionDays: 7, geoRedundantBackup: 'Disabled' }
    highAvailability: { mode: 'Disabled' }
    network: { publicNetworkAccess: 'Enabled' }
  }
}

// Public access limited to Azure services (no VNet: cheaper and simpler). TLS is enforced by
// the server default require_secure_transport=on.
resource postgresAllowAzure 'Microsoft.DBforPostgreSQL/flexibleServers/firewallRules@2025-08-01' = if (postgresIsFlexible) {
  parent: postgres
  name: 'AllowAllAzureServicesAndResourcesWithinAzureIps'
  properties: { startIpAddress: '0.0.0.0', endIpAddress: '0.0.0.0' }
}

// The init migration runs CREATE EXTENSION postgis: it must be allow-listed first.
resource postgresExtensions 'Microsoft.DBforPostgreSQL/flexibleServers/configurations@2025-08-01' = if (postgresIsFlexible) {
  parent: postgres
  name: 'azure.extensions'
  properties: { value: 'POSTGIS', source: 'user-override' }
  dependsOn: [postgresAllowAzure]
}

resource dbApp 'Microsoft.DBforPostgreSQL/flexibleServers/databases@2025-08-01' = if (postgresIsFlexible) {
  parent: postgres
  name: 'podwozka'
  properties: { charset: 'UTF8', collation: 'en_US.utf8' }
  dependsOn: [postgresExtensions]
}

resource dbKeycloak 'Microsoft.DBforPostgreSQL/flexibleServers/databases@2025-08-01' = if (postgresIsFlexible) {
  parent: postgres
  name: 'keycloak'
  properties: { charset: 'UTF8', collation: 'en_US.utf8' }
  dependsOn: [dbApp]
}

// --- Blob Storage (driver documents) ---

resource storage 'Microsoft.Storage/storageAccounts@2024-01-01' = {
  name: 'stpodwozka${take(token, 13)}'
  location: location
  tags: tags
  sku: { name: 'Standard_LRS' }
  kind: 'StorageV2'
  properties: {
    accessTier: 'Hot'
    allowBlobPublicAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2024-01-01' = {
  parent: storage
  name: 'default'
  properties: {
    // The admin panel reads document images (SAS links) from the browser; without CORS the
    // CanvasKit renderer falls back to a plain <img> element, with it the image is drawn directly.
    cors: {
      corsRules: [
        {
          allowedOrigins: [adminPanelUrl]
          allowedMethods: ['GET', 'HEAD']
          allowedHeaders: ['*']
          exposedHeaders: ['Content-Type', 'Content-Length']
          maxAgeInSeconds: 3600
        }
      ]
    }
  }
}

// Same name as Settings.azure_storage_container in the backend; private (SAS links only).
resource documentsContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2024-01-01' = {
  parent: blobService
  name: 'driver-documents'
  properties: { publicAccess: 'None' }
}

// Azure Files share with the PostgreSQL data directory (container mode only).
resource fileService 'Microsoft.Storage/storageAccounts/fileServices@2024-01-01' = if (!postgresIsFlexible) {
  parent: storage
  name: 'default'
}

resource pgdataShare 'Microsoft.Storage/storageAccounts/fileServices/shares@2024-01-01' = if (!postgresIsFlexible) {
  parent: fileService
  name: 'pgdata'
  properties: { shareQuota: 16, enabledProtocols: 'SMB' }
}

// --- Container Apps ---

resource environment 'Microsoft.App/managedEnvironments@2026-07-01' = {
  name: 'cae-podwozka-${token}'
  location: location
  tags: tags
  properties: {
    // Workload-profiles environment with only the serverless Consumption profile (pay per use,
    // no dedicated nodes). The mode must be explicit: without it Azure may create an `Express`
    // environment, which rejects TCP ingress (internal Redis) with ExpressTcpIngressNotSupported.
    environmentMode: 'WorkloadProfiles'
    workloadProfiles: [{ name: 'Consumption', workloadProfileType: 'Consumption' }]
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logs.properties.customerId
        sharedKey: logs.listKeys().primarySharedKey
      }
    }
  }
}

resource environmentPgStorage 'Microsoft.App/managedEnvironments/storages@2026-07-01' = if (!postgresIsFlexible) {
  parent: environment
  name: 'pgdata'
  properties: {
    azureFile: {
      accountName: storage.name
      accountKey: storage.listKeys().keys[0].value
      shareName: 'pgdata'
      accessMode: 'ReadWrite'
    }
  }
  dependsOn: [pgdataShare]
}

var keycloakUrl = 'https://${keycloakName}.${environment.properties.defaultDomain}'
var apiUrl = 'https://${apiName}.${environment.properties.defaultDomain}'
// Fixed address of the admin panel: redirect URI of the Keycloak client `admin-panel`, CORS.
var adminPanelUrl = 'https://${adminName}.${environment.properties.defaultDomain}'
// Container mode: plain connection inside the environment (no TLS). Flexible: TLS required.
var postgresHost = postgresIsFlexible ? postgres!.properties.fullyQualifiedDomainName : postgresName
var databaseUrl = 'postgresql+asyncpg://${postgresAdmin}:${postgresAdminPassword}@${postgresHost}:5432/podwozka${postgresIsFlexible ? '?ssl=require' : ''}'
var keycloakDbUrl = 'jdbc:postgresql://${postgresHost}:5432/keycloak${postgresIsFlexible ? '?sslmode=require' : ''}'
var redisUrl = 'redis://:${redisPassword}@${redisName}:6379/0'
var storageConnection = 'DefaultEndpointsProtocol=https;AccountName=${storage.name};AccountKey=${storage.listKeys().keys[0].value};EndpointSuffix=${az.environment().suffixes.storage}'
var registries = [{ server: registry.properties.loginServer, identity: appsIdentity.id }]
var identity = {
  type: 'UserAssigned'
  userAssignedIdentities: { '${appsIdentity.id}': {} }
}

// Shared by the API, the worker and the migration job (same backend image).
var backendSecrets = [
  { name: 'database-url', value: databaseUrl }
  { name: 'redis-url', value: redisUrl }
  { name: 'keycloak-backend-secret', value: keycloakBackendClientSecret }
  { name: 'storage-connection', value: storageConnection }
]
// Container Apps reject empty secret values, so Stripe secrets are added only when set.
var stripeSecrets = concat(
  empty(stripeSecretKey) ? [] : [{ name: 'stripe-secret-key', value: stripeSecretKey }],
  empty(stripeWebhookSecret) ? [] : [{ name: 'stripe-webhook-secret', value: stripeWebhookSecret }]
)
var stripeEnv = concat(
  empty(stripePublishableKey) ? [] : [{ name: 'STRIPE_PUBLISHABLE_KEY', value: stripePublishableKey }],
  empty(stripeSecretKey) ? [] : [{ name: 'STRIPE_SECRET_KEY', secretRef: 'stripe-secret-key' }],
  empty(stripeWebhookSecret) ? [] : [{ name: 'STRIPE_WEBHOOK_SECRET', secretRef: 'stripe-webhook-secret' }]
)
// Push (FCM) is sent only by the worker (Celery task `push.send`; the API just queues it).
// The service-account JSON becomes an ACA secret mounted as a file (secret volume); without
// it nothing is mounted and the worker only logs pushes.
var firebaseEnabled = !empty(firebaseCredentialsJsonBase64)
var firebaseMountPath = '/mnt/firebase'
var firebaseSecrets = firebaseEnabled
  ? [{ name: 'firebase-credentials', value: base64ToString(firebaseCredentialsJsonBase64) }]
  : []
var firebaseEnv = firebaseEnabled
  ? [{ name: 'FIREBASE_CREDENTIALS_FILE', value: '${firebaseMountPath}/firebase-service-account.json' }]
  : []
var firebaseVolumes = firebaseEnabled
  ? [
      {
        name: 'firebase'
        storageType: 'Secret'
        secrets: [{ secretRef: 'firebase-credentials', path: 'firebase-service-account.json' }]
      }
    ]
  : []
var firebaseVolumeMounts = firebaseEnabled ? [{ volumeName: 'firebase', mountPath: firebaseMountPath }] : []
var backendEnv = [
  { name: 'ENVIRONMENT', value: 'staging' }
  { name: 'DATABASE_URL', secretRef: 'database-url' }
  { name: 'REDIS_URL', secretRef: 'redis-url' }
  { name: 'OIDC_ISSUER', value: '${keycloakUrl}/realms/podwozka' }
  { name: 'OIDC_ALLOWED_CLIENTS', value: '["passenger-app","driver-app","admin-panel"]' }
  { name: 'KEYCLOAK_INTERNAL_URL', value: keycloakUrl }
  { name: 'KEYCLOAK_BACKEND_CLIENT_SECRET', secretRef: 'keycloak-backend-secret' }
  { name: 'AZURE_STORAGE_CONNECTION_STRING', secretRef: 'storage-connection' }
  { name: 'CORS_ORIGINS', value: '["${adminPanelUrl}"]' }
  { name: 'NOMINATIM_USER_AGENT', value: 'Podwozka-staging/1.0' }
]

// On re-provision keep the image azd deployed; the very first provision uses a placeholder.
// The lookup runs in a nested module (see modules/fetch-image.bicep) to avoid a circular
// dependency between the `existing` reference and the app deployed under the same name.
module apiImageLookup 'modules/fetch-image.bicep' = {
  name: 'fetch-image-api'
  params: { name: apiName, exists: apiExists }
}
module workerImageLookup 'modules/fetch-image.bicep' = {
  name: 'fetch-image-worker'
  params: { name: workerName, exists: workerExists }
}
module keycloakImageLookup 'modules/fetch-image.bicep' = {
  name: 'fetch-image-keycloak'
  params: { name: keycloakName, exists: keycloakExists }
}
module postgresImageLookup 'modules/fetch-image.bicep' = {
  name: 'fetch-image-postgres'
  params: { name: postgresName, exists: postgresExists }
}
module adminImageLookup 'modules/fetch-image.bicep' = {
  name: 'fetch-image-admin'
  params: { name: adminName, exists: adminExists }
}
var apiImage = apiExists ? apiImageLookup.outputs.image : placeholderImage
var workerImage = workerExists ? workerImageLookup.outputs.image : placeholderImage
var postgresImage = postgresExists ? postgresImageLookup.outputs.image : placeholderImage
var keycloakImage = keycloakExists ? keycloakImageLookup.outputs.image : placeholderImage
var adminImage = adminExists ? adminImageLookup.outputs.image : placeholderImage

// Redis: a plain container reachable only inside the environment (internal TCP ingress).
// Volatile data only (positions, pub/sub, Celery queue), so no persistence.
resource redis 'Microsoft.App/containerApps@2025-07-01' = {
  name: redisName
  location: location
  tags: tags
  properties: {
    environmentId: environment.id
    configuration: {
      ingress: { external: false, transport: 'tcp', targetPort: 6379, exposedPort: 6379 }
      secrets: [{ name: 'redis-password', value: redisPassword }]
    }
    template: {
      containers: [
        {
          name: 'redis'
          image: 'docker.io/library/redis:8.10.3-alpine'
          command: ['sh', '-c', 'exec redis-server --requirepass "$REDIS_PASSWORD" --save "" --appendonly no']
          env: [{ name: 'REDIS_PASSWORD', secretRef: 'redis-password' }]
          resources: { cpu: json('0.25'), memory: '0.5Gi' }
        }
      ]
      scale: { minReplicas: 1, maxReplicas: 1 }
    }
  }
}

// PostgreSQL + PostGIS as a container (image built from infra/postgres/Dockerfile). Internal TCP
// ingress only; data on the Azure Files share `pgdata`. Exactly one replica (no clustering).
// The mount options make the files owned by uid/gid 999 (user postgres) with mode 0700, which
// PostgreSQL requires for its data directory.
resource postgresContainer 'Microsoft.App/containerApps@2025-07-01' = if (!postgresIsFlexible) {
  name: postgresName
  location: location
  tags: union(tags, { 'azd-service-name': 'postgres' })
  identity: identity
  properties: {
    environmentId: environment.id
    configuration: {
      ingress: { external: false, transport: 'tcp', targetPort: 5432, exposedPort: 5432 }
      registries: registries
      secrets: [{ name: 'postgres-password', value: postgresAdminPassword }]
    }
    template: {
      containers: [
        {
          name: 'postgres'
          image: postgresImage
          resources: { cpu: json('0.5'), memory: '1Gi' }
          env: [
            { name: 'POSTGRES_USER', value: postgresAdmin }
            { name: 'POSTGRES_PASSWORD', secretRef: 'postgres-password' }
            { name: 'POSTGRES_DB', value: 'podwozka' }
            { name: 'PGDATA', value: '/var/lib/postgresql/data/pgdata' }
          ]
          volumeMounts: [{ volumeName: 'pgdata', mountPath: '/var/lib/postgresql/data' }]
        }
      ]
      volumes: [
        {
          name: 'pgdata'
          storageType: 'AzureFile'
          storageName: 'pgdata'
          mountOptions: 'dir_mode=0700,file_mode=0700,uid=999,gid=999,mfsymlinks,nobrl,cache=none'
        }
      ]
      scale: { minReplicas: 1, maxReplicas: 1 }
    }
  }
  dependsOn: [appsAcrPull, environmentPgStorage]
}

resource keycloak 'Microsoft.App/containerApps@2025-07-01' = {
  name: keycloakName
  location: location
  tags: union(tags, { 'azd-service-name': 'keycloak' })
  identity: identity
  properties: {
    environmentId: environment.id
    configuration: {
      ingress: { external: true, targetPort: 8080, transport: 'auto', allowInsecure: false }
      registries: registries
      secrets: [
        { name: 'db-password', value: postgresAdminPassword }
        { name: 'admin-password', value: keycloakAdminPassword }
        { name: 'backend-secret', value: keycloakBackendClientSecret }
        { name: 'demo-passenger', value: demoPassengerPassword }
        { name: 'demo-driver', value: demoDriverPassword }
        { name: 'demo-admin', value: demoAdminPassword }
      ]
    }
    template: {
      containers: [
        {
          name: 'keycloak'
          image: keycloakImage
          resources: { cpu: json('0.5'), memory: '1Gi' }
          env: [
            { name: 'KC_DB_URL', value: keycloakDbUrl }
            { name: 'KC_DB_USERNAME', value: postgresAdmin }
            { name: 'KC_DB_PASSWORD', secretRef: 'db-password' }
            { name: 'KC_HOSTNAME', value: keycloakUrl }
            { name: 'KC_HTTP_ENABLED', value: 'true' }
            { name: 'KC_PROXY_HEADERS', value: 'xforwarded' }
            { name: 'KC_BOOTSTRAP_ADMIN_USERNAME', value: 'admin' }
            { name: 'KC_BOOTSTRAP_ADMIN_PASSWORD', secretRef: 'admin-password' }
            // Placeholders in infra/keycloak/staging/realm-podwozka.json (first import only).
            { name: 'KC_BACKEND_CLIENT_SECRET', secretRef: 'backend-secret' }
            { name: 'DEMO_PASSENGER_PASSWORD', secretRef: 'demo-passenger' }
            { name: 'DEMO_DRIVER_PASSWORD', secretRef: 'demo-driver' }
            { name: 'DEMO_ADMIN_PASSWORD', secretRef: 'demo-admin' }
            { name: 'ADMIN_PANEL_URL', value: adminPanelUrl }
          ]
        }
      ]
      // Sessions live in memory: exactly one replica, never scaled to zero.
      scale: { minReplicas: 1, maxReplicas: 1 }
    }
  }
  dependsOn: [appsAcrPull, dbKeycloak, postgresContainer]
}

resource api 'Microsoft.App/containerApps@2025-07-01' = {
  name: apiName
  location: location
  tags: union(tags, { 'azd-service-name': 'api' })
  identity: identity
  properties: {
    environmentId: environment.id
    configuration: {
      // HTTP ingress handles WebSocket upgrades (/ws) as well.
      ingress: { external: true, targetPort: 8000, transport: 'auto', allowInsecure: false }
      registries: registries
      secrets: concat(backendSecrets, stripeSecrets)
    }
    template: {
      containers: [
        {
          name: 'api'
          image: apiImage
          resources: { cpu: json('0.5'), memory: '1Gi' }
          env: concat(backendEnv, stripeEnv)
        }
      ]
      scale: {
        minReplicas: apiMinReplicas
        maxReplicas: 2
        rules: [{ name: 'http', http: { metadata: { concurrentRequests: '50' } } }]
      }
    }
  }
  dependsOn: [appsAcrPull, dbApp, redis, postgresContainer]
}

// Celery worker with the embedded beat scheduler (-B): exactly one replica, otherwise the
// periodic tasks would run twice.
resource worker 'Microsoft.App/containerApps@2025-07-01' = {
  name: workerName
  location: location
  tags: union(tags, { 'azd-service-name': 'worker' })
  identity: identity
  properties: {
    environmentId: environment.id
    configuration: {
      registries: registries
      secrets: concat(backendSecrets, stripeSecrets, firebaseSecrets)
    }
    template: {
      containers: [
        {
          name: 'worker'
          image: workerImage
          command: [
            'celery'
            '-A'
            'app.worker'
            'worker'
            '-B'
            '--loglevel=info'
            '--concurrency=2'
            '--schedule=/tmp/celerybeat-schedule'
          ]
          resources: { cpu: json('0.25'), memory: '0.5Gi' }
          env: concat(backendEnv, stripeEnv, firebaseEnv)
          volumeMounts: firebaseVolumeMounts
        }
      ]
      volumes: firebaseVolumes
      scale: { minReplicas: 1, maxReplicas: 1 }
    }
  }
  dependsOn: [appsAcrPull, dbApp, redis, postgresContainer]
}

// Admin panel (Flutter Web + nginx, mobile/apps/admin_web/Dockerfile). Static files only:
// scales to zero; the API and Keycloak addresses reach the browser via /config.json.
// Like ca-api / ca-keycloak, the very first provision runs the placeholder image (port 80)
// behind targetPort 8080 until `azd deploy admin` puts the real image in.
resource admin 'Microsoft.App/containerApps@2025-07-01' = {
  name: adminName
  location: location
  tags: union(tags, { 'azd-service-name': 'admin' })
  identity: identity
  properties: {
    environmentId: environment.id
    configuration: {
      ingress: { external: true, targetPort: 8080, transport: 'auto', allowInsecure: false }
      registries: registries
    }
    template: {
      containers: [
        {
          name: 'admin'
          image: adminImage
          resources: { cpu: json('0.25'), memory: '0.5Gi' }
          env: [
            { name: 'API_BASE_URL', value: apiUrl }
            { name: 'OIDC_ISSUER', value: '${keycloakUrl}/realms/podwozka' }
          ]
        }
      ]
      scale: { minReplicas: 0, maxReplicas: 1 }
    }
  }
  dependsOn: [appsAcrPull]
}

// Migrations + idempotent seed. Started by the azd postdeploy hook with the freshly deployed
// API image (infra/azure/hooks/run_migrations.py); a failed execution fails the deployment.
resource migrationJob 'Microsoft.App/jobs@2025-07-01' = {
  name: migrationJobName
  location: location
  tags: tags
  identity: identity
  properties: {
    environmentId: environment.id
    configuration: {
      triggerType: 'Manual'
      replicaTimeout: 900
      // Retries are safe (migrations + seed are idempotent) and cover the first `azd up`, when
      // the database container is still initialising its data volume.
      replicaRetryLimit: 2
      manualTriggerConfig: { parallelism: 1, replicaCompletionCount: 1 }
      registries: registries
      secrets: backendSecrets
    }
    template: {
      containers: [
        {
          name: 'migrate'
          image: apiImage
          command: ['sh', '-c', 'alembic upgrade head && python scripts/seed.py']
          resources: { cpu: json('0.25'), memory: '0.5Gi' }
          env: backendEnv
        }
      ]
    }
  }
  dependsOn: [appsAcrPull, dbApp, postgresContainer]
}

output registryLoginServer string = registry.properties.loginServer
output environmentName string = environment.name
output apiUrl string = 'https://${api.properties.configuration.ingress.fqdn}'
output keycloakUrl string = keycloakUrl
output adminPanelUrl string = adminPanelUrl
output apiAppName string = api.name
output migrationJobName string = migrationJob.name
output deployIdentityClientId string = deployIdentity.properties.clientId
