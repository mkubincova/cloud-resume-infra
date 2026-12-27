module cosmos 'modules/cosmos.bicep' = {
  name: 'cosmos'
  params: {
    enableFreeTier: true
  }
}

module functionApp 'modules/function-app.bicep' = {
  name: 'function-app'
  params: {
    functionAppName: 'cloud-resume-api-${uniqueString(resourceGroup().id)}'
    cosmosAccountName: cosmos.outputs.cosmosAccountName   // makes Bicep deploy Cosmos first
  }
}

output functionAppHostName string = functionApp.outputs.functionAppHostName
