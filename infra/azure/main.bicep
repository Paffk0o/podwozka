// Podwózka staging on Azure (azd up). Everything lives in ONE resource group
// `rg-podwozka-<env>`, so `azd down` removes exactly this group and nothing else.
targetScope = 'subscription'

@minLength(1)
@maxLength(20)
@description('azd environment name, e.g. staging')
param environmentName string

@description('Region; the subscription policy allows only a few EU regions')
@allowed(['swedencentral', 'germanywestcentral', 'francecentral', 'switzerlandnorth', 'denmarkeast'])
param location string

@description('container = PostGIS container in Container Apps (default, works on Azure for Students); flexible = Azure Database for PostgreSQL Flexible Server')
@allowed(['container', 'flexible'])
param postgresMode string = 'container'

@description('Region of the PostgreSQL Flexible Server, used only when postgresMode = flexible (empty = same as location). Azure for Students may refuse Burstable B1ms in some regions (SkuNotAvailable).')
@allowed(['', 'swedencentral', 'germanywestcentral', 'francecentral', 'switzerlandnorth', 'denmarkeast'])
param postgresLocation string = ''

@description('Prefix of the GitHub OIDC `sub` claim. The repo uses immutable subjects (owner/repo with numeric ids): `gh api repos/OWNER/REPO/actions/oidc/customization/sub` (field sub_claim_prefix)')
param githubOidcSubjectPrefix string = 'repo:Paffk0o@104166675/podwozka@1431542705'

@description('Minimum API replicas: 0 = scale to zero when nobody uses staging (cheapest)')
@minValue(0)
param apiMinReplicas int = 0

// Set by azd (SERVICE_<NAME>_RESOURCE_EXISTS): keep the deployed image on re-provision.
param apiExists bool = false
param workerExists bool = false
param keycloakExists bool = false
param postgresExists bool = false
param adminExists bool = false

// Secrets: generated once by azd and kept in the local .azure/<env>/config.json (git-ignored).
@secure()
@metadata({ azd: { type: 'generate', config: { length: 28, noSpecial: true } } })
param postgresAdminPassword string

@secure()
@metadata({ azd: { type: 'generate', config: { length: 28, noSpecial: true } } })
param redisPassword string

@secure()
@metadata({ azd: { type: 'generate', config: { length: 28, noSpecial: true } } })
param keycloakAdminPassword string

@secure()
@metadata({ azd: { type: 'generate', config: { length: 40, noSpecial: true } } })
param keycloakBackendClientSecret string

@secure()
@metadata({ azd: { type: 'generate', config: { length: 20, noSpecial: true } } })
param demoPassengerPassword string

@secure()
@metadata({ azd: { type: 'generate', config: { length: 20, noSpecial: true } } })
param demoDriverPassword string

@secure()
@metadata({ azd: { type: 'generate', config: { length: 24, noSpecial: true } } })
param demoAdminPassword string

// Stripe (test mode), optional: empty = online payments off (backend then offers cash only).
// Values come from the azd environment (STRIPE_* in .azure/<env>/.env), see main.parameters.json.
param stripePublishableKey string = ''

@secure()
param stripeSecretKey string = ''

@secure()
param stripeWebhookSecret string = ''

// Push (FCM), optional: the Firebase service-account JSON, base64-encoded (azd env
// FIREBASE_CREDENTIALS_JSON_BASE64). Empty = the worker only logs pushes.
@secure()
param firebaseCredentialsJsonBase64 string = ''

@description('GitHub deploy identity: custom = narrow custom roles (default), contributor = Contributor on the resource group (fallback). See resources.bicep.')
@allowed(['custom', 'contributor'])
param deployIdentityRole string = 'custom'

@description('Database backup job schedule (cron, UTC; container mode only). Default: daily at 03:00 UTC.')
param backupCron string = '0 3 * * *'

@description('Days a database backup is kept (lifecycle policy on db-backups/daily/)')
@minValue(1)
param backupRetentionDays int = 14

var tags = { 'azd-env-name': environmentName, project: 'podwozka' }

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-podwozka-${environmentName}'
  location: location
  tags: tags
}

module resources 'resources.bicep' = {
  name: 'podwozka-resources'
  scope: rg
  params: {
    location: location
    postgresLocation: empty(postgresLocation) ? location : postgresLocation
    tags: tags
    githubOidcSubjectPrefix: githubOidcSubjectPrefix
    apiMinReplicas: apiMinReplicas
    apiExists: apiExists
    workerExists: workerExists
    keycloakExists: keycloakExists
    postgresExists: postgresExists
    adminExists: adminExists
    postgresMode: postgresMode
    postgresAdminPassword: postgresAdminPassword
    redisPassword: redisPassword
    keycloakAdminPassword: keycloakAdminPassword
    keycloakBackendClientSecret: keycloakBackendClientSecret
    demoPassengerPassword: demoPassengerPassword
    demoDriverPassword: demoDriverPassword
    demoAdminPassword: demoAdminPassword
    stripePublishableKey: stripePublishableKey
    stripeSecretKey: stripeSecretKey
    stripeWebhookSecret: stripeWebhookSecret
    firebaseCredentialsJsonBase64: firebaseCredentialsJsonBase64
    deployIdentityRole: deployIdentityRole
    backupCron: backupCron
    backupRetentionDays: backupRetentionDays
  }
}

output AZURE_LOCATION string = location
output AZURE_TENANT_ID string = tenant().tenantId
output AZURE_RESOURCE_GROUP string = rg.name
output AZURE_CONTAINER_REGISTRY_ENDPOINT string = resources.outputs.registryLoginServer
output AZURE_CONTAINER_ENVIRONMENT_NAME string = resources.outputs.environmentName
output API_URL string = resources.outputs.apiUrl
output ADMIN_PANEL_URL string = resources.outputs.adminPanelUrl
output KEYCLOAK_URL string = resources.outputs.keycloakUrl
output MIGRATION_JOB_NAME string = resources.outputs.migrationJobName
output API_APP_NAME string = resources.outputs.apiAppName
output GITHUB_DEPLOY_CLIENT_ID string = resources.outputs.deployIdentityClientId
output AZURE_STORAGE_ACCOUNT_NAME string = resources.outputs.storageAccountName
output DB_BACKUP_JOB_NAME string = resources.outputs.backupJobName
