// Sprint 4: the visitor counter back end, defined as code.
//
// Creates (or updates) everything the API needs in one resource group:
//   Log Analytics + Application Insights   logs and monitoring
//   Storage account for the Function       the Function's own working storage
//   Flex Consumption plan + Function App   runs the Python API, pay per use
//   Cosmos DB (Table API, serverless)      stores the count, table "visitors"
//
// Preview:  az deployment group what-if  -g rg-tgresume-prod-eus2 -f infra/main.bicep -p env=prod
// Deploy:   az deployment group create   -g rg-tgresume-prod-eus2 -f infra/main.bicep -p env=prod
//
// The static website storage account (sttgresumeprodeus2) is not in here: turning on
// "static website" is a data setting that Bicep can't set, so it stays a CLI step.

targetScope = 'resourceGroup'

@description('prod for the live site, test for a throwaway copy')
@allowed([
  'prod'
  'test'
])
param env string = 'prod'

@description('Azure region for every resource')
param location string = 'eastus2'

@description('The only website allowed to call the API from a browser (CORS)')
param allowedOrigin string = 'https://www.tarikgriggs.com'

// Naming convention from Sprint 0: <type>-tgresume-<env>-eus2
var suffix = 'tgresume-${env}-eus2'

var tags = {
  project: 'cloud-resume-challenge'
  environment: env
  owner: 'Meech'
  managedBy: 'bicep'
}

// ---------- Monitoring ----------

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-${suffix}'
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
    workspaceCapping: {
      dailyQuotaGb: json('0.5') // safety cap so logs can't run up the bill
    }
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: 'appi-${suffix}'
  location: location
  tags: tags
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logs.id
  }
}

// ---------- Database ----------

resource cosmos 'Microsoft.DocumentDB/databaseAccounts@2024-05-15' = {
  name: 'cosmos-${suffix}'
  location: location
  tags: tags
  kind: 'GlobalDocumentDB'
  properties: {
    databaseAccountOfferType: 'Standard'
    locations: [
      {
        locationName: location
        failoverPriority: 0
        isZoneRedundant: false
      }
    ]
    capabilities: [
      { name: 'EnableTable' }
      { name: 'EnableServerless' }
    ]
    consistencyPolicy: {
      defaultConsistencyLevel: 'Session'
    }
    minimalTlsVersion: 'Tls12'
    enableAutomaticFailover: true // matches what the CLI set in Sprint 3; with one region it has no effect
  }
}

resource visitorsTable 'Microsoft.DocumentDB/databaseAccounts/tables@2024-05-15' = {
  parent: cosmos
  name: 'visitors'
  properties: {
    resource: {
      id: 'visitors'
    }
  }
}

// ---------- Function App ----------

// The Function's own storage (not the website). Name: stfunctgresumeprodeus2
resource funcStorage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: 'stfunc${replace(suffix, '-', '')}'
  location: location
  tags: tags
  kind: 'StorageV2'
  sku: {
    name: 'Standard_LRS'
  }
  properties: {
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    allowBlobPublicAccess: false
  }
}

resource funcBlobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: funcStorage
  name: 'default'
}

// Flex Consumption keeps the uploaded code package here
resource deployContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: funcBlobService
  name: 'app-package'
}

resource plan 'Microsoft.Web/serverfarms@2024-04-01' = {
  name: 'asp-${suffix}'
  location: location
  tags: tags
  kind: 'functionapp'
  sku: {
    name: 'FC1'
    tier: 'FlexConsumption'
  }
  properties: {
    reserved: true // Linux
  }
}

// Secrets are read from Azure at deploy time, so none of them is ever written in Git.
var funcStorageConnection = 'DefaultEndpointsProtocol=https;AccountName=${funcStorage.name};AccountKey=${funcStorage.listKeys().keys[0].value};EndpointSuffix=${environment().suffixes.storage}'
var cosmosConnection = 'DefaultEndpointsProtocol=https;AccountName=${cosmos.name};AccountKey=${cosmos.listKeys().primaryMasterKey};TableEndpoint=https://${cosmos.name}.table.cosmos.azure.com:443/;'

resource functionApp 'Microsoft.Web/sites@2024-04-01' = {
  name: 'func-${suffix}'
  location: location
  tags: tags
  kind: 'functionapp,linux'
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    siteConfig: {
      minTlsVersion: '1.2'
      ftpsState: 'Disabled'
      cors: {
        allowedOrigins: [
          allowedOrigin
        ]
      }
      appSettings: [
        { name: 'AzureWebJobsStorage', value: funcStorageConnection }
        { name: 'DEPLOYMENT_STORAGE_CONNECTION_STRING', value: funcStorageConnection }
        { name: 'APPLICATIONINSIGHTS_CONNECTION_STRING', value: appInsights.properties.ConnectionString }
        { name: 'COSMOS_CONNECTION_STRING', value: cosmosConnection }
        { name: 'COSMOS_TABLE_NAME', value: visitorsTable.name }
      ]
    }
    functionAppConfig: {
      deployment: {
        storage: {
          type: 'blobContainer'
          value: '${funcStorage.properties.primaryEndpoints.blob}${deployContainer.name}'
          authentication: {
            type: 'StorageAccountConnectionString'
            storageAccountConnectionStringName: 'DEPLOYMENT_STORAGE_CONNECTION_STRING'
          }
        }
      }
      scaleAndConcurrency: {
        maximumInstanceCount: 40
        instanceMemoryMB: 2048
      }
      runtime: {
        name: 'python'
        version: '3.11'
      }
    }
  }
}

output functionAppName string = functionApp.name
output apiUrl string = 'https://${functionApp.properties.defaultHostName}/api/visitors'
