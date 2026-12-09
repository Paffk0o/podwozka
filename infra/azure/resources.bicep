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

@description('custom = narrow custom roles for the GitHub deploy identity (default); contributor = the old Contributor on the resource group (fallback)')
@allowed(['custom', 'contributor'])
param deployIdentityRole string

@description('Schedule of the database backup job (cron, UTC), container mode only')
param backupCron string

@description('Days a database backup is kept in the blob container db-backups (lifecycle policy)')
@minValue(1)
param backupRetentionDays int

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
var backupJobName = 'job-pg-backup'
var backupContainerName = 'db-backups'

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
  storageBlobDataContributor: 'ba92f5b4-2d11-453d-a403-e96b0029c9fe'
  managedIdentityOperator: 'f1a07417-d97a-45cb-824c-7a7467783830'
}

// What .github/workflows/deploy.yml does with this identity (and nothing more):
//   az acr login + docker push (AcrPush below), az containerapp show/update --image on ca-api and
//   ca-worker, az containerapp job update --image/start/execution show on job-migrate, and
//   `azd deploy keycloak admin` (finds the apps by tag in the resource group, reads the latest
//   revision, lists the app secrets and PUTs the app back with the new image).
// `azd provision` is never run by CI: it runs from the owner's account.
//
// deployIdentityRole = custom (default): three custom roles instead of Contributor on the group:
//   - reader on the group: read apps/jobs/environment/registry, list resources (azd tag lookup),
//     join the environment (linked check on every container app write);
//   - updater on ca-api, ca-worker, ca-keycloak, ca-admin and job-migrate only: write + job start;
//   - secrets on ca-keycloak and ca-admin only: listSecrets, which azd needs to PUT the app back.
//   Plus Managed Identity Operator on id-podwozka-apps (the apps reference it; ARM checks
//   `assign` on every write of an app with that identity).
// What it no longer can: delete or create resources, touch ca-postgres, ca-redis, the storage
// account (keys!), Log Analytics, identities or role assignments, read the secrets of ca-api,
// ca-worker or the jobs (Stripe, FCM, storage connection string).
// deployIdentityRole = contributor: the previous setup, as a fallback. Switching from contributor
// to custom does NOT remove the old assignment (deployments are incremental): delete it by hand
// (README, "Tożsamość deployu").
var deployCustomRoles = deployIdentityRole == 'custom'
// Custom role names are unique in the whole tenant: include the group and the subscription.
var deployRoleScopeLabel = '${resourceGroup().name}, ${subscription().subscriptionId}'

resource deployContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!deployCustomRoles) {
  name: guid(resourceGroup().id, deployIdentity.id, roles.contributor)
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.contributor)
  }
}

resource deployReaderRole 'Microsoft.Authorization/roleDefinitions@2022-04-01' = if (deployCustomRoles) {
  name: guid(resourceGroup().id, 'podwozka-deploy-reader')
  properties: {
    roleName: 'Podwozka deploy reader (${deployRoleScopeLabel})'
    description: 'GitHub deploy (deploy.yml): read container apps, jobs, environment and registry; list resources of the group; join the environment; read/write group deployments; poll Container Apps operation status.'
    type: 'CustomRole'
    assignableScopes: [resourceGroup().id]
    permissions: [
      {
        actions: [
          'Microsoft.Resources/subscriptions/resourceGroups/read'
          'Microsoft.Resources/subscriptions/resourceGroups/resources/read'
          'Microsoft.App/managedEnvironments/read'
          'Microsoft.App/managedEnvironments/join/action'
          'Microsoft.App/containerApps/read'
          'Microsoft.App/containerApps/revisions/read'
          'Microsoft.App/containerApps/revisions/replicas/read'
          'Microsoft.App/jobs/read'
          'Microsoft.App/jobs/executions/read'
          'Microsoft.ContainerRegistry/registries/read'
          'Microsoft.Resources/deployments/read'
          'Microsoft.Resources/deployments/write'
          'Microsoft.Resources/deployments/operationstatuses/read'
          'Microsoft.App/locations/containerappOperationResults/read'
          'Microsoft.App/locations/containerappOperationStatuses/read'
          'Microsoft.App/locations/jobOperationResults/read'
          'Microsoft.App/locations/jobOperationStatuses/read'
        ]
        notActions: []
      }
    ]
  }
}

