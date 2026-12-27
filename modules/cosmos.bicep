param cosmosAccountName string = 'cloud-resume-db-${uniqueString(resourceGroup().id)}'
param location string = resourceGroup().location
param enableFreeTier bool = false
param tableName string = 'visitors'

resource cosmosDbAccount 'Microsoft.DocumentDB/databaseAccounts@2026-07-15' = {
  name: cosmosAccountName
  location: location
  kind: 'GlobalDocumentDB'
  properties: {
    consistencyPolicy: {
      defaultConsistencyLevel: 'Session'
    }
    minimalTlsVersion: 'Tls12'
    locations: [
      {
        locationName: location
        failoverPriority: 0
      }
    ]
    databaseAccountOfferType: 'Standard'
    enableFreeTier: enableFreeTier
    capabilities: [
      {
        name: 'EnableTable'
      }
    ]
  }
}

resource cosmosTable 'Microsoft.DocumentDB/databaseAccounts/tables@2026-07-15' = {
  name: tableName
  parent: cosmosDbAccount
  properties: {
    resource: {
      id: tableName
    }
    options: {
      throughput: 400
    }
  }
}

output cosmosAccountName string = cosmosDbAccount.name
output tableName string = cosmosTable.name
