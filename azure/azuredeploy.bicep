@description('Globally unique name of the Azure Storage account (3 to 24 lowercase letters and digits). Enter this name in Thisbit.')
@minLength(3)
@maxLength(24)
param storageAccountName string

@description('Optional: Object ID of the Thisbit Connector enterprise app in your tenant (run: az ad sp create --id aedc1587-9429-480d-a3b3-03d0a34f0251 --query id -o tsv). Leave blank to assign Storage Blob Data Contributor to "Thisbit Connector" in the Access Control (IAM) tab of each of the three containers after deployment.')
param thisbitConnectorObjectId string?

@description('Keep deleted blobs, versions and containers for retentionDays, so they can be recovered.')
param enableBlobSoftDelete bool = true

@description('Keep overwritten and deleted blobs as previous versions, expired by a lifecycle rule after retentionDays.')
param enableBlobVersioning bool = true

@description('Days of recovery. 7 is the Azure default for blob and container soft delete. Deleted data stays in your account (and is billed) until it expires.')
@minValue(1)
@maxValue(365)
param retentionDays int = 7

@description('Location for the storage account. Defaults to the resource group location.')
param location string = resourceGroup().location

// Null, empty and blank all mean "not given"; one casing keeps the assignment names stable across redeployments.
var connectorObjectId = toLower(trim(thisbitConnectorObjectId ?? ''))
var softDelete = enableBlobSoftDelete ? { enabled: true, days: retentionDays } : { enabled: false }
var storageBlobDataContributorRoleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')

resource storageAccount 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageAccountName
  location: location
  sku: {
    name: 'Standard_LRS'
  }
  kind: 'StorageV2'
  properties: {
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    allowSharedKeyAccess: false
    defaultToOAuthAuthentication: true
    allowBlobPublicAccess: false
  }
}

resource blobServices 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storageAccount
  name: 'default'
  properties: {
    isVersioningEnabled: enableBlobVersioning
    deleteRetentionPolicy: softDelete
    containerDeleteRetentionPolicy: softDelete
  }
}

// Versioning keeps previous versions forever unless a rule expires them.
resource versionExpiry 'Microsoft.Storage/storageAccounts/managementPolicies@2023-05-01' = if (enableBlobVersioning) {
  parent: storageAccount
  name: 'default'
  dependsOn: [blobServices]
  properties: {
    policy: {
      rules: [
        {
          name: 'expire-previous-versions'
          enabled: true
          type: 'Lifecycle'
          definition: {
            filters: {
              blobTypes: ['blockBlob']
              prefixMatch: ['studio-media/', 'voice-reviews/', 'published-docs/']
            }
            actions: {
              version: {
                delete: { daysAfterCreationGreaterThan: retentionDays }
              }
            }
          }
        }
      ]
    }
  }
}

resource studioMediaContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobServices
  name: 'studio-media'
  properties: {
    publicAccess: 'None'
  }
}

resource voiceReviewsContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobServices
  name: 'voice-reviews'
  properties: {
    publicAccess: 'None'
  }
}

resource publishedDocsContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobServices
  name: 'published-docs'
  properties: {
    publicAccess: 'None'
  }
}

// The connector gets its containers, not the account.
resource connectorMediaRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(connectorObjectId)) {
  name: guid(studioMediaContainer.id, connectorObjectId, storageBlobDataContributorRoleId)
  scope: studioMediaContainer
  properties: {
    roleDefinitionId: storageBlobDataContributorRoleId
    principalId: connectorObjectId
    principalType: 'ServicePrincipal'
  }
}

resource connectorReviewsRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(connectorObjectId)) {
  name: guid(voiceReviewsContainer.id, connectorObjectId, storageBlobDataContributorRoleId)
  scope: voiceReviewsContainer
  properties: {
    roleDefinitionId: storageBlobDataContributorRoleId
    principalId: connectorObjectId
    principalType: 'ServicePrincipal'
  }
}

resource connectorDocsRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(connectorObjectId)) {
  name: guid(publishedDocsContainer.id, connectorObjectId, storageBlobDataContributorRoleId)
  scope: publishedDocsContainer
  properties: {
    roleDefinitionId: storageBlobDataContributorRoleId
    principalId: connectorObjectId
    principalType: 'ServicePrincipal'
  }
}

output storageAccountName string = storageAccount.name