resource deployUpdaterRole 'Microsoft.Authorization/roleDefinitions@2022-04-01' = if (deployCustomRoles) {
  name: guid(resourceGroup().id, 'podwozka-deploy-updater')
  properties: {
    roleName: 'Podwozka deploy updater (${deployRoleScopeLabel})'
    description: 'GitHub deploy (deploy.yml): update a container app or job (new image) and start a job execution. Assigned per app/job.'
    type: 'CustomRole'
    assignableScopes: [resourceGroup().id]
    permissions: [
      {
        actions: [
          'Microsoft.App/containerApps/write'
          'Microsoft.App/jobs/write'
          'Microsoft.App/jobs/start/action'
        ]
        notActions: []
      }
    ]
  }
}

resource deploySecretsRole 'Microsoft.Authorization/roleDefinitions@2022-04-01' = if (deployCustomRoles) {
  name: guid(resourceGroup().id, 'podwozka-deploy-secrets')
  properties: {
    roleName: 'Podwozka deploy app secrets (${deployRoleScopeLabel})'
    description: 'azd deploy reads the app secrets to PUT the app back. Assigned only on the apps azd deploys (ca-keycloak, ca-admin).'
    type: 'CustomRole'
    assignableScopes: [resourceGroup().id]
    permissions: [
      {
        actions: ['Microsoft.App/containerApps/listSecrets/action']
        notActions: []
      }
    ]
  }
}

resource deployReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(resourceGroup().id, deployIdentity.id, 'podwozka-deploy-reader')
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: deployReaderRole.id
  }
}

resource deployAppsIdentityOperator 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(appsIdentity.id, deployIdentity.id, roles.managedIdentityOperator)
  scope: appsIdentity
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.managedIdentityOperator)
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

// Daily dumps of the PostGIS container (job-pg-backup below), container mode only: Flexible
// Server has its own managed backups. Private; written only by the backup job's identity.
resource backupsContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2024-01-01' = if (!postgresIsFlexible) {
  parent: blobService
  name: backupContainerName
  properties: { publicAccess: 'None' }
}

// Retention: blobs under db-backups/daily/ are deleted after backupRetentionDays. The policy is
// account-wide but the prefix filter limits it to the backups (driver documents are untouched).
// Azure runs lifecycle policies about once a day, so a blob may live a day longer.
resource storageLifecycle 'Microsoft.Storage/storageAccounts/managementPolicies@2024-01-01' = if (!postgresIsFlexible) {
  parent: storage
  name: 'default'
  properties: {
    policy: {
      rules: [
        {
          enabled: true
          name: 'delete-old-db-backups'
          type: 'Lifecycle'
          definition: {
            filters: {
              blobTypes: ['blockBlob']
              prefixMatch: ['${backupContainerName}/daily/']
            }
            actions: {
              baseBlob: { delete: { daysAfterModificationGreaterThan: backupRetentionDays } }
            }
          }
        }
      ]
    }
  }
  dependsOn: [backupsContainer]
}

// Identity of the backup job only: may write blobs in db-backups and nothing else (no ACR pull:
// the job uses public images). No storage keys or SAS tokens anywhere.
resource backupIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = if (!postgresIsFlexible) {
  name: 'id-podwozka-backup'
  location: location
  tags: tags
}

resource backupBlobWriter 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!postgresIsFlexible) {
  name: guid(storage.id, backupContainerName, 'id-podwozka-backup', roles.storageBlobDataContributor)
  scope: backupsContainer
  properties: {
    principalId: backupIdentity!.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.storageBlobDataContributor)
  }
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
  // uvicorn (--proxy-headers) trusts X-Forwarded-For only from these peers. Behind ACA the peer is
  // the Envoy ingress, so without this every client shares one IP (per-IP rate limits hit everyone).
  // Safe: the ingress is the only way into ca-api and it sets X-Forwarded-For itself.
  { name: 'FORWARDED_ALLOW_IPS', value: '*' }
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

// Explicit health probes (ACA limits: initialDelaySeconds <= 60, failureThreshold <= 10).
// Only for real images: the placeholder of the very first provision listens on port 80 and has
// none of these paths, so it would never become ready. The worker has no HTTP port and ACA has
// no exec probes: it runs without probes (a crashed Celery process exits and ACA restarts it).
var apiProbes = apiExists
  ? [
      {
        type: 'Startup'
        httpGet: { path: '/health', port: 8000 }
        initialDelaySeconds: 2
        periodSeconds: 3
        timeoutSeconds: 3
        failureThreshold: 10
      }
      {
        type: 'Readiness'
        httpGet: { path: '/health', port: 8000 }
        periodSeconds: 10
        timeoutSeconds: 3
        failureThreshold: 3
      }
      {
        type: 'Liveness'
        httpGet: { path: '/health', port: 8000 }
        periodSeconds: 30
        timeoutSeconds: 5
        failureThreshold: 3
      }
    ]
  : []
// Keycloak 26 serves health on the management port 9000 (image built with --health-enabled),
// never exposed through the ingress. /health/ready includes the database connection.
var keycloakProbes = keycloakExists
  ? [
      {
        type: 'Startup'
        httpGet: { path: '/health/started', port: 9000 }
        initialDelaySeconds: 30
        periodSeconds: 20
        timeoutSeconds: 5
        failureThreshold: 10
      }
      {
        type: 'Readiness'
        httpGet: { path: '/health/ready', port: 9000 }
        periodSeconds: 15
        timeoutSeconds: 5
        failureThreshold: 3
      }
      {
        type: 'Liveness'
        httpGet: { path: '/health/live', port: 9000 }
        periodSeconds: 30
        timeoutSeconds: 5
        failureThreshold: 3
      }
    ]
  : []
// nginx of the admin panel: /healthz (mobile/apps/admin_web/docker/nginx.conf).
var adminProbes = adminExists
  ? [
      {
        type: 'Readiness'
        httpGet: { path: '/healthz', port: 8080 }
        periodSeconds: 10
        timeoutSeconds: 3
        failureThreshold: 3
      }
      {
        type: 'Liveness'
        httpGet: { path: '/healthz', port: 8080 }
        periodSeconds: 30
        timeoutSeconds: 3
        failureThreshold: 3
      }
    ]
  : []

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
//
// WARNING - do not change `template` below casually. Any change of properties.template (image,
// env, resources, volumes, scale, probes) creates a NEW REVISION, and even in Single revision
// mode Container Apps starts the new revision and keeps the old one running until the new one
// is ready: for a while two PostgreSQL servers run on the same PGDATA on Azure Files (the
// postmaster.pid lock does not protect across containers: both are PID 1) -> risk of data
// corruption. ACA has no "stop old first" (Recreate) strategy, so Bicep cannot enforce it.
// Procedure for such a change (backup first, stop the app, apply, start): README, "Zmiana
// szablonu ca-postgres". A plain `azd provision` without changes here is safe: the template is
// identical (the image is kept by the lookup above) and no revision is created.
// `configuration` changes (secrets, ingress, revision mode) never create a revision.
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
      // Explicit (it is the default): one active revision; never 'Multiple' for the database.
      activeRevisionsMode: 'Single'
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

// Keycloak behind an nginx sidecar `edge` (infra/keycloak/edge-nginx.conf): the public ingress
// goes to edge:8081, which blocks the admin console and the master realm (/admin/,
// /realms/master/) and passes everything else to Keycloak on localhost:8080. ACA ingress has no
// path rules (ipSecurityRestrictions apply to the whole app), and KC_HOSTNAME_ADMIN does not block
// the Admin API on the public hostname (Keycloak docs: "restrict on the reverse proxy level").
// Administration: kcadm.sh through `az containerapp exec --container keycloak`, or temporarily
// `az containerapp ingress update --target-port 8080` (break-glass; README). `azd deploy keycloak`
// replaces the image of containers[0] only, so `keycloak` must stay the first container.
var keycloakEdgePort = 8081
resource keycloak 'Microsoft.App/containerApps@2025-07-01' = {
  name: keycloakName
  location: location
  tags: union(tags, { 'azd-service-name': 'keycloak' })
  identity: identity
  properties: {
    environmentId: environment.id
    configuration: {
      ingress: { external: true, targetPort: keycloakEdgePort, transport: 'auto', allowInsecure: false }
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
          probes: keycloakProbes
        }
        {
          name: 'edge'
          image: 'docker.io/nginxinc/nginx-unprivileged:1.30.1-alpine'
          // The config travels in an env var (a change = new revision) and is written to /tmp:
          // the image runs as a non-root user, the root filesystem stays untouched.
          command: [
            'sh'
            '-c'
            'printf "%s" "$KEYCLOAK_EDGE_NGINX_CONF" > /tmp/nginx.conf && exec nginx -c /tmp/nginx.conf -g "daemon off;"'
          ]
          env: [{ name: 'KEYCLOAK_EDGE_NGINX_CONF', value: loadTextContent('../keycloak/edge-nginx.conf') }]
          resources: { cpu: json('0.25'), memory: '0.5Gi' }
          probes: [
            {
              type: 'Readiness'
              httpGet: { path: '/edge-healthz', port: keycloakEdgePort }
              periodSeconds: 10
              timeoutSeconds: 3
              failureThreshold: 3
            }
            {
              type: 'Liveness'
              tcpSocket: { port: keycloakEdgePort }
              periodSeconds: 30
              timeoutSeconds: 3
              failureThreshold: 3
            }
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
          probes: apiProbes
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
          // Worker (2 processes) + beat + firebase-admin: 0.5 GiB was tight (OOM risk).
          resources: { cpu: json('0.5'), memory: '1Gi' }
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
          probes: adminProbes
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

// Daily logical backup of the PostGIS container (container mode only): pg_dump -Fc of both
// databases (podwozka, keycloak) into the blob container db-backups, as
// daily/<UTC timestamp>/<db>.dump. Two steps sharing an EmptyDir volume:
//   1. init container `dump`: postgres image of the same major version as the server (18);
//      a failed dump fails the execution before anything is uploaded;
//   2. container `upload`: Azure CLI logs in as the job's managed identity (id-podwozka-backup,
//      Storage Blob Data Contributor on db-backups only) and uploads; no keys, no SAS.
//      --allow-no-subscriptions: the identity has no role on the subscription (only on the blob
//      container), and without the flag `az login --identity` fails with "No access was
//      configured for the managed identity".
// The database password comes from the same parameter as DATABASE_URL of the API.
// Run by hand: `az containerapp job start -g <rg> -n job-pg-backup` (README, "Kopie zapasowe bazy").
var backupDumpScript = '''
set -eu
for db in podwozka keycloak; do
  pg_dump --format=custom --no-password --dbname="$db" --file="/backup/$db.dump"
  echo "dumped $db: $(wc -c < "/backup/$db.dump") bytes"
done
'''
var backupUploadScript = '''
set -eu
az login --identity --client-id "$BACKUP_IDENTITY_CLIENT_ID" --allow-no-subscriptions --output none --only-show-errors
stamp="$(date -u +%Y-%m-%dT%H%M%SZ)"
for db in podwozka keycloak; do
  az storage blob upload --auth-mode login --account-name "$BACKUP_STORAGE_ACCOUNT" \
    --container-name "$BACKUP_CONTAINER" --name "daily/$stamp/$db.dump" \
    --file "/backup/$db.dump" --no-progress --output none --only-show-errors
done
echo "uploaded to $BACKUP_CONTAINER/daily/$stamp/"
'''

resource backupJob 'Microsoft.App/jobs@2025-07-01' = if (!postgresIsFlexible) {
  name: backupJobName
  location: location
  tags: tags
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${backupIdentity.id}': {} }
  }
  properties: {
    environmentId: environment.id
    configuration: {
      triggerType: 'Schedule'
      scheduleTriggerConfig: { cronExpression: backupCron, parallelism: 1, replicaCompletionCount: 1 }
      replicaTimeout: 1800
      replicaRetryLimit: 1
      secrets: [{ name: 'postgres-password', value: postgresAdminPassword }]
    }
    template: {
      initContainers: [
        {
          name: 'dump'
          image: 'docker.io/library/postgres:18.7-alpine'
          command: ['sh', '-c', backupDumpScript]
          env: [
            { name: 'PGHOST', value: postgresName }
            { name: 'PGPORT', value: '5432' }
            { name: 'PGUSER', value: postgresAdmin }
            { name: 'PGPASSWORD', secretRef: 'postgres-password' }
            { name: 'PGCONNECT_TIMEOUT', value: '30' }
          ]
          resources: { cpu: json('0.25'), memory: '0.5Gi' }
          volumeMounts: [{ volumeName: 'backup', mountPath: '/backup' }]
        }
      ]
      containers: [
        {
          name: 'upload'
          image: 'mcr.microsoft.com/azure-cli:2.94.0'
          command: ['bash', '-c', backupUploadScript]
          env: [
            { name: 'BACKUP_IDENTITY_CLIENT_ID', value: backupIdentity!.properties.clientId }
            { name: 'BACKUP_STORAGE_ACCOUNT', value: storage.name }
            { name: 'BACKUP_CONTAINER', value: backupContainerName }
          ]
          resources: { cpu: json('0.5'), memory: '1Gi' }
          volumeMounts: [{ volumeName: 'backup', mountPath: '/backup' }]
        }
      ]
      volumes: [{ name: 'backup', storageType: 'EmptyDir' }]
    }
  }
  dependsOn: [backupBlobWriter, postgresContainer]
}

// --- per-resource access of the GitHub deploy identity (deployIdentityRole = custom) ---

resource deployUpdaterApi 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(api.id, deployIdentity.id, 'podwozka-deploy-updater')
  scope: api
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: deployUpdaterRole.id
  }
}

resource deployUpdaterWorker 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(worker.id, deployIdentity.id, 'podwozka-deploy-updater')
  scope: worker
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: deployUpdaterRole.id
  }
}

resource deployUpdaterKeycloak 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(keycloak.id, deployIdentity.id, 'podwozka-deploy-updater')
  scope: keycloak
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: deployUpdaterRole.id
  }
}

resource deployUpdaterAdmin 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(admin.id, deployIdentity.id, 'podwozka-deploy-updater')
  scope: admin
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: deployUpdaterRole.id
  }
}

resource deployUpdaterMigrationJob 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(migrationJob.id, deployIdentity.id, 'podwozka-deploy-updater')
  scope: migrationJob
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: deployUpdaterRole.id
  }
}

resource deploySecretsKeycloak 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(keycloak.id, deployIdentity.id, 'podwozka-deploy-secrets')
  scope: keycloak
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: deploySecretsRole.id
  }
}

resource deploySecretsAdmin 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (deployCustomRoles) {
  name: guid(admin.id, deployIdentity.id, 'podwozka-deploy-secrets')
  scope: admin
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: deploySecretsRole.id
  }
}

output registryLoginServer string = registry.properties.loginServer
output environmentName string = environment.name
output apiUrl string = 'https://${api.properties.configuration.ingress.fqdn}'
output keycloakUrl string = keycloakUrl
output adminPanelUrl string = adminPanelUrl
output apiAppName string = api.name
output migrationJobName string = migrationJob.name
output deployIdentityClientId string = deployIdentity.properties.clientId
output storageAccountName string = storage.name
output backupJobName string = postgresIsFlexible ? '' : backupJobName
